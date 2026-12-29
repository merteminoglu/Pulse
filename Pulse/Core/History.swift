import Foundation

/// A reading that can be averaged into a longer history bucket.
protocol Averageable {
    static func + (a: Self, b: Self) -> Self
    func divided(by n: Double) -> Self
}

struct CPUPoint: Averageable, Equatable {
    var user: Double
    var system: Double
    var cores: [Float]
    var total: Double { user + system }

    static func + (a: Self, b: Self) -> Self {
        var cores = a.cores
        for i in 0..<min(cores.count, b.cores.count) { cores[i] += b.cores[i] }
        return Self(user: a.user + b.user, system: a.system + b.system, cores: cores)
    }
    func divided(by n: Double) -> Self {
        Self(user: user / n, system: system / n, cores: cores.map { $0 / Float(n) })
    }
}

struct MemoryPoint: Averageable, Equatable {
    var app: Double
    var wired: Double
    var compressed: Double
    var swap: Double
    var pressure: Double    // 0…100
    var used: Double { app + wired + compressed }

    static func + (a: Self, b: Self) -> Self {
        Self(app: a.app + b.app, wired: a.wired + b.wired, compressed: a.compressed + b.compressed,
             swap: a.swap + b.swap, pressure: a.pressure + b.pressure)
    }
    func divided(by n: Double) -> Self {
        Self(app: app / n, wired: wired / n, compressed: compressed / n, swap: swap / n, pressure: pressure / n)
    }
}

/// Two rates in bytes per second: read and write, or download and upload.
struct RatePoint: Averageable, Equatable {
    var inbound: Double
    var outbound: Double
    var total: Double { inbound + outbound }

    static func + (a: Self, b: Self) -> Self {
        Self(inbound: a.inbound + b.inbound, outbound: a.outbound + b.outbound)
    }
    func divided(by n: Double) -> Self { Self(inbound: inbound / n, outbound: outbound / n) }
}

struct BatteryPoint: Averageable, Equatable {
    var level: Double       // 0…100
    var watts: Double?      // not every Mac says

    static func + (a: Self, b: Self) -> Self {
        Self(level: a.level + b.level, watts: a.watts.flatMap { x in b.watts.map { x + $0 } })
    }
    func divided(by n: Double) -> Self { Self(level: level / n, watts: watts.map { $0 / n }) }
}

extension Double: Averageable {
    func divided(by n: Double) -> Double { self / n }
}

/// Every metric at one moment. A metric that wasn't sampled is nil.
struct Snapshot: Equatable {
    var time: TimeInterval      // seconds since the reference date
    var cpu: CPUPoint?
    var gpu: Double?
    var memory: MemoryPoint?
    var disk: RatePoint?
    var network: RatePoint?
    var battery: BatteryPoint?
}

enum HistoryRange: String, CaseIterable, Identifiable {
    case minute, hour, day

    var id: String { rawValue }

    var span: TimeInterval {
        switch self {
        case .minute: return 60
        case .hour: return 3_600
        case .day: return 86_400
        }
    }

    /// Length of one averaged point; the minute tier keeps every tick.
    var step: TimeInterval {
        switch self {
        case .minute: return 1
        case .hour: return 30
        case .day: return 600
        }
    }

    var label: String {
        switch self {
        case .minute: return "1m"
        case .hour: return "1h"
        case .day: return "24h"
        }
    }

    var spokenLabel: String {
        switch self {
        case .minute: return "1 minute"
        case .hour: return "1 hour"
        case .day: return "24 hours"
        }
    }
}

private struct Mean<Value: Averageable> {
    private var sum: Value?
    private var count = 0.0

    mutating func add(_ value: Value?) {
        guard let value else { return }
        sum = sum.map { $0 + value } ?? value
        count += 1
    }
    var value: Value? { sum?.divided(by: count) }
}

/// Averages the ticks that fall into one step of a longer tier.
private struct SnapshotBucket {
    let index: Int
    private var time = Mean<Double>()
    private var cpu = Mean<CPUPoint>()
    private var gpu = Mean<Double>()
    private var memory = Mean<MemoryPoint>()
    private var disk = Mean<RatePoint>()
    private var network = Mean<RatePoint>()
    private var battery = Mean<BatteryPoint>()

    init(index: Int) { self.index = index }

