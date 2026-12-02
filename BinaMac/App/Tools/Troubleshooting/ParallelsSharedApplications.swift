import Foundation

enum ParallelsSharedApplications {
    static let folderName = "Applications (Parallels)"

    struct Report: Sendable {
        struct Failure: Identifiable, Sendable {
            let name: String
            let reason: String

            var id: String { name }
        }

        var removedCount = 0
        var failures: [Failure] = []
    }

    enum FolderError: LocalizedError {
        case invalidDirectory

        var errorDescription: String? {
            String(localized: "共享应用路径必须是实际文件夹。请检查 ~/\(folderName)。")
        }
    }

    /// Permanently removes the direct child directories of the shared applications folder, if present.
    @concurrent
    static func deleteChildFolders(
        in home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) async throws -> Report {
        let files = FileManager.default
        let folder = home.appending(path: folderName, directoryHint: .isDirectory)
        let children: [URL]

        do {
            // Item attributes describe a symbolic link itself. Checking the type keeps a linked root out of scope.
            guard try files.attributesOfItem(atPath: folder.path)[.type] as? FileAttributeType == .typeDirectory else {
                throw FolderError.invalidDirectory
            }
            children = try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        } catch CocoaError.fileReadNoSuchFile, CocoaError.fileNoSuchFile {
            return Report()
        }

        var report = Report()
        for child in children {
            do {
                guard try files.attributesOfItem(atPath: child.path)[.type] as? FileAttributeType == .typeDirectory
                else {
                    continue
                }
                try files.removeItem(at: child)
                report.removedCount += 1
            } catch {
                report.failures.append(.init(name: child.lastPathComponent, reason: error.localizedDescription))
            }
        }
        return report
    }
}
