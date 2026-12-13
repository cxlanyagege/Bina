import CoreFoundation
import Foundation

struct AutomationApplication: Codable, Equatable, Sendable {
    let bundleIdentifier: String
    let name: String
}

extension AutomationApplication {
    init(reading url: URL) throws {
        // Core Foundation reads the plist for both Mac and flat iOS-style bundles.
        guard url.isFileURL, url.pathExtension.caseInsensitiveCompare("app") == .orderedSame,
            let info = CFBundleCopyInfoDictionaryInDirectory(url as CFURL) as? [String: Any],
            let identifier = (info["CFBundleIdentifier"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
            !identifier.isEmpty
        else { throw CocoaError(.fileReadCorruptFile) }

        let name =
            Bundle(url: url)?.localizedInfoDictionary?["CFBundleDisplayName"] as? String
            ?? info["CFBundleDisplayName"] as? String
            ?? url.deletingPathExtension().lastPathComponent
        self.init(bundleIdentifier: identifier, name: name)
    }
}
