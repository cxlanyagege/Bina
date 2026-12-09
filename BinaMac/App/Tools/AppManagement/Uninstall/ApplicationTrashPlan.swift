import Darwin
import Foundation

/// Identifies an item at its reviewed path. A fresh snapshot catches replacements and symbolic links before moving it.
struct UninstallFile: Equatable, Sendable {
    let url: URL
    let isDirectory: Bool
    private let device: dev_t
    private let inode: ino_t
    private let birthSeconds: Int
    private let birthNanoseconds: Int
    private let owner: uid_t

    init(at url: URL) throws {
        let path = url.standardizedFileURL.path
        let absoluteURL = URL(filePath: path)
        guard url.isFileURL, absoluteURL.resolvingSymlinksInPath().path == path,
            !InstalledApplicationCatalog.isSystemApplicationURL(absoluteURL)
        else { throw UninstallFileError.unsafeLocation }

        let info = try Self.fileInfo(at: path)
        let type = info.st_mode & S_IFMT
        guard type == S_IFDIR || type == S_IFREG else { throw UninstallFileError.unsafeLocation }

        self.url = absoluteURL
        isDirectory = type == S_IFDIR
        device = info.st_dev
        inode = info.st_ino
        birthSeconds = info.st_birthtimespec.tv_sec
        birthNanoseconds = info.st_birthtimespec.tv_nsec
        owner = info.st_uid
    }

    var identityArguments: [String] { [String(device), String(inode), String(birthSeconds), String(birthNanoseconds)] }

    var requiresAdministratorTrashAccess: Bool {
        guard owner == 0, isDirectory, isInside(URL(filePath: "/Applications", directoryHint: .isDirectory)) else {
            return false
        }
        return [url.path, url.deletingLastPathComponent().path].contains { access($0, W_OK) != 0 && errno == EACCES }
    }

    func isOnVolume(_ volume: dev_t) -> Bool { device == volume }

    func validate() throws {
        guard try UninstallFile(at: url) == self else { throw UninstallFileError.changed }
    }

    func isMissingFromOriginalLocation() throws -> Bool {
        do {
            _ = try Self.fileInfo(at: url.path)
            return false
        } catch  where InstalledApplicationCatalog.isMissingFile(error) {
            // An unmounted volume or a redirected parent does not confirm removal of the application.
            let parent = url.deletingLastPathComponent()
            let info = try Self.fileInfo(at: parent.path)
            guard info.st_dev == device, info.st_mode & S_IFMT == S_IFDIR,
                parent.resolvingSymlinksInPath().path == parent.path
            else { throw UninstallFileError.changed }
            return true
        }
    }

    func isInside(_ directory: URL) -> Bool {
        let components = directory.pathComponents
        let item = url.pathComponents
        return item.count > components.count && item.starts(with: components)
    }

    /// Walks a known relative path from a search root without following link entries inside it.
    static func directory(at relativePath: String, in root: URL) throws -> URL {
        var directory = root
        for part in relativePath.split(separator: "/") {
            guard part != "." && part != ".." else { throw UninstallFileError.unsafeLocation }
            directory = directory.appending(component: String(part), directoryHint: .isDirectory)
            let info = try fileInfo(at: directory.path)
            guard info.st_mode & S_IFMT == S_IFDIR else { throw UninstallFileError.unsafeLocation }
        }
        return directory
    }

    private static func fileInfo(at path: String) throws -> stat {
        var info = stat()
        guard lstat(path, &info) == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        return info
    }
}

enum UninstallFileError: LocalizedError {
    case unsafeLocation
    case changed
    case outsideScope
    case applicationStillPresent

    var errorDescription: String? {
        switch self {
        case .unsafeLocation: String(localized: "此位置无法安全处理。")
        case .changed: String(localized: "项目已更改，请重新打开卸载预览。")
        case .outsideScope: String(localized: "该项目已超出本次扫描的目录。")
        case .applicationStillPresent: String(localized: "应用仍在原位置。请先在访达中将它移到废纸篓。")
        }
    }

