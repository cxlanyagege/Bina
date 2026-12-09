import Darwin
import Foundation
import Security

/// Requests a one-time system authorization for a reviewed application whose directory requires administrator access.
enum AdministratorApplicationTrash {
    private static let helperName = "BinaTrashHelper"

    private enum Failure: LocalizedError {
        case cancelled, unavailable, moveFailed, checkLocations

        var errorDescription: String? {
            switch self {
            case .cancelled: String(localized: "已取消管理员授权。")
            case .unavailable: String(localized: "无法验证管理员移动助手。可以在访达中处理此应用。")
            case .moveFailed: String(localized: "管理员授权未能移动此应用。可以在访达中处理。")
            case .checkLocations: String(localized: "应用的位置发生变化。请在访达中检查原位置和废纸篓。")
            }
        }
    }

    @concurrent
    static func move(_ application: UninstallFile) async throws -> URL? {
        guard application.requiresAdministratorTrashAccess else { return nil }
        let files = FileManager.default
        let trash = try files.url(
            for: .trashDirectory, in: .userDomainMask, appropriateFor: application.url.deletingLastPathComponent(),
            create: true
        ).resolvingSymlinksInPath()
        let homeTrash = files.homeDirectoryForCurrentUser.resolvingSymlinksInPath().appending(component: ".Trash")
        var trashInfo = stat()
        guard trash.path == homeTrash.path, lstat(trash.path, &trashInfo) == 0,
            trashInfo.st_mode & S_IFMT == S_IFDIR, trashInfo.st_uid == getuid(),
            application.isOnVolume(trashInfo.st_dev)
        else { return nil }

        let helper = Bundle.main.bundleURL.appending(path: "Contents/Helpers/\(helperName)")
        guard let team = signingTeam(), let data = try? Data(contentsOf: helper), !data.isEmpty else {
            throw Failure.unavailable
        }
        let requirement =
            "identifier \"\(helperName)\" and anchor apple generic and certificate leaf[subject.OU] = \"\(team)\""
        let original = application.url.lastPathComponent
        let suffix = " \(UUID().uuidString).app"
        let stem = application.url.deletingPathExtension().lastPathComponent
        let alternate = (stem.utf8.count + suffix.utf8.count <= Int(NAME_MAX) ? stem : "Bina") + suffix
        let arguments =
            [
                launcher, data.base64EncodedString(), requirement, String(getuid()),
                application.url.deletingLastPathComponent().path, original, alternate,
            ] + application.identityArguments + [trash.path, String(trashInfo.st_ino)]

        let destination: String
        switch try await authorize(arguments) {
        case "original": destination = original
        case "alternate": destination = alternate
        case "cancelled": throw Failure.cancelled
        case "changed": throw UninstallFileError.changed
        case "check-locations": throw Failure.checkLocations
        default: throw Failure.moveFailed
        }
        guard try application.isMissingFromOriginalLocation() else { throw Failure.checkLocations }
        return trash.appending(component: destination, directoryHint: .isDirectory)
    }

    private static func signingTeam() -> String? {
        var runningCode: SecCode?
        var code: SecStaticCode?
        var information: CFDictionary?
        guard SecCodeCopySelf([], &runningCode) == errSecSuccess, let runningCode,
            SecCodeCopyStaticCode(runningCode, [], &code) == errSecSuccess, let code,
            SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &information)
                == errSecSuccess,
            let team = (information as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String,
            team.utf8.count == 10, team.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) })
        else { return nil }
        return team
    }

    private static func authorize(_ arguments: [String]) async throws -> String {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(filePath: "/usr/bin/osascript")
        process.arguments = ["-e", authorizationScript, "--"] + arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        return try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { finished in
                let data = output.fileHandleForReading.readDataToEndOfFile()
                if finished.terminationStatus == 0 {
                    continuation.resume(
                        returning: String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines))
                } else {
                    continuation.resume(throwing: Failure.moveFailed)
                }
            }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                continuation.resume(throwing: Failure.unavailable)
            }
        }
    }

    private static let authorizationScript = """
        use scripting additions

        on run argv
            set commandLine to "/bin/sh -c " & quoted form of (item 1 of argv) & " bina-trash"
            repeat with argumentIndex from 2 to count of argv
                set commandLine to commandLine & " " & quoted form of (item argumentIndex of argv)
            end repeat
            try
                set response to do shell script commandLine with administrator privileges
                return response
            on error errorMessage number errorNumber
                if errorNumber is -128 or errorNumber is -60006 then return "cancelled"
                if errorNumber is 20 then return "changed"
                if errorNumber is 22 then return "check-locations"
                return "failed"
            end try
        end run
        """

    // Authenticate a private copy of the helper before running it. The app bundle can be writable by the login user.
    private static let launcher = #"""
        set -eu
        umask 077
        stage=$(/usr/bin/mktemp -d /private/tmp/bina-trash.XXXXXX)
        cleanup() {
            /bin/rm -f "$stage/BinaTrashHelper"
            /bin/rmdir "$stage"
        }
        trap cleanup EXIT
        printf '%s' "$1" | /usr/bin/base64 -D > "$stage/BinaTrashHelper"
        /bin/chmod 700 "$stage/BinaTrashHelper"
        /usr/bin/codesign --verify --strict --all-architectures --test-requirement "=$2" "$stage/BinaTrashHelper"
        shift 2
        "$stage/BinaTrashHelper" "$@"
        """#
}
