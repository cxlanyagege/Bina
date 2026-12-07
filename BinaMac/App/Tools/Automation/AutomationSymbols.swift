enum AutomationSymbol {
    static let timeWindow = "clock"
    static let powerSource = "bolt"
    static let application = "macwindow"
    static let keepAwake = "switch.2"
    static let shortcut = "square.stack.3d.up"
    static let restoreSettings = "arrow.counterclockwise"
}

extension AutomationCondition {
    var systemImage: String {
        switch self {
        case .timeWindow: AutomationSymbol.timeWindow
        case .powerSource(let source): source.systemImage
        case .applicationRunning: AutomationSymbol.application
        }
    }
}

extension AutomationPowerSource {
    var systemImage: String {
        switch self {
        case .external: "powerplug"
        case .battery: "battery.100percent"
        }
    }
}

extension AutomationAction {
    var systemImage: String {
        switch self {
        case .setKeepAwake(let setting, _): setting.systemImage
        case .runShortcut: AutomationSymbol.shortcut
        }
    }
}

extension KeepAwakeSetting {
    var systemImage: String {
        switch self {
        case .displayAwake: "sun.max"
        case .preventIdleSleep: "moon.zzz"
        case .slowRefresh: "speedometer"
        }
    }
}
