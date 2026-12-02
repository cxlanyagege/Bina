import AppKit
import IOKit.ps
import OSLog

@MainActor
protocol AutomationEnvironment: AnyObject {
    /// Reads the conditions for an evaluation and refreshes the observed power state.
    func snapshot() -> AutomationSnapshot
    /// Returns whether power source changes can be observed.
    func start(onChange: @escaping @MainActor () -> Void) -> Bool
    func scheduleNextCheck(at date: Date?)
    func stop()
}

/// Observes changes that can affect an enabled rule and schedules only its next time boundary.
@MainActor
final class MacAutomationEnvironment: AutomationEnvironment {
    private var onChange: (@MainActor () -> Void)?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var applicationObserver: NSKeyValueObservation?
    private var powerEvents: CFRunLoopSource?
    private var lastPowerSource: AutomationPowerSource?
    private var timer: Timer?

    isolated deinit {
        stop()
    }

    func snapshot() -> AutomationSnapshot {
        let powerSource = Self.readPowerSource()
        lastPowerSource = powerSource
        let applications = NSWorkspace.shared.runningApplications.compactMap { application in
            application.isTerminated ? nil : application.bundleIdentifier?.lowercased()
        }
        return AutomationSnapshot(
            date: .now, calendar: .autoupdatingCurrent, powerSource: powerSource,
            runningApplicationIDs: Set(applications))
    }

    func start(onChange: @escaping @MainActor () -> Void) -> Bool {
        stop()
        self.onChange = onChange
        let workspace = NSWorkspace.shared
        observe(NSWorkspace.didWakeNotification, in: workspace.notificationCenter)
        applicationObserver = workspace.observe(\.runningApplications, options: []) { [weak self] _, _ in
            Task { @MainActor in self?.onChange?() }
        }
        observe(.NSSystemClockDidChange, in: .default)
        observe(.NSSystemTimeZoneDidChange, in: .default)

        let context = Unmanaged.passUnretained(self).toOpaque()
        guard
            let source = IOPSNotificationCreateRunLoopSource(
                { context in
                    guard let context else { return }
                    let environment = Unmanaged<MacAutomationEnvironment>.fromOpaque(context).takeUnretainedValue()
                    MainActor.assumeIsolated { environment.powerDidChange() }
                }, context)?.takeRetainedValue()
        else {
            Logger(subsystem: Bundle.main.bundleIdentifier ?? "Bina", category: "Automation")
                .error("Could not register for power source changes")
            return false
        }

        powerEvents = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        return true
    }

    func scheduleNextCheck(at date: Date?) {
        timer?.invalidate()
        timer = nil
        guard let date else { return }
        let timer = Timer(fire: date, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.timer = nil
                self?.onChange?()
            }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func stop() {
        scheduleNextCheck(at: nil)
        if let powerEvents {
            CFRunLoopSourceInvalidate(powerEvents)
            self.powerEvents = nil
        }
        for (center, observer) in observers {
            center.removeObserver(observer)
        }
        observers.removeAll()
        applicationObserver?.invalidate()
        applicationObserver = nil
        lastPowerSource = nil
        onChange = nil
    }

    private func observe(_ name: Notification.Name, in center: NotificationCenter) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.onChange?() }
        }
        observers.append((center, token))
    }

    private func powerDidChange() {
        if Self.readPowerSource() != lastPowerSource { onChange?() }
    }

    private static func readPowerSource() -> AutomationPowerSource? {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
            let source = IOPSGetProvidingPowerSourceType(snapshot)?.takeUnretainedValue()
        else { return nil }
        switch source as String {
        case kIOPMACPowerKey: return .external
        case kIOPMBatteryPowerKey: return .battery
        default: return nil
        }
    }
}
