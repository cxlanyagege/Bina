import Foundation

/// Reads the reported process identity from macOS diagnostics without inspecting secondary processes or images.
struct ApplicationDiagnosticReport {
    static let extensions: Set<String> = ["ips", "crash", "hang", "spin", "diag"]

    let executablePath: String?
    let bundleIdentifier: String?

    static func read(at url: URL) throws -> Self? {
        let fileExtension = url.pathExtension.lowercased()
        guard extensions.contains(fileExtension) else { return nil }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }

        // Text reports keep ownership in the header. Large IPS reports can still supply their first-line metadata.
        let isJSON = fileExtension == "ips"
        let limit = isJSON ? 512 * 1024 : 16 * 1024
        guard let data = try file.read(upToCount: limit), !data.isEmpty else { return nil }
        return isJSON ? parseJSON(data) : parseText(data)
    }

    private init(path: String?, identifier: String?) {
        if let path, path.hasPrefix("/"), !path.split(separator: "/").contains("*") {
            executablePath = path
        } else {
            executablePath = nil
        }
        bundleIdentifier = identifier?.lowercased()
    }

    private static func parseText(_ data: Data) -> Self? {
        let lines = String(decoding: data, as: UTF8.self)
            .split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        let header = lines.drop(while: { !isProcessHeader($0) }).dropFirst()
        var path: String?
        var identifier: String?
        for line in header {
            if line.trimmingCharacters(in: .whitespaces).isEmpty || isProcessHeader(line) || line.hasPrefix("Event:") {
                break
            }
            if path == nil, line.hasPrefix("Path:") {
                path = line.dropFirst("Path:".count).trimmingCharacters(in: .whitespaces)
            }
            if identifier == nil, line.hasPrefix("Identifier:") || line.hasPrefix("Codesigning ID:"),
                let colon = line.firstIndex(of: ":")
            {
                identifier = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            }
        }
        guard path != nil || identifier != nil else { return nil }
        return Self(path: path, identifier: identifier)
    }

    private static func parseJSON(_ data: Data) -> Self? {
        let metadata: [String: Any]?
        let body: [String: Any]?
        if let newline = data.firstIndex(of: 0x0A), let header = jsonObject(data[..<newline]) {
            metadata = header
            body = jsonObject(data[data.index(after: newline)...])
        } else {
            metadata = nil
            body = jsonObject(data)
        }
        let report = body ?? metadata
        let bundle = report?["bundleInfo"] as? [String: Any]
        let identifier =
            bundle?["CFBundleIdentifier"] as? String ?? report?["bundleID"] as? String
            ?? metadata?["bundleID"] as? String
        let path = report?["procPath"] as? String
        guard path != nil || identifier != nil else { return nil }
        return Self(path: path, identifier: identifier)
    }

    private static func isProcessHeader(_ line: Substring) -> Bool {
        line.hasPrefix("Command:") || line.hasPrefix("Process:")
    }

    private static func jsonObject(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}
