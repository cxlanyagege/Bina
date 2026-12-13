import Foundation
import Testing

@testable import BinaMac

@Suite("Automation app selection")
struct AutomationApplicationTests {
    @Test(arguments: ["Contents/Info.plist", "Info.plist"])
    func readsMacAndFlatApplicationBundles(_ relativePath: String) throws {
        let url = newApplicationURL()
        defer { deleteApplication(at: url) }
        try writeMetadata(
            [
                "CFBundlePackageType": "APPL",
                "CFBundleIdentifier": "test.bina.AppFixture",
                "CFBundleDisplayName": "Fixture App",
            ],
            at: url.appending(path: relativePath)
        )

        #expect(
            try AutomationApplication(reading: url)
                == AutomationApplication(
                    bundleIdentifier: "test.bina.AppFixture", name: "Fixture App"))
    }

    @Test func rejectsABundleWithoutAnIdentifier() throws {
        let url = newApplicationURL()
        defer { deleteApplication(at: url) }
        try writeMetadata(["CFBundlePackageType": "APPL"], at: url.appending(path: "Info.plist"))

        #expect(throws: CocoaError.self) { try AutomationApplication(reading: url) }
    }

    @Test func trimsWhitespaceFromTheIdentifier() throws {
        let url = newApplicationURL()
        defer { deleteApplication(at: url) }
        try writeMetadata(
            ["CFBundleIdentifier": " test.bina.AppFixture\n"], at: url.appending(path: "Contents/Info.plist"))

        #expect(try AutomationApplication(reading: url).bundleIdentifier == "test.bina.AppFixture")
    }

    @Test func rejectsAWhitespaceOnlyIdentifier() throws {
        let url = newApplicationURL()
        defer { deleteApplication(at: url) }
        try writeMetadata(["CFBundleIdentifier": " \n"], at: url.appending(path: "Info.plist"))

        #expect(throws: CocoaError.self) { try AutomationApplication(reading: url) }
    }

    private func newApplicationURL() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "\(UUID()).app", directoryHint: .isDirectory)
    }

    private func writeMetadata(_ info: [String: Any], at url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try data.write(to: url)
    }

    private func deleteApplication(at url: URL) {
        do { try FileManager.default.removeItem(at: url) } catch { Issue.record(error) }
    }
}
