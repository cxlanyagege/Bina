import Foundation
import Synchronization
import Testing

@testable import BinaMac

@Suite("Application uninstall")
struct ApplicationUninstallTests {
    @Test func findsEvidenceInScanDirectoriesAndPreservesUserDataByDefault() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let cache = try fixture.write("Library/Caches/com.example.Demo")
        let preferences = try fixture.write("Library/Preferences/com.example.Demo.plist")
        let hostPreferences = try fixture.write(
            "Library/Preferences/ByHost/com.example.Demo.004602DD-EA77-467C-8351-AC390EA705C1.plist")
        let support = try fixture.write("Library/Application Support/Vendor/Demo/config")
            .deletingLastPathComponent()
        let group = try fixture.write("Library/Group Containers/com.example.Demo/data")
            .deletingLastPathComponent()
        let service = try fixture.write(
            "Library/LaunchAgents/arbitrary-job.plist",
            data: PropertyListSerialization.data(
                fromPropertyList: ["ProgramArguments": [fixture.application.url.path + "/Contents/MacOS/demo"]],
                format: .xml, options: 0))
        let external = try fixture.write("Unselected/Library/Caches/com.example.Demo")
        try FileManager.default.createSymbolicLink(
            at: fixture.root.appending(path: "Library/Caches/Demo"), withDestinationURL: external)
        _ = try fixture.write("Library/Caches/com.example.DemoOther")