    mutating func add(_ s: Snapshot) {
        time.add(s.time)
        cpu.add(s.cpu)
        gpu.add(s.gpu)
        memory.add(s.memory)
        disk.add(s.disk)
        network.add(s.network)
        battery.add(s.battery)
    }

    var snapshot: Snapshot? {
        time.value.map {
            Snapshot(time: $0, cpu: cpu.value, gpu: gpu.value, memory: memory.value,
                     disk: disk.value, network: network.value, battery: battery.value)
        }
    }
}

/// The last minute tick by tick, the last hour in 30 s means and the last day
/// in 10 min means. Kept in memory only, so quitting Pulse forgets it.
struct MetricHistory {
    private struct Tier {
        let range: HistoryRange
        var points: [Snapshot] = []
        var bucket: SnapshotBucket?

        mutating func append(_ s: Snapshot) {
            let index = Int((s.time / range.step).rounded(.down))
            if let open = bucket, open.index != index {
                if let point = open.snapshot { points.append(point) }
                bucket = nil
            }
            var open = bucket ?? SnapshotBucket(index: index)
            open.add(s)
            bucket = open
            prune(now: s.time)
        }

        mutating func prune(now: TimeInterval) {
            let cutoff = now - range.span - range.step
            if let first = points.first, first.time < cutoff {
                points.removeAll { $0.time < cutoff }
            }
        }
    }

    private(set) var minute: [Snapshot] = []
    private var hour = Tier(range: .hour)
    private var day = Tier(range: .day)
    /// Off: only the last minute is kept.
    var keepsLongRanges = true {
        didSet {
            guard !keepsLongRanges else { return }
            hour = Tier(range: .hour)
            day = Tier(range: .day)
        }
    }

    var last: Snapshot? { minute.last }

    mutating func append(_ s: Snapshot) {
        if let last = minute.last, s.time <= last.time {
            // The clock was set back: times would no longer be in order.
            let keeps = keepsLongRanges
            self = MetricHistory()
            keepsLongRanges = keeps
        }
        minute.append(s)
        let cutoff = s.time - HistoryRange.minute.span - 1
        if let first = minute.first, first.time < cutoff {
            minute.removeAll { $0.time < cutoff }
        }
        if keepsLongRanges {
            hour.append(s)
            day.append(s)
        }
    }

    /// Points in time order. The longer ranges end with the bucket still being
    /// filled and the current reading, so the line always reaches "now".
    func points(_ range: HistoryRange) -> [Snapshot] {
        let tier: Tier
        switch range {
        case .minute: return minute
        case .hour: tier = hour
        case .day: tier = day
        }
        var result = tier.points
        if let open = tier.bucket?.snapshot, open.time < (last?.time ?? .infinity) { result.append(open) }
        if let last { result.append(last) }
        return result
    }
}

extension Array where Element == Snapshot {
    /// The point closest to `time`, unless even that one is further away than
    /// `tolerance` (the Mac was asleep, or Pulse wasn't running yet).
    func nearest(to time: TimeInterval, tolerance: TimeInterval) -> Snapshot? {
        guard let best = self.min(by: { abs($0.time - time) < abs($1.time - time) }),
              abs(best.time - time) <= tolerance else { return nil }
        return best
    }
}

/// Maps a stretch of time onto a chart's width.
struct Timeframe: Equatable {
    let range: HistoryRange
    let end: TimeInterval
    /// Two points further apart than this are not joined by a line.
    let maxGap: TimeInterval

    init(range: HistoryRange, end: TimeInterval, interval: Int) {
        self.range = range
        self.end = end
        maxGap = range == .minute ? Swift.max(5, 2.5 * Double(interval)) : 2.5 * range.step
    }

    var start: TimeInterval { end - range.span }
    func fraction(_ time: TimeInterval) -> Double { (time - start) / range.span }
    func time(_ fraction: Double) -> TimeInterval { start + fraction * range.span }

    /// Stretches without data, wide enough to be worth labelling.
    func gaps(in points: [Snapshot], minimumFraction: Double) -> [(start: Double, end: Double, isLeading: Bool)] {
        var result: [(start: Double, end: Double, isLeading: Bool)] = []
        var previous = start
        var isLeading = true
        for point in points where point.time >= start {
            if point.time - previous > maxGap {
                let a = fraction(previous), b = fraction(point.time)
                if b - a >= minimumFraction { result.append((a, b, isLeading)) }
            }
            previous = point.time
            isLeading = false
        }
        return result
    }
}
