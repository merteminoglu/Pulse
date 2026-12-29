import Foundation
import IOKit

struct RawDiskCounters: Equatable {
    let id: UInt64
    let read: UInt64
    let written: UInt64
}

/// Bytes read from and written to physical disks. Disk images are left out:
/// their traffic already shows up on the disk that holds them.
final class DiskSampler: Sampler {
    typealias Provider = () -> [RawDiskCounters]

    private let provider: Provider
    private var previous: [UInt64: RawDiskCounters] = [:]
    private var previousTime: ContinuousClock.Instant?
    var maxGap: Duration = .seconds(5)

    init(provider: Provider? = nil) {
        if let provider {
            self.provider = provider
        } else {
            let drives = Drives()
            self.provider = { drives.read() }
        }
    }

    func reset() {
        previous.removeAll()
        previousTime = nil
    }

    func sample(now: ContinuousClock.Instant) -> DiskSample? {
        let current = provider()
        defer {
            previous = Dictionary(current.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            previousTime = now
        }
        guard let previousTime, now > previousTime, now - previousTime <= maxGap else { return nil }
        let gap = (now - previousTime).components
        let seconds = Double(gap.seconds) + Double(gap.attoseconds) / 1e18

        var read: UInt64 = 0, written: UInt64 = 0
        for disk in current {
            // A disk that was just plugged in has no baseline yet.
            guard let before = previous[disk.id] else { continue }
            if disk.read > before.read { read &+= disk.read - before.read }
            if disk.written > before.written { written &+= disk.written - before.written }
        }
        return DiskSample(readPerSec: Double(read) / seconds, writePerSec: Double(written) / seconds,
                          deviceCount: current.count)
    }

    /// Name and space of the startup volume. Asks another process for the
    /// purgeable share (about 20 ms), so not something to do every tick.
    static func startupVolume() -> VolumeInfo? {
        let keys: Set<URLResourceKey> = [.volumeLocalizedNameKey, .volumeTotalCapacityKey,
                                         .volumeAvailableCapacityForImportantUsageKey]
        guard let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: keys),
              let total = values.volumeTotalCapacity,
              let available = values.volumeAvailableCapacityForImportantUsage else { return nil }
        return VolumeInfo(name: values.volumeLocalizedName ?? "Startup Disk", available: available, total: Int64(total))
    }

    /// The physical drives, looked up again now and then to notice new ones.
    private final class Drives {
        private var services: [(id: UInt64, service: io_service_t)] = []
        private var readsUntilLookup = 0

        deinit { release() }

        func read() -> [RawDiskCounters] {
            if readsUntilLookup == 0 { lookUp() }
            readsUntilLookup -= 1
            let result = services.compactMap { Self.counters($0.id, $0.service) }
            if result.count != services.count { readsUntilLookup = 0 }     // unplugged
            return result
        }

        private func release() {
            services.forEach { IOObjectRelease($0.service) }
            services = []
        }

        private func lookUp() {
            release()
            readsUntilLookup = 15
            var iterator: io_iterator_t = 0
            guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"),
                                               &iterator) == KERN_SUCCESS else { return }
            defer { IOObjectRelease(iterator) }
            while case let service = IOIteratorNext(iterator), service != 0 {
                var id: UInt64 = 0
                if IORegistryEntryGetRegistryEntryID(service, &id) == KERN_SUCCESS, !Self.isVirtual(service),
                   Self.counters(id, service) != nil {
                    services.append((id, service))
                } else {
                    IOObjectRelease(service)
                }
            }
        }

        private static func isVirtual(_ service: io_service_t) -> Bool {
            let options = IOOptionBits(kIORegistryIterateParents | kIORegistryIterateRecursively)
            let protocolInfo = IORegistryEntrySearchCFProperty(
                service, kIOServicePlane, "Protocol Characteristics" as CFString, kCFAllocatorDefault, options
            ) as? [String: Any]
            return protocolInfo?["Physical Interconnect"] as? String == "Virtual Interface"
        }

        private static func counters(_ id: UInt64, _ service: io_service_t) -> RawDiskCounters? {
            guard let stats = IORegistryEntryCreateCFProperty(service, "Statistics" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? NSDictionary,
                  let read = stats["Bytes (Read)"] as? NSNumber,
                  let written = stats["Bytes (Write)"] as? NSNumber else { return nil }
            return RawDiskCounters(id: id, read: read.uint64Value, written: written.uint64Value)
        }
    }
}
