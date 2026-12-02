import Foundation
import OSLog

enum AutomationShortcutError: LocalizedError, Equatable {
    case couldNotLaunch
    case unsuccessful(Int32)
    case unreadableList
    case timedOut

    var errorDescription: String? {
        switch self {
        case .couldNotLaunch: "无法启动 macOS 快捷指令服务。请稍后重试。"
        case .unsuccessful(let code): "快捷指令命令失败（退出代码 \(code)）。请前往「快捷指令」检查该指令与所需权限。"
        case .unreadableList: "无法识别 macOS 返回的快捷指令列表。"
        case .timedOut: "快捷指令执行超时。请在「快捷指令」中检查是否需要输入或授权。"
        }
    }
}

/// Calls the system Shortcuts CLI with separate arguments and retains only listing output.
struct AutomationShortcuts: Sendable {
    static let system = Self()
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Bina", category: "Shortcuts")

    let executable: URL
    let runTimeout: Duration

    init(executable: URL = URL(filePath: "/usr/bin/shortcuts"), runTimeout: Duration = .seconds(60)) {
        self.executable = executable
        self.runTimeout = runTimeout
    }

    @concurrent
    func list() async throws -> [AutomationShortcut] {
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try manager.createDirectory(
            at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer {
            do { try manager.removeItem(at: directory) } catch {
                Self.logger.error("Could not remove the temporary shortcut listing: \(error, privacy: .private)")
            }
        }

        // File-backed output lets the CLI finish even when a listing is larger than a pipe buffer.
        let file = directory.appending(path: "shortcuts.txt", directoryHint: .notDirectory)
        try Data().write(to: file)
        let output = try FileHandle(forWritingTo: file)
        defer { output.closeFile() }
        try await invoke(["list", "--show-identifiers"], output: output, timeout: .seconds(10))
        guard let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 1024 * 1024 else {
            throw AutomationShortcutError.unreadableList
        }
        return try Self.parseList(String(contentsOf: file, encoding: .utf8))
    }

    @concurrent
    func run(id: UUID) async throws {
        try await invoke(["run", id.uuidString], output: .nullDevice, timeout: runTimeout)
    }

    static func parseList(_ output: String) throws -> [AutomationShortcut] {
        let lines = output.split(whereSeparator: \.isNewline)
        if lines.count == 1, lines.first == "No shortcuts found." { return [] }

        var identifiers = Set<UUID>()
        let shortcuts = try lines.map { line in
            guard line.hasSuffix(")"), let separator = line.range(of: " (", options: .backwards),
                let id = UUID(uuidString: String(line[separator.upperBound..<line.index(before: line.endIndex)])),
                identifiers.insert(id).inserted
            else { throw AutomationShortcutError.unreadableList }
            return AutomationShortcut(id: id, name: String(line[..<separator.lowerBound]))
        }
        return shortcuts.sorted {
            let comparison = $0.name.localizedStandardCompare($1.name)
            return comparison == .orderedSame ? $0.id.uuidString < $1.id.uuidString : comparison == .orderedAscending
        }
    }

    private func invoke(_ arguments: [String], output: FileHandle, timeout: Duration) async throws {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice

        let (termination, signal) = AsyncStream<Int32>.makeStream(bufferingPolicy: .bufferingNewest(1))
        process.terminationHandler = { finished in
            signal.yield(finished.terminationStatus)
            signal.finish()
        }
        try Task.checkCancellation()
        do {
            try process.run()
        } catch {
            Self.logger.error("Could not start the Shortcuts CLI: \(error, privacy: .private)")
            throw AutomationShortcutError.couldNotLaunch
        }

        let deadline = Task {
            try await Task.sleep(for: timeout)
            signal.finish()
        }
        defer {
            deadline.cancel()
            if process.isRunning { process.terminate() }
        }
        var exits = termination.makeAsyncIterator()
        let code = await exits.next()
        try Task.checkCancellation()
        guard let code else { throw AutomationShortcutError.timedOut }
        guard code == 0 else { throw AutomationShortcutError.unsuccessful(code) }
    }
}
