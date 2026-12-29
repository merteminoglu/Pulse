import Foundation

/// What one app was doing at a moment in the past.
struct AppSlice: Equatable, Identifiable {
    let id: String
    let name: String
    let bundlePath: String?
    var cpu: Double         // share of the whole Mac, 0…100
    var memory: UInt64
    var disk: Double        // bytes per second

    /// Orders apps by how much they weigh on the Mac as a whole.
    var weight: Double {
        cpu * 1.5 + Double(memory) / 1_073_741_824 * 2 + disk / 10_000_000
    }
}

struct AppRecord: Equatable {
    let time: TimeInterval
    let apps: [AppSlice]    // heaviest first

    var busiest: AppSlice? { apps.max { $0.cpu < $1.cpu } }
}

/// A stretch during which the same app used the most CPU.
struct BusyRun: Equatable {
    let app: AppSlice
    var start: TimeInterval
    var end: TimeInterval
}

/// The heaviest apps over time, in the same tiers as `MetricHistory`.
/// In memory only: Pulse never writes down which apps ran.
struct AppHistory {
    static let appsPerRecord = 5
    /// Below this share of the Mac, no app counts as busy.
    static let busyShare = 9.0
    /// Apps are read every 10 s while the panel is closed.
    private static let minuteReach: TimeInterval = 11.5

    private struct Bucket {
        let index: Int
        var time = 0.0
        var count = 0.0
        var sums: [String: AppSlice] = [:]

        mutating func add(_ record: AppRecord) {
            time += record.time
            count += 1
            for app in record.apps {
                if var sum = sums[app.id] {
                    sum.cpu += app.cpu
                    sum.memory = max(sum.memory, app.memory)
                    sum.disk += app.disk
                    sums[app.id] = sum
                } else {
                    sums[app.id] = app
                }
            }
        }

        var record: AppRecord {
            let apps = sums.values.map { sum in
                var mean = sum
                mean.cpu /= count
                mean.disk /= count
                return mean
            }
            return AppRecord(time: time / count, apps: AppHistory.heaviest(apps))
        }
    }

    private struct Tier {
        let range: HistoryRange
        var records: [AppRecord] = []
        var bucket: Bucket?

        mutating func append(_ record: AppRecord) {
            let index = Int((record.time / range.step).rounded(.down))
            if let open = bucket, open.index != index {
                records.append(open.record)
                bucket = nil
            }
            var open = bucket ?? Bucket(index: index)
            open.add(record)
            bucket = open
            let cutoff = record.time - range.span - range.step
            if let first = records.first, first.time < cutoff {
                records.removeAll { $0.time < cutoff }
            }
        }
    }

    private var minute: [AppRecord] = []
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

    static func heaviest(_ apps: [AppSlice]) -> [AppSlice] {
        Array(apps.sorted {
            $0.weight != $1.weight ? $0.weight > $1.weight : $0.id < $1.id
        }.prefix(appsPerRecord))
    }

    mutating func append(time: TimeInterval, apps: [AppSlice]) {
        if let last = minute.last, time <= last.time { removeAll() }
        let record = AppRecord(time: time, apps: Self.heaviest(apps))
        minute.append(record)
        let cutoff = time - HistoryRange.minute.span - 10
        if let first = minute.first, first.time < cutoff {
            minute.removeAll { $0.time < cutoff }
        }
        if keepsLongRanges {
            hour.append(record)
            day.append(record)
        }
    }

    mutating func removeAll() {
        let keeps = keepsLongRanges
        self = AppHistory()
        keepsLongRanges = keeps
    }

    func records(_ range: HistoryRange) -> [AppRecord] {
        let tier: Tier
        switch range {
        case .minute: return minute
        case .hour: tier = hour
        case .day: tier = day
        }
        return tier.records + (tier.bucket.map { [$0.record] } ?? [])
    }

    /// The record that covers `time`, if there is one.
    func record(at time: TimeInterval, range: HistoryRange) -> AppRecord? {
        let list = records(range)
        if range == .minute {
            // A reading covers the time since the one before it.
            let covering = list.first { $0.time >= time - 0.5 } ?? list.last
            return covering.flatMap { abs($0.time - time) <= Self.minuteReach ? $0 : nil }
        }
        let best = list.min { abs($0.time - time) < abs($1.time - time) }
        return best.flatMap { abs($0.time - time) <= range.step ? $0 : nil }
    }

    /// Consecutive records with the same busiest app, joined.
    func busyRuns(_ range: HistoryRange, end: TimeInterval) -> [BusyRun] {
        var runs: [BusyRun] = []
        var previous: TimeInterval?
        for record in records(range) {
            defer { previous = record.time }
            guard let app = record.busiest, app.cpu >= Self.busyShare else { continue }
            // A live reading covers the time before it, an average the time around it.
            let start: TimeInterval, stop: TimeInterval
            if range == .minute {
                let since = previous.map { record.time - $0 <= Self.minuteReach ? $0 : record.time - 1 }
                start = since ?? record.time - 1
                stop = record.time
            } else {
                start = record.time - range.step / 2
                stop = min(end, record.time + range.step / 2)
            }
            if let last = runs.last, last.app.id == app.id, start - last.end <= range.step {
                runs[runs.count - 1].end = stop
            } else {
                runs.append(BusyRun(app: app, start: start, end: stop))
            }
        }
        return runs
    }
}
