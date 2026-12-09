import Foundation
import Security

/// The names and identifiers that an application and its embedded components can use for local files.
struct ApplicationResidueIdentity {
    private static let componentDirectories = [
        "Contents/Library/LoginItems",
        "Contents/PlugIns",
        "Contents/XPCServices",
        "Contents/Helpers",
        "Contents/Library/SystemExtensions",
    ]
    private static let executableDirectory = "Contents/MacOS"
    private static let componentExtensions: Set<String> = ["app", "appex", "xpc", "systemextension"]
    private static let artifactExtensions: Set<String> = [
        "plist", "log", "savedstate", "binarycookies", "cookies", "sfl", "sfl2", "sfl3",
        "ips", "crash", "hang", "spin", "diag", "bom", "pkg", "db", "sqlite", "sqlite3", "json",
        "prefpane", "qlgenerator", "plugin", "workflow",
    ]
    private static let diagnosticExtensions = ApplicationDiagnosticReport.extensions.union(["plist"])
    private static let versionSuffix = #"[\s_-]+[0-9]+(?:\.[0-9]+)*$"#
    private static let diagnosticSuffix =
        #"[-_](?:[0-9]{4}-[0-9]{2}-[0-9]{2}|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})(?:[-_t].*)?$"#

    let bundleID: String?
    let unreadableLocations: [URL]
    private let componentIDs: Set<String>
    private let groupIDs: Set<String>
    private let signedGroupPrefixes: Set<String>
    private let vendorPrefix: String?
    private let shortenedIDs: Set<String>
    private let names: Set<String>
    private let diagnosticNames: Set<String>
    private let diagnosticComponentIDs: [String: Set<String>]
    private let identifierPatterns: [NSRegularExpression]

    init(application: InstalledApplication, info: [String: Any], localizedInfo: [String: Any]?) {
        let primaryID = application.bundleIdentifier?.lowercased()
        bundleID = primaryID
        let displayNames = [
            application.name, application.url.deletingPathExtension().lastPathComponent,
            info["CFBundleName"] as? String, info["CFBundleDisplayName"] as? String,
            localizedInfo?["CFBundleName"] as? String, localizedInfo?["CFBundleDisplayName"] as? String,
        ].compactMap { $0 }
        names = Set(displayNames.map(Self.normalizedName).filter { $0.count >= 2 })

        let components = primaryID?.split(separator: ".", omittingEmptySubsequences: false) ?? []
        if components.count >= 3, components.allSatisfy({ !$0.isEmpty }) {
            vendorPrefix = components.prefix(2).joined(separator: ".") + "."
            shortenedIDs = Self.shortenedIdentifiers(components, matching: names)
        } else {
            vendorPrefix = nil
            shortenedIDs = []
        }

        // Executable names help identify diagnostic reports. Common launcher names are shared by unrelated apps.
        let genericExecutables: Set<String> = [
            "app", "electron", "helper", "javaappstub", "launcher", "main", "updater",
        ]
        let processName = (info["CFBundleExecutable"] as? String).map(Self.normalizedName)
        let processNames = processName.map { $0.count >= 3 ? [$0] : [] } ?? []
        diagnosticNames = names.union(processNames).subtracting(genericExecutables)

        var identifiers: Set<String> = []
        var diagnosticIdentifiers: [String: Set<String>] = [:]
        let signingInfo = Self.signingInformation(at: application.url)
        var groups = Self.applicationGroups(in: signingInfo)
        if let primaryID, let teamID = signingInfo[kSecCodeInfoTeamIdentifier as String] as? String {
            let teamPrefix = teamID.lowercased() + "."
            signedGroupPrefixes = Set(shortenedIDs.union([primaryID]).map { teamPrefix + $0 })
        } else {
            signedGroupPrefixes = []
        }
        var unreadable: [URL] = []
        for path in Self.componentDirectories + [Self.executableDirectory] {
            do {
                let directory = try UninstallFile.directory(at: path, in: application.url)
                let entries = try FileManager.default.contentsOfDirectory(
                    at: directory, includingPropertiesForKeys: [.isSymbolicLinkKey], options: .skipsHiddenFiles)
                for url in entries where Self.componentExtensions.contains(url.pathExtension.lowercased()) {
                    guard try url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true,
                        let component = Bundle(url: url),
                        let identifier = component.bundleIdentifier?.lowercased(), identifier != primaryID
                    else { continue }
                    if let executable = component.infoDictionary?["CFBundleExecutable"] as? String {
                        diagnosticIdentifiers[executable.lowercased(), default: []].insert(identifier)
                    }
                    // Components beside the main executable provide diagnostic identities for this scan.
                    guard path != Self.executableDirectory else { continue }
                    identifiers.insert(identifier)
                    groups.formUnion(Self.applicationGroups(in: Self.signingInformation(at: url)))
                }
            } catch {
                if !InstalledApplicationCatalog.isMissingFile(error) {
                    unreadable.append(application.url.appending(path: path))
                }
            }
        }
        componentIDs = identifiers
        diagnosticComponentIDs = diagnosticIdentifiers
        groupIDs = groups
        unreadableLocations = unreadable
        if let primaryID { identifiers.insert(primaryID) }
        identifierPatterns = identifiers.filter { $0.contains(".") }.compactMap { identifier in
            let escaped = NSRegularExpression.escapedPattern(for: identifier)
            return try? NSRegularExpression(pattern: "(?:^|[ ._-])\(escaped)(?:$|[ ._-])")
        }
    }