        let scan = try await fixture.scan()
        let items = Dictionary(uniqueKeysWithValues: scan.candidates.map { ($0.file.url.path, $0) })
        #expect(Set(items.keys) == Set([cache, preferences, hostPreferences, support, group, service].map(\.path)))
        #expect(items[cache.path]?.disposition == .selectedByDefault)
        #expect(items[cache.path]?.size == 4)
        #expect(items[preferences.path]?.disposition == .selectedByDefault)
        #expect(items[support.path]?.evidence == .applicationName)
        #expect(items[group.path]?.disposition == .unselectedByDefault)
        #expect(items[group.path]?.size == nil)
        #expect(items[service.path]?.evidence == .launchProgram)
        #expect(items[service.path]?.disposition == .reviewOnly)
        #expect(scan.unreadableLocations.isEmpty)
    }

    @Test func doesNotRequestFullDiskAccessForPOSIXDirectoryPermissions() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let missing = await AppManagementDiskAccess.hasRestrictedScanAccess(in: fixture.library)
        let cookies = fixture.library.appending(component: "Cookies", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: cookies, withIntermediateDirectories: false)
        let readable = await AppManagementDiskAccess.hasRestrictedScanAccess(in: fixture.library)

        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: cookies.path)
        let restricted = await AppManagementDiskAccess.hasRestrictedScanAccess(in: fixture.library)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cookies.path)

        #expect(!missing)
        #expect(!readable)
        #expect(!restricted)
    }

    @Test @MainActor func selectsStandardItemsInitiallyAndKeepsManualChangesOnRescan() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let exact = try fixture.write("Library/Caches/com.example.Demo")
        let variant = try fixture.write("Library/prefix-com.example.Demo-metadata")
        let receipt = try fixture.write("Library/Receipts/com.example.Demo.bom")
        let review = ApplicationUninstallReview(
            application: fixture.application, catalogHasOtherCopies: false, scanDirectories: [fixture.library])

        await review.rescan()
        let scan = try #require(review.scan)
        let applicationSize = try #require(scan.applicationSize)
        let items = Dictionary(uniqueKeysWithValues: scan.candidates.map { ($0.file.url.path, $0) })
        let exactItem = try #require(items[exact.path])
        let variantItem = try #require(items[variant.path])
        #expect(exactItem.evidence == .bundleIdentifier)
        #expect(variantItem.evidence == .bundleIdentifierVariant)
        #expect(exactItem.disposition == .selectedByDefault)
        #expect(variantItem.disposition == .selectedByDefault)
        #expect(items[receipt.path]?.disposition == .reviewOnly)
        #expect(review.selection == [exactItem.id, variantItem.id])
        #expect(review.itemCount == 4)
        #expect(review.selectedItemCount == 3)
        #expect(review.selectedSize.knownBytes == applicationSize + 8)
        #expect(review.selectedSize.isComplete)

        review.selection.remove(exactItem.id)
        await review.rescan()
        #expect(review.selection == [variantItem.id])
        #expect(review.itemCount == 4)
        #expect(review.selectedItemCount == 2)
        #expect(review.selectedSize.knownBytes == applicationSize + 4)
        #expect(review.selectedSize.isComplete)
    }

    @Test @MainActor func movesOnlyManuallySelectedSharedContainersAlongsideStandardItems() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let cache = try fixture.write("Library/Caches/com.example.Demo")
        let group = try fixture.write("Library/Group Containers/com.example.Demo/data").deletingLastPathComponent()
        let otherGroup = try fixture.write("Library/Group Containers/ABCDEFG123.com.example.Demo/data")
            .deletingLastPathComponent()
        let review = ApplicationUninstallReview(
            application: fixture.application, catalogHasOtherCopies: false, scanDirectories: [fixture.library])

        await review.rescan()
        let scan = try #require(review.scan)
        let items = Dictionary(uniqueKeysWithValues: scan.candidates.map { ($0.file.url.path, $0) })
        let cacheItem = try #require(items[cache.path])
        let groupItem = try #require(items[group.path])
        #expect(items[otherGroup.path]?.disposition == .unselectedByDefault)
        #expect(groupItem.disposition.isSelectable)
        #expect(review.selection == [cacheItem.id])
        #expect(review.selectedItemCount == 2)
        #expect(review.selectedSize.isComplete)

        review.selection.insert(groupItem.id)
        await review.rescan()
        #expect(review.selection == [cacheItem.id, groupItem.id])
        #expect(review.selectedItemCount == 3)
        #expect(!review.selectedSize.isComplete)

        let calls = Mutex<[URL]>([])
        await review.moveSelection { url in
            calls.withLock { $0.append(url) }
            return url
        }
        let moved = calls.withLock { $0.map(\.path) }
        #expect(moved == [fixture.application.url.path, cache.path, group.path])
        #expect(review.outcomes?.map(\.succeeded) == [true, true, true])
    }

    @Test @MainActor func countsNestedFilesOnceAndReportsAnUnmeasuredSelection() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let nested = try fixture.write("Library/Caches/com.example.Demo/com.example.Demo.log")
        let parent = nested.deletingLastPathComponent()
        let container = try fixture.write("Library/Containers/com.example.Demo/settings").deletingLastPathComponent()
        let review = ApplicationUninstallReview(
            application: fixture.application, catalogHasOtherCopies: false, scanDirectories: [fixture.library, parent])
        await review.rescan()
        let scan = try #require(review.scan)
        let applicationSize = try #require(scan.applicationSize)
        let items = Dictionary(uniqueKeysWithValues: scan.candidates.map { ($0.file.url.path, $0) })
        let parentItem = try #require(items[parent.path])
        let nestedItem = try #require(items[nested.path])
        let containerItem = try #require(items[container.path])

        review.selection = [parentItem.id, nestedItem.id]
        #expect(review.selectedSize.knownBytes == applicationSize + 4)
        #expect(review.selectedSize.isComplete)

        review.selection.insert(containerItem.id)
        #expect(review.selectedSize.knownBytes == applicationSize + 4)
        #expect(!review.selectedSize.isComplete)
    }

    @Test @MainActor func startsTheReviewWithStandardSearchDirectories() throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let review = ApplicationUninstallReview(application: fixture.application, catalogHasOtherCopies: false)
        let home = try #require(FileManager.default.homeDirectory(forUser: NSUserName()))
        let userLibrary = home.appending(path: "Library", directoryHint: .isDirectory).resolvingSymlinksInPath()
        let receipts = URL(filePath: "/private/var/db/receipts", directoryHint: .isDirectory).resolvingSymlinksInPath()

        #expect(Set(review.scanDirectories.map(\.path)) == [userLibrary.path, "/Library", receipts.path])
    }

    @Test func keepsRelatedItemsForAnotherInstalledCopy() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        _ = try fixture.write("Library/Caches/com.example.Demo")
        _ = try fixture.write("Library/Group Containers/com.example.Demo/data")

        let scan = try await fixture.scan(otherCopy: true)
        #expect(scan.candidates.count == 2)
        #expect(scan.candidates.allSatisfy { $0.disposition == .reviewOnly })
    }

    @Test @MainActor func findsPreviouslyMissedFilesInBothLibraryScopes() async throws {
        let fixture = try Fixture(info: ["CFBundleName": "Démon Tool", "CFBundleExecutable": "DemoUI"])
        defer { fixture.cleanUp() }
        let additionalLibrary = fixture.root.appending(path: "Shared/Library", directoryHint: .isDirectory)

        let updater = try fixture.write("Library/Caches/com.example.Demo.ShipIt/info").deletingLastPathComponent()
        let diagnostic = try fixture.write("Library/Logs/DiagnosticReports/DemoUI-2026-11-23-152603.ips")
        let cookies = try fixture.write("Library/Cookies/com.example.Demo.binarycookies")
        let synced = try fixture.write("Library/SyncedPreferences/com.example.Demo.plist")
        let support = try fixture.write("Library/Application Support/Vendor/Profile/com.example.Demo/data")
            .deletingLastPathComponent()
        let alternateName = try fixture.write("Library/Application Support/Demon-Tool 4/data")
            .deletingLastPathComponent()
        let history = try fixture.write(
            "Library/Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.ApplicationRecentDocuments/com.example.Demo.sfl3"
        )
        let helpCache = try fixture.write("Library/Caches/com.apple.helpd/Generated/com.example.Demo/index")
            .deletingLastPathComponent()
        let receipt = try fixture.write("Shared/Library/Receipts/com.example.Demo.bom")
        let rootItem = try fixture.write("Shared/Library/com.example.Demo.plist")
        let shared = try fixture.write("Library/Group Containers/ABCDEFG123.com.example.Demo/data")
            .deletingLastPathComponent()
        _ = try fixture.write("Library/Logs/DiagnosticReports/DemoUIOther-2026-11-23-152603.ips")
        _ = try fixture.write("Unselected/Library/SyncedPreferences/com.example.Demo.plist")

        let review = ApplicationUninstallReview(
            application: fixture.application, catalogHasOtherCopies: false,
            scanDirectories: [fixture.library, additionalLibrary])
        await review.rescan()
        let scan = try #require(review.scan)
        let items = Dictionary(uniqueKeysWithValues: scan.candidates.map { ($0.file.url.path, $0) })
        #expect(
            Set(items.keys)
                == Set(
                    [
                        updater, diagnostic, cookies, synced, support, alternateName, history, helpCache, receipt,
                        rootItem, shared,
                    ].map(\.path)))
        #expect(items[updater.path]?.evidence == .bundleIdentifierVariant)
        #expect(items[updater.path]?.disposition == .selectedByDefault)
        #expect(items[diagnostic.path]?.evidence == .diagnosticName)
        #expect(items[diagnostic.path]?.disposition == .selectedByDefault)
        #expect(items[alternateName.path]?.evidence == .applicationName)
        #expect(items[history.path]?.kind == .preference)
        #expect(items[receipt.path]?.disposition == .reviewOnly)
        #expect(items[shared.path]?.disposition == .unselectedByDefault)
    }

    @Test func usesEmbeddedComponentIdentifiersAndLaunchArguments() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        _ = try fixture.write(
            "Demo.app/Contents/Library/LoginItems/Sidekick.app/Contents/Info.plist",
            data: PropertyListSerialization.data(
                fromPropertyList: ["CFBundleIdentifier": "com.example.Sidekick", "CFBundlePackageType": "APPL"],
                format: .xml, options: 0))
        let cache = try fixture.write("Library/Caches/com.example.Sidekick")
        let job = try fixture.write(
            "Library/LaunchAgents/launch-wrapper.plist",
            data: PropertyListSerialization.data(
                fromPropertyList: ["ProgramArguments": ["/usr/bin/open", fixture.application.url.path]],
                format: .xml, options: 0))

        let scan = try await fixture.scan()
        let items = Dictionary(uniqueKeysWithValues: scan.candidates.map { ($0.file.url.path, $0) })
        #expect(Set(items.keys) == Set([cache.path, job.path]))
        #expect(items[cache.path]?.evidence == .componentBundleIdentifier)
        #expect(items[cache.path]?.disposition == .selectedByDefault)
        #expect(items[job.path]?.evidence == .launchProgram)
        #expect(items[job.path]?.disposition == .reviewOnly)
    }

    @Test func findsEmbeddedAppDiagnosticsInTheSharedLibrary() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let library = fixture.root.appending(path: "Shared/Library", directoryHint: .isDirectory)
        let executable = try fixture.writeEmbeddedApplication(
            "Contents/MacOS/Virtual Machine.app", identifier: "com.example.vm", executable: "demo_vm_app")
        let header = """
            Date/Time: 2026-12-08 22:02:20.058 +0800

            Data Source: Microstackshots

            Command: demo_vm_app
            """
        let report = try fixture.write(
            "Shared/Library/Logs/DiagnosticReports/demo_vm_app_2026-12-08-220844_Mac.diag",
            data: Data(
                """
                \(header)
                Path: \(executable.path)
                Identifier: com.example.vm

                Event: disk writes
                """.utf8))
        _ = try fixture.write(
            "Shared/Library/Logs/DiagnosticReports/demo_vm_app_2026-12-08-230000_Mac.diag",
            data: Data(
                """
                \(header)

                Event: disk writes

                Powerstats for: another process
                Path: \(executable.path)
                Identifier: com.example.vm
                """.utf8))

        let scan = try await ApplicationResidueScanner.scan(
            application: fixture.application, directories: [fixture.library, library], hasOtherCopies: false)
        #expect(scan.candidates.map(\.file.url.path) == [report.path])
        #expect(scan.candidates.first?.evidence == .diagnosticProcess)
        #expect(scan.candidates.first?.disposition == .selectedByDefault)
    }

    @Test func verifiesGenericProcessDiagnosticsWithTheirPathOrScopedIdentifier() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let identifier = "com.example.Demo.Helper"
        _ = try fixture.writeEmbeddedApplication(
            "Contents/MacOS/Helper.app", identifier: identifier, executable: "Helper")
        let sharedIdentifier = "org.example.shared.Updater"
        let updater = try fixture.writeEmbeddedApplication(
            "Contents/Frameworks/Update.framework/Versions/A/Helpers/Updater.app",
            identifier: sharedIdentifier, executable: "Updater")
        _ = try fixture.writeEmbeddedApplication(
            "Contents/Library/LoginItems/Updater.app", identifier: sharedIdentifier, executable: "Updater")

        let scoped = try fixture.write(
            "Library/Logs/DiagnosticReports/Helper-2026-12-08-000001.ips",
            data: ipsReport(identifier: identifier))
        let nested = try fixture.write(
            "Library/Logs/DiagnosticReports/Updater-2026-12-08-000002.ips",
            data: ipsReport(identifier: sharedIdentifier, executablePath: updater.path))
        _ = try fixture.write(
            "Library/Logs/DiagnosticReports/Helper-2026-12-08-000003.ips",
            data: ipsReport(
                identifier: identifier, executablePath: fixture.root.path + "/Demo.app-copy/Contents/MacOS/Helper"))
        _ = try fixture.write("Library/Logs/DiagnosticReports/Helper-2026-12-08-000004.ips")
        _ = try fixture.write(
            "Library/Logs/DiagnosticReports/Updater-2026-12-08-000005.ips",
            data: ipsReport(identifier: sharedIdentifier))

        let scan = try await fixture.scan()
        #expect(Set(scan.candidates.map(\.file.url.path)) == [scoped.path, nested.path])
        #expect(scan.candidates.allSatisfy { $0.evidence == .diagnosticProcess })
    }

    @Test func findsQualifiedNamesAndShortenedProductIdentifiers() async throws {
        let fixture = try Fixture(name: "Parallels Desktop", bundleIdentifier: "com.parallels.desktop.console")
        defer { fixture.cleanUp() }
        let qualified = try fixture.write("Library/Preferences/com.parallels.Parallels Desktop.plist")
        let events = try fixture.write("Library/Preferences/com.parallels.Parallels Desktop Events.plist")
        let statistics = try fixture.write("Library/Preferences/com.parallels.Parallels-Desktop Statistics.plist")
        let shortened = try fixture.write("Library/Preferences/com.parallels.desktop.plist")
        let hostPreference = try fixture.write(
            "Library/Preferences/ByHost/com.parallels.desktop.004602DD-EA77-467C-8351-AC390EA705C1.plist")

        _ = try fixture.write("Library/Preferences/com.other.Parallels Desktop.plist")
        _ = try fixture.write("Library/Preferences/com.parallels.Parallels Desktopper.plist")
        _ = try fixture.write("Library/Preferences/com.parallels.desktop.appstore.plist")
        _ = try fixture.write("Library/Preferences/com.parallels.webinstaller.plist")
        _ = try fixture.write("Library/Group Containers/OTHERTEAM1.com.parallels.desktop.appstore/file")

        let scan = try await fixture.scan()
        let items = Dictionary(uniqueKeysWithValues: scan.candidates.map { ($0.file.url.path, $0) })
        #expect(Set(items.keys) == Set([qualified, events, statistics, shortened, hostPreference].map(\.path)))
        #expect(items[events.path]?.evidence == .applicationName)
        #expect(items[shortened.path]?.evidence == .bundleIdentifierVariant)
        #expect(scan.candidates.allSatisfy { $0.disposition == .selectedByDefault })
    }

    @Test func keepsAnIdentifierPrefixThatDoesNotNameTheProductOutOfTheReview() async throws {
        let fixture = try Fixture(name: "Demo", bundleIdentifier: "com.example.tools.demo")
        defer { fixture.cleanUp() }
        let ownPreferences = try fixture.write("Library/Preferences/com.example.tools.demo.plist")
        _ = try fixture.write("Library/Preferences/com.example.tools.plist")

        let scan = try await fixture.scan()
        #expect(scan.candidates.map(\.file.url.path) == [ownPreferences.path])
    }

    @Test func skipsLinksInTheMiddleOfKnownSearchPaths() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let outside = try fixture.write("Unselected/Generated/com.example.Demo")
            .deletingLastPathComponent().deletingLastPathComponent()
        let cache = fixture.library.appending(path: "Caches", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: cache.appending(path: "com.apple.helpd"), withDestinationURL: outside)

        let scan = try await fixture.scan()
        #expect(scan.candidates.isEmpty)
        #expect(scan.unreadableLocations.map(\.path) == [cache.appending(path: "com.apple.helpd/Generated").path])
    }

    @Test func reportsAnUnavailableScanDirectory() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let missing = fixture.root.appending(path: "Unavailable", directoryHint: .isDirectory)

        let result = try await ApplicationResidueScanner.scan(
            application: fixture.application, directories: [missing], hasOtherCopies: false)
        #expect(result.unreadableLocations == [missing])
    }

    @Test func reportsDeniedDirectoriesAndContinuesScanning() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let denied = try fixture.write("Library/Application Support/LockedService/com.example.Demo.plist")
            .deletingLastPathComponent()
        let readable = try fixture.write("Library/Caches/com.example.Demo")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: denied.path)
        defer {
            do {
                try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: denied.path)
            } catch {
                Issue.record(error)
            }
        }

        let result = try await fixture.scan()
        #expect(result.unreadableLocations.map(\.path) == [denied.path])
        #expect(result.candidates.map(\.file.url.path) == [readable.path])
    }

    @Test func letsTheUserChooseAnExactMatchInACustomFolder() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let exact = try fixture.write("Additional/com.example.Demo.plist")
        let byName = try fixture.write("Additional/Demo.txt")

        let result = try await ApplicationResidueScanner.scan(
            application: fixture.application, directories: [exact.deletingLastPathComponent()],
            hasOtherCopies: false)
        let items = Dictionary(uniqueKeysWithValues: result.candidates.map { ($0.file.url.path, $0.disposition) })
        #expect(items[exact.path] == .selectedByDefault)
        #expect(items[byName.path] == .reviewOnly)
    }

    @Test func stopsBeforeRelatedFilesWhenTheApplicationMoveFails() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let cache = try fixture.write("Library/Caches/com.example.Demo")
        let scan = try await fixture.scan()
        let plan = ApplicationTrashPlan(
            application: scan.application, relatedItems: scan.candidates, scanDirectories: [fixture.library])
        let calls = Mutex<[String]>([])

        let outcomes = await plan.execute { url in
            calls.withLock { $0.append(url.path) }
            throw NSError(
                domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError,
                userInfo: [NSLocalizedDescriptionKey: "You don’t have permission to access the diagnostic report."])
        }

        #expect(calls.withLock { $0 } == [fixture.application.url.path])
        #expect(outcomes.count == 2)
        if case .failed(let reason) = outcomes.first?.status {
            #expect(reason.contains("在访达中"))
            #expect(!reason.contains("App 管理"))
            #expect(!reason.contains("diagnostic report"))
        } else {
            Issue.record("The application permission error should explain the Finder recovery path.")
        }
        #expect(outcomes.last?.originalURL.path == cache.path)
        if case .skipped = outcomes.last?.status {
        } else {
            Issue.record("The related item should remain when moving the app fails.")
        }
    }

    @Test func movesTheApplicationAsAdministratorBeforeMovingSelectedFiles() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let cache = try fixture.write("Library/Caches/com.example.Demo")
        let scan = try await fixture.scan()
        let plan = ApplicationTrashPlan(
            application: scan.application, relatedItems: scan.candidates, scanDirectories: [fixture.library])
        let calls = Mutex<[String]>([])
        let destination = fixture.root.appending(path: "Trash/Demo.app")

        let results = await plan.execute(
            trash: { url in
                calls.withLock { $0.append(url.path) }
                if url.path == scan.application.url.path { throw CocoaError(.fileWriteNoPermission) }
                return url
            },
            administratorTrash: { application in
                #expect(application == scan.application)
                calls.withLock { $0.append("authorize") }
                return destination
            })

        #expect(calls.withLock { $0 } == [scan.application.url.path, "authorize", cache.path])
        #expect(results.map(\.succeeded) == [true, true])
        if case .moved(let moved) = results.first?.status {
            #expect(moved == destination)
        } else {
            Issue.record("The authorized move should report the destination.")
        }
    }

    @Test func stopsTheBatchWhenAdministratorAuthorizationIsCancelled() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        _ = try fixture.write("Library/Caches/com.example.Demo")
        let scan = try await fixture.scan()
        let plan = ApplicationTrashPlan(
            application: scan.application, relatedItems: scan.candidates, scanDirectories: [fixture.library])
        let calls = Mutex<[URL]>([])

        let results = await plan.execute(
            trash: { url in
                calls.withLock { $0.append(url) }
                throw CocoaError(.fileWriteNoPermission)
            },
            administratorTrash: { _ in throw CancellationError() })

        #expect(calls.withLock { $0 } == [scan.application.url])
        #expect(results.map(\.succeeded) == [false, false])
        if case .skipped = results.last?.status {
        } else {
            Issue.record("The related move should be skipped when administrator authorization is cancelled.")
        }
    }

    @Test func doesNotRequestAdministratorAuthorizationForRelatedItems() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let cache = try fixture.write("Library/Caches/com.example.Demo")
        let scan = try await fixture.scan()
        let plan = ApplicationTrashPlan(
            application: scan.application, relatedItems: scan.candidates, scanDirectories: [fixture.library])

        let results = await plan.execute(
            trash: { url in
                if url.path == cache.path { throw CocoaError(.fileWriteNoPermission) }
                return url
            },
            administratorTrash: { _ in
                Issue.record("Only the reviewed application can require administrator authorization.")
                return nil
            })

        #expect(results.map(\.succeeded) == [true, false])
    }

    @Test @MainActor func continuesWithSelectedItemsAfterTheApplicationIsRemovedManually() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let cache = try fixture.write("Library/Caches/com.example.Demo")
        _ = try fixture.write("Library/Group Containers/com.example.Demo/data")
        let review = ApplicationUninstallReview(
            application: fixture.application, catalogHasOtherCopies: false, scanDirectories: [fixture.library])
        await review.rescan()
        let calls = Mutex<[String]>([])

        await review.moveSelection { _ in throw CocoaError(.fileWriteNoPermission) }
        #expect(review.canContinueAfterManualRemoval)
        await review.moveSelection(afterManualRemoval: true) { url in
            calls.withLock { $0.append(url.path) }
            return url
        }
        #expect(calls.withLock { $0.isEmpty })
        #expect(!review.appWasMoved)

        let trash = try fixture.write("Manual Trash/fixture").deletingLastPathComponent()
        try FileManager.default.moveItem(
            at: fixture.application.url, to: trash.appending(path: fixture.application.url.lastPathComponent))
        await review.moveSelection(afterManualRemoval: true) { url in
            calls.withLock { $0.append(url.path) }
            return url
        }
        #expect(calls.withLock { $0 } == [cache.path])
        #expect(review.outcomes?.map(\.succeeded) == [true, true])
        if case .removedManually = review.outcomes?.first?.status {
        } else {
            Issue.record("The application result should record manual removal.")
        }
    }

    @Test func skipsRelatedItemsWhenTheOriginalApplicationDirectoryIsUnavailable() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let bundle = try fixture.write("Volume/Applications/Other.app/Contents/Info.plist")
            .deletingLastPathComponent().deletingLastPathComponent()
        let app = try UninstallFile(at: bundle)
        _ = try fixture.write("Library/Caches/com.example.Demo")
        let scan = try await fixture.scan()
        let plan = ApplicationTrashPlan(
            application: app, relatedItems: scan.candidates, scanDirectories: [fixture.library])
        try FileManager.default.moveItem(
            at: fixture.root.appending(path: "Volume"), to: fixture.root.appending(path: "Unavailable"))

        let outcomes = await plan.execute(afterManualRemoval: true) { _ in
            Issue.record("An inaccessible application location should not allow a related move.")
            return nil
        }
        #expect(outcomes.map(\.succeeded) == [false, false])
    }

    @Test func revalidatesEachSelectedFileAndReportsPartialResults() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let cache = try fixture.write("Library/Caches/com.example.Demo")
        let log = try fixture.write("Library/Logs/com.example.Demo.log")
        let scan = try await fixture.scan()
        try FileManager.default.moveItem(at: cache, to: fixture.root.appending(path: "original-cache"))
        _ = try fixture.write("Library/Caches/com.example.Demo")
        let plan = ApplicationTrashPlan(
            application: scan.application, relatedItems: scan.candidates, scanDirectories: [fixture.library])
        let calls = Mutex<[String]>([])

        let result = await plan.execute { url in
            calls.withLock { $0.append(url.path) }
            return url
        }

        #expect(calls.withLock { $0 } == [fixture.application.url.path, log.path])
        #expect(result.first?.succeeded == true)
        if case .failed = result.first(where: { $0.originalURL.path == cache.path })?.status {
        } else {
            Issue.record("The file that changed after review should be reported.")
        }
        #expect(result.first(where: { $0.originalURL.path == log.path })?.succeeded == true)
    }

    @Test func rejectsRelatedItemsOutsideTheScanDirectories() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        _ = try fixture.write("Library/Caches/com.example.Demo")
        let scan = try await fixture.scan()
        let plan = ApplicationTrashPlan(
            application: scan.application, relatedItems: scan.candidates, scanDirectories: [])
        let calls = Mutex<[String]>([])

        let outcomes = await plan.execute { url in
            calls.withLock { $0.append(url.path) }
            return nil
        }
        #expect(calls.withLock { $0 } == [fixture.application.url.path])
        #expect(outcomes.map(\.succeeded) == [true, false])
    }

    @Test func rejectsMovingTheRunningBinaBundle() async throws {
        let app = try UninstallFile(at: Bundle.main.bundleURL.resolvingSymlinksInPath())
        let plan = ApplicationTrashPlan(application: app, relatedItems: [], scanDirectories: [])

        let outcomes = await plan.execute { _ in
            Issue.record("The running Bina bundle should never be moved.")
            return nil
        }
        #expect(outcomes.map(\.succeeded) == [false])
    }

    private func ipsReport(identifier: String, executablePath: String? = nil) throws -> Data {
        var report = try JSONSerialization.data(withJSONObject: ["bundleID": identifier])
        report.append(0x0A)
        let body = executablePath.map { ["procPath": $0] } ?? [:]
        report.append(try JSONSerialization.data(withJSONObject: body, options: .prettyPrinted))
        return report
    }

    private struct Fixture {
        let root: URL
        let application: InstalledApplication
        var library: URL { root.appending(path: "Library", directoryHint: .isDirectory) }

        init(
            name: String = "Demo", bundleIdentifier: String = "com.example.Demo", info overrides: [String: String] = [:]
        ) throws {
            root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
                .appending(path: UUID().uuidString, directoryHint: .isDirectory)
            application = InstalledApplication(
                url: root.appending(path: "\(name).app", directoryHint: .isDirectory),
                name: name, version: ApplicationVersion(shortVersion: "1.0", buildVersion: nil),
                bundleIdentifier: bundleIdentifier)
            let info = [
                "CFBundlePackageType": "APPL", "CFBundleIdentifier": bundleIdentifier, "CFBundleName": name,
            ].merging(overrides) { _, value in value }
            _ = try write(
                "\(application.url.lastPathComponent)/Contents/Info.plist",
                data: PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0))
            try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        }

        func scan(otherCopy: Bool = false) async throws -> ApplicationUninstallScan {
            try await ApplicationResidueScanner.scan(
                application: application, directories: [library], hasOtherCopies: otherCopy)
        }

        func write(_ path: String, data: Data = Data("test".utf8)) throws -> URL {
            let file = root.appending(path: path, directoryHint: .notDirectory)
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file)
            return file
        }

        func writeEmbeddedApplication(_ path: String, identifier: String, executable: String) throws -> URL {
            let contents = "\(application.url.lastPathComponent)/\(path)/Contents"
            _ = try write(
                "\(contents)/Info.plist",
                data: PropertyListSerialization.data(
                    fromPropertyList: [
                        "CFBundlePackageType": "APPL", "CFBundleIdentifier": identifier,
                        "CFBundleExecutable": executable,
                    ], format: .xml, options: 0))
            return try write("\(contents)/MacOS/\(executable)")
        }

        func cleanUp() {
            do {
                try FileManager.default.removeItem(at: root)
            } catch {
                Issue.record(error)
            }
        }
    }
}
