import Foundation
import IOKit

struct GPUAppUsage: Identifiable, Equatable {
    let id: String
    let name: String
    let bundlePath: String?
    let pid: pid_t
    var percent: Double         // of the time that passed; engines can overlap
}

/// GPU time per app, from the `AppUsage` records that each client of the
/// graphics driver keeps in the IORegistry. Undocumented, so an empty result
/// is normal and simply hides the list.
final class GPUClientSampler {
    private var previous: [pid_t: UInt64] = [:]
    private var previousTime: ContinuousClock.Instant?

    func reset() {
        previous = [:]
        previousTime = nil
    }

    func sample(now: ContinuousClock.Instant, maxGap: Duration) -> [GPUAppUsage]? {
        let current = Self.readTimes()
        defer {
            previous = current
            previousTime = now
        }
        guard let previousTime, now > previousTime, now - previousTime <= maxGap else { return nil }
        let gap = (now - previousTime).components
        let elapsedNs = (Double(gap.seconds) + Double(gap.attoseconds) / 1e18) * 1e9

        var apps: [String: GPUAppUsage] = [:]
        for (pid, time) in current {
            guard let before = previous[pid], time > before,
                  let path = ProcessSampler.executablePath(pid) else { continue }
            let bundle = AppGrouping.bundlePath(forExecutable: path)
            let id = bundle ?? path
            let percent = Double(time - before) / elapsedNs * 100
            if apps[id] != nil {
                apps[id]?.percent += percent
            } else {
                let name = AppGrouping.displayName(forExecutable: bundle ?? path).replacingOccurrences(of: ".app", with: "")
                apps[id] = GPUAppUsage(id: id, name: name, bundlePath: bundle, pid: pid, percent: percent)
            }
        }
        return apps.values.sorted { $0.percent != $1.percent ? $0.percent > $1.percent : $0.id < $1.id }
    }

    private static func readTimes() -> [pid_t: UInt64] {
        var result: [pid_t: UInt64] = [:]
        forEachService(matching: "IOAccelerator") { accelerator in
            var children: io_iterator_t = 0
            guard IORegistryEntryGetChildIterator(accelerator, kIOServicePlane, &children) == KERN_SUCCESS else { return }
            defer { IOObjectRelease(children) }
            while case let client = IOIteratorNext(children), client != 0 {
                defer { IOObjectRelease(client) }
                guard let usage = property(client, "AppUsage") as? [NSDictionary], !usage.isEmpty,
                      let creator = property(client, "IOUserClientCreator") as? String,
                      let pid = pid(fromCreator: creator) else { continue }
                let time = usage.reduce(UInt64(0)) { $0 &+ (($1["accumulatedGPUTime"] as? NSNumber)?.uint64Value ?? 0) }
                result[pid, default: 0] &+= time
            }
        }
        return result
    }

    /// "pid 484, WindowServer" → 484
    static func pid(fromCreator creator: String) -> pid_t? {
        guard creator.hasPrefix("pid ") else { return nil }
        return pid_t(creator.dropFirst(4).prefix { $0.isNumber })
    }

    private static func forEachService(matching name: String, _ body: (io_service_t) -> Void) {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(name), &iterator) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(iterator) }
        while case let service = IOIteratorNext(iterator), service != 0 {
            body(service)
            IOObjectRelease(service)
        }
    }

    private static func property(_ service: io_service_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }
}
