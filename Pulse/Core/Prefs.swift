import Foundation
import Observation

enum MenuBarStyle: String, CaseIterable, Identifiable {
    case number, graph, bar

    var id: String { rawValue }
    var title: String {
        switch self {
        case .number: return "Number"
        case .graph: return "Graph"
        case .bar: return "Bar"
        }
    }
}

/// Everything the user can change, backed by UserDefaults.
@MainActor
@Observable
final class Prefs {
    static let shared = Prefs()

    @ObservationIgnored private let defaults: UserDefaults

    private var styles: [Metric: MenuBarStyle] = [:]
    @ObservationIgnored var onStyleChange: (() -> Void)?
    @ObservationIgnored var onAlertsChange: (() -> Void)?
    /// App CPU as Activity Monitor shows it, where one core is 100%.
    var cpuPerCore: Bool { didSet { defaults.set(cpuPerCore, forKey: "cpuPerCore") } }
    /// Off: only the last minute is kept, and Timeline can't look further back.
    var keepsHistory: Bool { didSet { defaults.set(keepsHistory, forKey: "keepsHistory") } }
    private(set) var alerts: Set<AlertRule>
    var range: HistoryRange { didSet { defaults.set(range.rawValue, forKey: "historyRange") } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        cpuPerCore = defaults.bool(forKey: "cpuPerCore")
        keepsHistory = defaults.object(forKey: "keepsHistory") as? Bool ?? true
        alerts = Set((defaults.stringArray(forKey: "alerts") ?? []).compactMap(AlertRule.init))
        range = defaults.string(forKey: "historyRange").flatMap(HistoryRange.init) ?? .minute
        for metric in Metric.allCases {
            styles[metric] = defaults.string(forKey: "menuBarStyle.\(metric.rawValue)").flatMap(MenuBarStyle.init)
        }
    }

    func style(_ metric: Metric) -> MenuBarStyle { styles[metric] ?? .number }

    func setStyle(_ style: MenuBarStyle, for metric: Metric) {
        styles[metric] = style
        onStyleChange?()
        defaults.set(style.rawValue, forKey: "menuBarStyle.\(metric.rawValue)")
    }

    func setAlert(_ rule: AlertRule, on: Bool) {
        if on { alerts.insert(rule) } else { alerts.remove(rule) }
        defaults.set(alerts.map(\.rawValue).sorted(), forKey: "alerts")
        onAlertsChange?()
    }
}
