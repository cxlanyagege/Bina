import AppKit
import Testing

@testable import BinaMac

@MainActor
@Suite("macOS automation events")
struct MacAutomationEnvironmentTests {
    @Test func timerFiresAfterWindowCloseAndStopRemovesObservers() async throws {
        let environment = MacAutomationEnvironment()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 120, height: 60),
            styleMask: [.titled, .closable], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        var checks = 0
        var timerObserved = false
        var timerDate: Date?
        let observedPower = environment.start {
            checks += 1
            if let timerDate, Date.now >= timerDate { timerObserved = true }
        }
        defer { environment.stop() }
        #expect(observedPower)
        window.orderBack(nil)
        #expect(window.isVisible)
        _ = environment.snapshot()
        timerDate = .now.addingTimeInterval(0.05)
        environment.scheduleNextCheck(at: timerDate)
        window.close()
        #expect(!window.isVisible)

        let deadline = ContinuousClock.now + .seconds(3)
        while !timerObserved, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(timerObserved)

        let workspace = NSWorkspace.shared
        let beforeWake = checks
        workspace.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: workspace)
        #expect(checks == beforeWake + 1)

        environment.stop()
        workspace.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: workspace)
        #expect(checks == beforeWake + 1)
    }
}
