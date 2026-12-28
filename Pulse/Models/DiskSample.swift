import Foundation

struct DiskSample: Equatable {
    let readPerSec: Double      // bytes/s, all physical disks together
    let writePerSec: Double
    let deviceCount: Int
}

struct VolumeInfo: Equatable {
    let name: String
    let available: Int64
    let total: Int64

    var usedFraction: Double {
        total > 0 ? min(1, max(0, 1 - Double(available) / Double(total))) : 0
    }
}
