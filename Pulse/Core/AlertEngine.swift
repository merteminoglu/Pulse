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
    /// The app the alert is about, if it is about one.
    var appID: String?
}

/// What a click on an alert opens: the place that explains it.
enum AlertDestination: Equatable {
    /// Timeline, at the moment the alert fired.
    case timeline(TimeInterval)
    /// A full disk took weeks to fill; no single moment explains it.
    case disk
    case app(String)

    init(_ message: AlertMessage, time: TimeInterval) {
        switch message.rule {
        case .cpu, .memory, .busyApp: self = .timeline(time)
        case .diskSpace: self = .disk
        case .unidentifiedApp: self = message.appID.map(Self.app) ?? .timeline(time)
        }
    }

    /// Travels with the notification, which may outlive this run of Pulse.
    var userInfo: [String: Any] {
        switch self {
        case .timeline(let time): return ["time": time]
        case .disk: return ["disk": true]
        case .app(let id): return ["app": id]
        }
    }

    init?(userInfo: [AnyHashable: Any]) {
        if let time = userInfo["time"] as? TimeInterval { self = .timeline(time) }
        else if let id = userInfo["app"] as? String { self = .app(id) }
        else if userInfo["disk"] != nil { self = .disk }
        else { return nil }
    }
}

/// Turns readings into alerts: a condition has to hold for a while, fires
/// once, and only re-arms after it has clearly ended.
struct AlertEngine {
    static let cpuLimit = 90.0, cpuHold: TimeInterval = 120
    static let memoryHold: TimeInterval = 15
    static let diskLimit: Int64 = 10_000_000_000
    static let appLimit = 50.0, appHold: TimeInterval = 300
    /// Readings further apart than this don't join up: the Mac was asleep.
    static let maxGap: TimeInterval = 30

    private struct Condition {
        private var since: TimeInterval?
        private var hasFired = false

        mutating func restartClock() { since = nil }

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
    private var lastTime: TimeInterval?

    /// Forgets the rules that were turned off, so each starts over when it is
    /// turned on again.
    mutating func reset(except enabled: Set<AlertRule>) {
        if !enabled.contains(.cpu) { cpu = Condition() }
        if !enabled.contains(.memory) { memory = Condition() }
        if !enabled.contains(.diskSpace) { disk = Condition() }
        if !enabled.contains(.busyApp) { app = Condition(); appID = nil }
        if !enabled.contains(.unidentifiedApp) { reported = [] }
    }

    /// Something an enabled alert waits on is going on right now.
    static func isBuilding(_ r: AlertReadings, enabled: Set<AlertRule>) -> Bool {
        (enabled.contains(.cpu) && (r.cpu ?? 0) > cpuLimit)
            || (enabled.contains(.memory) && (r.pressure ?? .normal) != .normal)
    }

    mutating func evaluate(_ r: AlertReadings, enabled: Set<AlertRule>, now: TimeInterval) -> [AlertMessage] {
        var out: [AlertMessage] = []
        if let lastTime, now < lastTime || now - lastTime > Self.maxGap {
            cpu.restartClock()
            memory.restartClock()
            app.restartClock()
        }
        lastTime = now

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
            // Another app only takes over once it is busy itself. Until then
            // the one being timed uses no more than the one on top.
            if let top = r.busiestApp, top.id != appID, top.share > Self.appLimit {
                appID = top.id
                app = Condition()
            }
            if let top = r.busiestApp,
               app.update(isOn: top.id == appID && top.share > Self.appLimit, isClear: top.share < Self.appLimit - 15,
                          hold: Self.appHold, now: now) {
                out.append(AlertMessage(rule: .busyApp, title: "\(top.name) has been busy for 5 minutes",
                                        body: "It is using \(Fmt.percent(top.share)) of this Mac's CPU.", appID: top.id))
            }
        }
        if enabled.contains(.unidentifiedApp) {
            for found in r.unidentifiedApps where reported.insert(found.path).inserted {
                out.append(AlertMessage(rule: .unidentifiedApp, title: "\(found.name) has no developer signature",
                                        body: found.path, appID: found.id))
            }
        }
        return out
    }
}
