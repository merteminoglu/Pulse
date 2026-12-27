import Foundation

enum AlertRule: String, CaseIterable, Identifiable {
    case cpu, memory, diskSpace, busyApp, unidentifiedApp

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cpu: return "CPU above 90% for 2 minutes"
        case .memory: return "Memory pressure is high"
        case .diskSpace: return "Less than 10 GB of disk space left"
        case .busyApp: return "One app above 50% CPU for 5 minutes"
        case .unidentifiedApp: return "An app without a developer signature uses CPU"
        }
    }

    /// Needs a process walk in the background.
    var needsApps: Bool { self == .busyApp || self == .unidentifiedApp }
}

struct AlertReadings {
    var cpu: Double?
    var pressure: MemoryPressure?
    var diskAvailable: Int64?
    /// The app using the most CPU, and its share of the Mac.
    var busiestApp: (id: String, name: String, share: Double)?
    /// Apps seen without a developer signature while using CPU.
    var unidentifiedApps: [(id: String, name: String, path: String)] = []
}

struct AlertMessage: Equatable {
    let rule: AlertRule
    let title: String
    let body: String
}

/// Turns readings into alerts: a condition has to hold for a while, fires
/// once, and only re-arms after it has clearly ended.
struct AlertEngine {
    static let cpuLimit = 90.0, cpuHold: TimeInterval = 120
    static let memoryHold: TimeInterval = 15
    static let diskLimit: Int64 = 10_000_000_000
    static let appLimit = 50.0, appHold: TimeInterval = 300

    private struct Condition {
        var since: TimeInterval?
        var hasFired = false

        /// True once, when `isOn` has held for `hold` seconds.
        mutating func update(isOn: Bool, isClear: Bool, hold: TimeInterval, now: TimeInterval) -> Bool {
            if isOn {
                let start = since ?? now
                since = start
                if !hasFired, now - start >= hold {
                    hasFired = true
                    return true
                }
            } else {
                since = nil
                if isClear { hasFired = false }
            }
            return false
        }
    }

    private var cpu = Condition()
    private var memory = Condition()
    private var disk = Condition()
    private var app = Condition()
    private var appID: String?
    private var reported: Set<String> = []

    mutating func evaluate(_ r: AlertReadings, enabled: Set<AlertRule>, now: TimeInterval) -> [AlertMessage] {
        var out: [AlertMessage] = []

        if enabled.contains(.cpu), let value = r.cpu,
           cpu.update(isOn: value > Self.cpuLimit, isClear: value < Self.cpuLimit - 15, hold: Self.cpuHold, now: now) {
            let who = r.busiestApp.map { "\($0.name) is using the most." } ?? "Open Pulse to see what is using it."
            out.append(AlertMessage(rule: .cpu, title: "CPU has been above 90% for 2 minutes", body: who))
        }
        if enabled.contains(.memory), let pressure = r.pressure,
           memory.update(isOn: pressure != .normal, isClear: pressure == .normal, hold: Self.memoryHold, now: now) {
            out.append(AlertMessage(rule: .memory, title: "Memory is running low",
                                    body: "Quitting an app you don't need will help. Open Pulse to see the largest."))
        }
        if enabled.contains(.diskSpace), let available = r.diskAvailable,
           disk.update(isOn: available < Self.diskLimit, isClear: available > Self.diskLimit + 2_000_000_000, hold: 0, now: now) {
            out.append(AlertMessage(rule: .diskSpace, title: "Your startup disk is almost full",
                                    body: "\(Fmt.bytes(UInt64(max(0, available)))) available."))
        }
        if enabled.contains(.busyApp) {
            let top = r.busiestApp
            if let top, top.id != appID {
                appID = top.id
                app = Condition()
            }
            if let top, app.update(isOn: top.share > Self.appLimit, isClear: top.share < Self.appLimit - 15,
                                   hold: Self.appHold, now: now) {
                out.append(AlertMessage(rule: .busyApp, title: "\(top.name) has been busy for 5 minutes",
                                        body: "It is using \(Fmt.percent(top.share)) of this Mac's CPU."))
            }
        }
        if enabled.contains(.unidentifiedApp) {
            for found in r.unidentifiedApps where reported.insert(found.path).inserted {
                out.append(AlertMessage(rule: .unidentifiedApp, title: "\(found.name) has no developer signature",
                                        body: found.path))
            }
        }
        return out
    }
}