    func exactIdentifierEvidence(for name: String, isHostPreference: Bool = false) -> UninstallCandidate.Evidence? {
        let stem = Self.artifactStem(name)
        let hostPreferenceID = isHostPreference ? Self.hostPreferenceIdentifier(stem) : nil
        if let bundleID, name == bundleID || stem == bundleID || hostPreferenceID == bundleID {
            return .bundleIdentifier
        }
        if componentIDs.contains(name) || componentIDs.contains(stem) { return .componentBundleIdentifier }
        if shortenedIDs.contains(name) || shortenedIDs.contains(stem)
            || hostPreferenceID.map(shortenedIDs.contains) == true
        {
            return .bundleIdentifierVariant
        }
        return nil
    }

    func matchesApplicationGroup(_ name: String) -> Bool {
        groupIDs.contains(name) || signedGroupPrefixes.contains { name == $0 || name.hasPrefix($0 + ".") }
    }

    func matchesIdentifierVariant(_ name: String) -> Bool {
        let range = NSRange(name.startIndex..<name.endIndex, in: name)
        return identifierPatterns.contains { $0.firstMatch(in: name, range: range) != nil }
    }

    func matchesName(of url: URL, isDirectory: Bool) -> Bool {
        let name = url.lastPathComponent
        let stem =
            isDirectory
            ? Self.artifactStem(name.lowercased()) : url.deletingPathExtension().lastPathComponent
        return names.contains(Self.normalizedName(name)) || names.contains(Self.normalizedName(stem))
    }

    func matchesQualifiedName(_ name: String) -> Bool {
        guard let vendorPrefix, name.hasPrefix(vendorPrefix) else { return false }
        let productName = Self.artifactStem(String(name.dropFirst(vendorPrefix.count)))
        return names.contains(Self.normalizedName(productName))
            || productName.indices.contains { index in
                " ._-".contains(productName[index])
                    && names.contains(Self.normalizedName(String(productName[..<index])))
            }
    }

    func diagnosticEvidence(for url: URL, applicationURL: URL) throws -> UninstallCandidate.Evidence? {
        guard Self.diagnosticExtensions.contains(url.pathExtension.lowercased()) else { return nil }
        let stem = url.deletingPathExtension().lastPathComponent.lowercased()
        guard let suffix = stem.range(of: Self.diagnosticSuffix, options: .regularExpression) else { return nil }
        let executable = String(stem[..<suffix.lowerBound])
        if diagnosticNames.contains(Self.normalizedName(executable)) { return .diagnosticName }

        guard let report = try ApplicationDiagnosticReport.read(at: url) else { return nil }
        if let path = report.executablePath {
            let executableURL = URL(filePath: path).resolvingSymlinksInPath()
            let reportedPath = InstalledApplicationCatalog.logicalPath(of: executableURL)
            let contents = InstalledApplicationCatalog.logicalPath(of: applicationURL) + "/Contents/"
            return reportedPath.hasPrefix(contents) ? .diagnosticProcess : nil
        }
        guard let identifier = report.bundleIdentifier else { return nil }
        if identifier == bundleID { return .diagnosticProcess }
        guard diagnosticComponentIDs[executable]?.contains(identifier) == true else { return nil }
        // Third-party helpers can share the same bundle ID across applications. Require an app-scoped ID without a path.
        let productScoped =
            bundleID.map { identifier.hasPrefix($0 + ".") } == true
            || shortenedIDs.contains { identifier.hasPrefix($0 + ".") }
        return productScoped ? .diagnosticProcess : nil
    }

    private static func normalizedName(_ rawName: String) -> String {
        let folded = rawName.folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: Locale(identifier: "en_US_POSIX")
        )
        let base =
            folded.range(of: versionSuffix, options: .regularExpression)
            .map { folded[..<$0.lowerBound] } ?? folded[...]
        return String(base.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }

    private static func artifactStem(_ name: String) -> String {
        guard let dot = name.lastIndex(of: "."), artifactExtensions.contains(String(name[name.index(after: dot)...]))
        else { return name }
        return String(name[..<dot])
    }

    private static func hostPreferenceIdentifier(_ stem: String) -> String? {
        guard let dot = stem.lastIndex(of: "."), UUID(uuidString: String(stem[stem.index(after: dot)...])) != nil
        else { return nil }
        return String(stem[..<dot])
    }

    private static func shortenedIdentifiers(_ components: [Substring], matching names: Set<String>) -> Set<String> {
        guard components.count > 3 else { return [] }
        // Require the remaining identifier to name the product before dropping trailing components.
        return Set(
            (3..<components.count).compactMap { end in
                let product = normalizedName(components[2..<end].joined(separator: "."))
                let vendorAndProduct = normalizedName(components[1..<end].joined(separator: "."))
                guard names.contains(product) || names.contains(vendorAndProduct) else { return nil }
                return components[..<end].joined(separator: ".")
            })
    }

    private static func signingInformation(at url: URL) -> [String: Any] {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return [:] }
        var information: CFDictionary?
        guard
            SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &information)
                == errSecSuccess
        else { return [:] }
        return information as? [String: Any] ?? [:]
    }

    private static func applicationGroups(in signingInfo: [String: Any]) -> Set<String> {
        guard let entitlements = signingInfo[kSecCodeInfoEntitlementsDict as String] as? [String: Any],
            let groups = entitlements["com.apple.security.application-groups"] as? [String]
        else { return [] }
        return Set(groups.map { $0.lowercased() })
    }
}