    static func isPermissionDenied(_ error: Error) -> Bool {
        let error = error as NSError
        switch error.domain {
        case NSCocoaErrorDomain:
            return [NSFileReadNoPermissionError, NSFileWriteNoPermissionError].contains(error.code)
        case NSPOSIXErrorDomain:
            return [Int(EACCES), Int(EPERM)].contains(error.code)
        default:
            return false
        }
    }
}

struct ApplicationTrashPlan: Sendable {
    struct Outcome: Identifiable, Sendable {
        enum Status: Sendable {
            case moved(destination: URL?)
            case removedManually
            case failed(String)
            case skipped
        }

        let originalURL: URL
        let status: Status

        var id: URL { originalURL }

        var succeeded: Bool {
            switch status {
            case .moved, .removedManually: true
            case .failed, .skipped: false
            }
        }
    }

    let application: UninstallFile
    let relatedItems: [UninstallCandidate]
    let scanDirectories: [URL]

    /// Moving a selected directory includes any selected descendants in its result and size.
    static func outermostItems(in candidates: [UninstallCandidate]) -> [UninstallCandidate] {
        let items = candidates.filter { $0.disposition.isSelectable }
        let directories = items.filter(\.file.isDirectory)
        return items.filter { item in
            !directories.contains { item.file.isInside($0.file.url) }
        }
    }

    @concurrent
    func execute(
        afterManualRemoval: Bool = false,
        trash: @Sendable (URL) throws -> URL? = moveToTrash,
        administratorTrash: @Sendable (UninstallFile) async throws -> URL? = AdministratorApplicationTrash.move
    ) async -> [Outcome] {
        let outermost = Self.outermostItems(in: relatedItems).map(\.file)
        let appOutcome = await outcome(for: application) {
            guard application.isDirectory, application.url.pathExtension.caseInsensitiveCompare("app") == .orderedSame,
                application.url.path != Bundle.main.bundleURL.resolvingSymlinksInPath().path
            else { throw UninstallFileError.unsafeLocation }
            if afterManualRemoval {
                guard try application.isMissingFromOriginalLocation() else {
                    throw UninstallFileError.applicationStillPresent
                }
                return .removedManually
            }
            try application.validate()
            do {
                return .moved(destination: try trash(application.url))
            } catch  where UninstallFileError.isPermissionDenied(error) {
                try application.validate()
                guard let destination = try await administratorTrash(application) else { throw error }
                return .moved(destination: destination)
            }
        }
        guard appOutcome.succeeded else {
            return [appOutcome] + outermost.map { Outcome(originalURL: $0.url, status: .skipped) }
        }

        var results = [appOutcome]
        for item in outermost {
            let result = await outcome(for: item) {
                guard scanDirectories.contains(where: item.isInside),
                    item.url.pathExtension.caseInsensitiveCompare("app") != .orderedSame
                else { throw UninstallFileError.outsideScope }
                try item.validate()
                return .moved(destination: try trash(item.url))
            }
            results.append(result)
        }
        return results
    }

    private func outcome(
        for file: UninstallFile, operation: () async throws -> Outcome.Status
    ) async -> Outcome {
        do {
            return Outcome(originalURL: file.url, status: try await operation())
        } catch {
            let reason: String
            if UninstallFileError.isPermissionDenied(error) {
                reason =
                    file == application
                    ? String(localized: "macOS 拒绝移动此应用。请在访达中将它移到废纸篓，并按系统提示授权。")
                    : String(localized: "macOS 拒绝移动此项目。请在访达中核对项目及其所在目录的权限。")
            } else {
                reason = error.localizedDescription
            }
            return Outcome(originalURL: file.url, status: .failed(reason))
        }
    }

    static func moveToTrash(_ url: URL) throws -> URL? {
        var destination: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &destination)
        return destination as URL?
    }
}
