import Foundation
import Testing

@testable import BinaMac

@Suite("Parallels shared applications")
struct ParallelsSharedApplicationsTests {
    @Test func deletesChildDirectoriesAndTheirContents() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let files = FileManager.default
        let application = try fixture.makeDirectory("Applications (Parallels)/Windows 11/Example.app")
        try Data("launcher".utf8).write(to: application.appending(path: "launcher"))
        _ = try fixture.makeDirectory("Applications (Parallels)/.stale")
        let outside = try fixture.makeDirectory("Other Folder/Keep")
        try Data("metadata".utf8).write(to: fixture.sharedFolder.appending(path: "metadata"))
        try files.createSymbolicLink(
            at: fixture.sharedFolder.appending(path: "Other Folder"), withDestinationURL: outside)
        try files.createSymbolicLink(at: application.appending(path: "linked-content"), withDestinationURL: outside)

        let report = try await ParallelsSharedApplications.deleteChildFolders(in: fixture.home)

        #expect(report.removedCount == 2)
        #expect(report.failures.isEmpty)
        #expect(Set(try files.contentsOfDirectory(atPath: fixture.sharedFolder.path)) == ["metadata", "Other Folder"])
        #expect(files.fileExists(atPath: outside.path))

        let repeated = try await ParallelsSharedApplications.deleteChildFolders(in: fixture.home)
        #expect(repeated.removedCount == 0)
        #expect(repeated.failures.isEmpty)
    }

    @Test func treatsMissingSharedFolderAsAnEmptyCleanup() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }

        let report = try await ParallelsSharedApplications.deleteChildFolders(in: fixture.home)

        #expect(report.removedCount == 0)
        #expect(report.failures.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: fixture.sharedFolder.path))
    }

    @Test func refusesToFollowASymlinkAtTheSharedFolderPath() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let keep = try fixture.makeDirectory("Other Folder/Keep")
        try FileManager.default.createSymbolicLink(
            at: fixture.sharedFolder, withDestinationURL: keep.deletingLastPathComponent())

        await #expect(throws: ParallelsSharedApplications.FolderError.self) {
            try await ParallelsSharedApplications.deleteChildFolders(in: fixture.home)
        }

        #expect(FileManager.default.fileExists(atPath: keep.path))
    }

    @Test func reportsFailedDeletionsAndProcessesOtherFolders() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let files = FileManager.default
        let locked = try fixture.makeDirectory("Applications (Parallels)/Locked")
        let removable = try fixture.makeDirectory("Applications (Parallels)/Removable")
        try Data("locked".utf8).write(to: locked.appending(path: "content"))
        try files.setAttributes([.posixPermissions: 0o500], ofItemAtPath: locked.path)
        defer {
            do {
                try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked.path)
            } catch {
                Issue.record(error)
            }
        }

        let report = try await ParallelsSharedApplications.deleteChildFolders(in: fixture.home)

        #expect(report.removedCount == 1)
        #expect(report.failures.map(\.name) == ["Locked"])
        #expect(files.fileExists(atPath: locked.path))
        #expect(!files.fileExists(atPath: removable.path))
    }

    private struct Fixture {
        let home: URL
        var sharedFolder: URL { home.appending(path: "Applications (Parallels)", directoryHint: .isDirectory) }

        init() throws {
            home = FileManager.default.temporaryDirectory
                .appending(path: UUID().uuidString, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: false)
        }

        func makeDirectory(_ path: String) throws -> URL {
            let directory = home.appending(path: path, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            return directory
        }

        func cleanUp() {
            do {
                try FileManager.default.removeItem(at: home)
            } catch {
                Issue.record(error)
            }
        }
    }
}
