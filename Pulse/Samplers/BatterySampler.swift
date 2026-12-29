import Foundation
import IOKit
import IOKit.ps

/// Nil on a Mac without a battery.
final class BatterySampler: Sampler {
    private let service: io_service_t
    private var last: BatterySample?
    private var lastRead: ContinuousClock.Instant?
    /// The battery controller itself only updates every few seconds.
    private static let minimumInterval: Duration = .milliseconds(4_500)

    init?() {
        service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        guard read() != nil else {
            IOObjectRelease(service)
            return nil
        }
    }

    deinit { IOObjectRelease(service) }

    func reset() { lastRead = nil }

    func sample(now: ContinuousClock.Instant) -> BatterySample? {
        if let last, let lastRead, now - lastRead < Self.minimumInterval { return last }
        lastRead = now
        last = read()
        return last
    }

    private func read() -> BatterySample? {
        guard let current = number("CurrentCapacity")?.doubleValue else { return nil }
        let isCharging = number("IsCharging")?.boolValue ?? false
        let isExternal = number("ExternalConnected")?.boolValue ?? false
        let isFull = number("FullyCharged")?.boolValue ?? false

        let state: BatterySample.State
        if !isExternal { state = .onBattery }
        else if isCharging { state = .charging }
        else if isFull { state = .charged }
        else { state = .pluggedIn }

        let telemetry = property("PowerTelemetryData") as? NSDictionary
        let load = (telemetry?["SystemLoad"] as? NSNumber)?.doubleValue ?? 0
        return BatterySample(
            level: Self.level(current: current, maximum: number("MaxCapacity")?.doubleValue),
            state: state,
            minutesRemaining: Self.minutesRemaining(state),
            // Milliwatts; anything outside a laptop's range is a misread.
            systemWatts: load > 0 && load < 400_000 ? load / 1_000 : last?.systemWatts,
            cycles: number("CycleCount")?.intValue)
    }

    /// Percent. Apple silicon reports it as such, with 100 as the maximum;
    /// Intel Macs report both in milliampere hours.
    static func level(current: Double, maximum: Double?) -> Double {
        let full = maximum.flatMap { $0 > 0 ? $0 : nil } ?? 100
        return min(100, max(0, current / full * 100))
    }

    private static func minutesRemaining(_ state: BatterySample.State) -> Int? {
        switch state {
        case .onBattery:
            let seconds = IOPSGetTimeRemainingEstimate()
            return seconds > 0 ? Int(seconds / 60) : nil
        case .charging:
            guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
                  let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
            for source in sources {
                guard let details = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                      let minutes = details[kIOPSTimeToFullChargeKey] as? Int, minutes > 0 else { continue }
                return minutes
            }
            return nil
        case .pluggedIn, .charged:
            return nil
        }
    }

    private func property(_ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    private func number(_ key: String) -> NSNumber? { property(key) as? NSNumber }
}
