import Foundation

struct GPUSample: Equatable {
    let utilization: Double             // 0…100
    let renderer: Double?
    let tiler: Double?
    let memoryInUse: UInt64?

    init(
        utilization: Double,
        renderer: Double? = nil,
        tiler: Double? = nil,
        memoryInUse: UInt64? = nil
    ) {
        self.utilization = Self.clampPercent(utilization)
        self.renderer = renderer.map(Self.clampPercent)
        self.tiler = tiler.map(Self.clampPercent)
        self.memoryInUse = memoryInUse
    }

    private static func clampPercent(_ v: Double) -> Double {
        guard v.isFinite else { return 0 }
        return min(100, max(0, v))
    }
}
