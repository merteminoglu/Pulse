import Darwin
import Foundation

/// CPU, memory, disk and energy per app, from `proc_pid_rusage`.
/// Only this user's processes can be read; the rest is the caller's to
/// account for as the difference to the system totals.
final class ProcessSampler: Sampler {
    private struct Reading {
        let startTime: UInt64
        /// Identifies the program: `exec` changes it, but not the pid.
        let program: UUID
        let cpuNs: UInt64
        let diskBytes: UInt64
        let energyNj: UInt64
        let footprint: UInt64
    }

    /// What is known about a process: its app, resolved once and checked
    /// against the start time so a reused pid is never filed under the old
    /// name, and its last counters.
    private struct Tracked {
        let appIndex: Int
        /// Runs the app bundle's own executable rather than a helper's.
        let isMain: Bool
        var last: Reading
        var generation: UInt32
    }

    /// An app seen since launch. Indexed rather than looked up by path, so a
    /// tick doesn't hash a string per process.
    private struct App {
        let id: String
        let name: String
        let bundlePath: String?
    }

    private var tracked: [pid_t: Tracked] = [:]
    private var generation: UInt32 = 0
    private var apps: [App] = []
    private var appIndexByID: [String: Int] = [:]
    private var previousTime: ContinuousClock.Instant?
    private var previousAbsoluteTime: UInt64 = 0
    /// Processes we may not read (other users' and root's): over a third of
    /// all pids. Skipped until they exit, rather than failing every tick.
    private var deniedPIDs: Set<pid_t> = []
    /// A longer gap since the last reading means sleep/wake: start over.
    var maxGap: Duration = .seconds(5)

    /// The app whose processes are listed one by one in `detail`.
    var detailAppID: String? {
        didSet { if detailAppID != oldValue { detail = [] } }
    }
    private(set) var detail: [ProcessUsage] = []

    private static let timebase: (numer: UInt64, denom: UInt64) = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return (UInt64(max(1, info.numer)), UInt64(max(1, info.denom)))
    }()

    func reset() {
        previousTime = nil
        deniedPIDs.removeAll()
        detail = []
    }

    /// Nil on the first reading: CPU, disk and energy are differences.
    func sample(now: ContinuousClock.Instant) -> [AppUsage]? {
        let pids = Self.allPIDs()
        guard !pids.isEmpty else { return nil }
        // Forget pids that exited, so a reused one is tried again. Now and
        // then is enough: pids only come round again after tens of thousands.
        if !deniedPIDs.isEmpty, generation % 10 == 0 {
            deniedPIDs.formIntersection(pids)
        }

        var elapsed: Double?
        if let previousTime {
            let gap = now - previousTime
            let seconds = Double(gap.components.seconds) + Double(gap.components.attoseconds) / 1e18
            if seconds > 0, gap <= maxGap { elapsed = seconds }
        }
        let sinceAbsoluteTime = previousAbsoluteTime
        previousTime = now
        previousAbsoluteTime = mach_absolute_time()

        generation &+= 1
        var seen = 0
        var usage: [AppUsage?] = Array(repeating: nil, count: apps.count)
        var children: [ProcessUsage] = []
        let detailIndex = detailAppID.flatMap { appIndexByID[$0] }

        for pid in pids where pid > 0 && !deniedPIDs.contains(pid) {
            guard let r = Self.read(pid) else {
                if errno == EPERM { deniedPIDs.insert(pid) }
                continue
            }

            // A process that started since the last reading did all its work
            // within it: short compiler runs would vanish otherwise.
            var base: Reading?
            let process: Tracked
            let earlier = tracked[pid].flatMap { $0.last.startTime == r.startTime ? $0 : nil }
            if var known = earlier, known.last.program == r.program {
                base = known.last
                known.last = r
                known.generation = generation
                tracked[pid] = known
                process = known
            } else {
                guard let path = Self.executablePath(pid) else { continue }
                let index = appIndex(forExecutable: path)
                let isMain = apps[index].bundlePath.map { path.hasPrefix($0 + "/Contents/MacOS/") } ?? false
                process = Tracked(appIndex: index, isMain: isMain, last: r, generation: generation)
                tracked[pid] = process
                if apps.count > usage.count { usage.append(nil) }
                if let earlier {
                    base = earlier.last     // same process, its counters go on
                } else if r.startTime >= sinceAbsoluteTime {
                    base = Reading(startTime: r.startTime, program: r.program, cpuNs: 0, diskBytes: 0, energyNj: 0, footprint: 0)
                }
            }
            seen += 1

            var cpu = 0.0, disk = 0.0, watts = 0.0
            if let elapsed, let base {
                cpu = Self.rate(r.cpuNs, base.cpuNs, elapsed) / 1e9 * 100
                disk = Self.rate(r.diskBytes, base.diskBytes, elapsed)
                watts = Self.rate(r.energyNj, base.energyNj, elapsed) / 1e9
            }

            if usage[process.appIndex] == nil {
                let app = apps[process.appIndex]
                usage[process.appIndex] = AppUsage(
                    id: app.id, name: app.name, bundlePath: app.bundlePath, mainPID: pid,
                    cpuPercent: cpu, memoryBytes: r.footprint, diskPerSec: disk, watts: watts)
            } else {
                // In place: copying the entry out would retain its strings.
                usage[process.appIndex]!.cpuPercent += cpu
                usage[process.appIndex]!.memoryBytes += r.footprint
                usage[process.appIndex]!.diskPerSec += disk
                usage[process.appIndex]!.watts += watts
                usage[process.appIndex]!.processCount += 1
                if process.isMain { usage[process.appIndex]!.mainPID = pid }
            }

            if process.appIndex == detailIndex {
                let name = Self.executablePath(pid).map(AppGrouping.displayName) ?? apps[process.appIndex].name
                children.append(ProcessUsage(id: pid, name: name, cpuPercent: cpu, memoryBytes: r.footprint))
            }
        }

        // Processes that exited; only looked for when the numbers don't match.
        if tracked.count != seen {
            tracked = tracked.filter { $0.value.generation == generation }
        }
        guard elapsed != nil else { return nil }
        detail = children.sorted {
            $0.cpuPercent != $1.cpuPercent ? $0.cpuPercent > $1.cpuPercent : $0.memoryBytes > $1.memoryBytes
        }
        return usage.compactMap { $0 }
    }

    private func appIndex(forExecutable path: String) -> Int {
        let bundle = AppGrouping.bundlePath(forExecutable: path)
        let id = bundle ?? path
        if let index = appIndexByID[id] { return index }
        var name = AppGrouping.displayName(forExecutable: path)
        if let bundle {
            name = FileManager.default.displayName(atPath: bundle)
            if name.hasSuffix(".app") { name.removeLast(4) }
        }
        apps.append(App(id: id, name: name, bundlePath: bundle))
        appIndexByID[id] = apps.count - 1
        return apps.count - 1
    }

    // MARK: - Ranking

    /// The largest `limit` entries by `value`, ties in name order, in one
    /// pass: most entries lose to the current last place on the value alone.
    static func top(_ list: [AppUsage], limit: Int, by value: (AppUsage) -> Double) -> [AppUsage] {
        guard limit > 0 else { return [] }
        func ranksBefore(_ a: AppUsage, _ b: AppUsage) -> Bool {
            let x = value(a), y = value(b)
            return x != y ? x > y : a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        var top: [AppUsage] = []
        top.reserveCapacity(min(limit, list.count) + 1)
        for entry in list {
            if top.count == limit, !ranksBefore(entry, top[limit - 1]) { continue }
            var index = top.count
            while index > 0, ranksBefore(entry, top[index - 1]) { index -= 1 }
            top.insert(entry, at: index)
            if top.count > limit { top.removeLast() }
        }
        return top
    }

    // MARK: - System calls

    private static func rate(_ current: UInt64, _ base: UInt64, _ seconds: Double) -> Double {
        current > base ? Double(current - base) / seconds : 0
    }

    private static func read(_ pid: pid_t) -> Reading? {
        var usage = rusage_info_v6()
        let rc = withUnsafeMutablePointer(to: &usage) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V6, $0)
            }
        }
        guard rc == 0 else { return nil }
        let ticks = usage.ri_user_time &+ usage.ri_system_time
        let ns = (ticks / timebase.denom) &* timebase.numer &+ ((ticks % timebase.denom) &* timebase.numer) / timebase.denom
        return Reading(
            startTime: usage.ri_proc_start_abstime,
            program: UUID(uuid: usage.ri_uuid),
            cpuNs: ns,
            diskBytes: usage.ri_diskio_bytesread &+ usage.ri_diskio_byteswritten,
            energyNj: usage.ri_energy_nj,
            footprint: usage.ri_phys_footprint)
    }

    static func allPIDs() -> [pid_t] {
        let byteCount = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
        guard byteCount > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(byteCount) / MemoryLayout<pid_t>.stride + 32)
        let actual = pids.withUnsafeMutableBytes {
            proc_listpids(UInt32(PROC_ALL_PIDS), 0, $0.baseAddress, Int32($0.count))
        }
        guard actual > 0 else { return [] }
        pids.removeLast(pids.count - Int(actual) / MemoryLayout<pid_t>.stride)
        return pids
    }

    static func executablePath(_ pid: pid_t) -> String? {
        withUnsafeTemporaryAllocation(of: CChar.self, capacity: Int(MAXPATHLEN) * 4) { buffer in
            guard let base = buffer.baseAddress, proc_pidpath(pid, base, UInt32(buffer.count)) > 0 else { return nil }
            return String(cString: base)
        }
    }
}
