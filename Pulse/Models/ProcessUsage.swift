import Foundation

/// One process, as listed in an app's detail view.
struct ProcessUsage: Identifiable, Equatable {
    let id: pid_t
    let name: String
    let cpuPercent: Double              // may exceed 100 (multi-core)
    let memoryBytes: UInt64             // phys_footprint
}

/// An app with everything that runs on its behalf, or a plain executable.
struct AppUsage: Identifiable, Equatable {
    let id: String                      // bundle path, or executable path
    let name: String
    let bundlePath: String?
    var mainPID: pid_t                  // the bundle's own executable, if it runs
    var cpuPercent: Double = 0          // 100 = one core
    var memoryBytes: UInt64 = 0
    var diskPerSec: Double = 0          // read and written, bytes/s
    var watts: Double = 0
    var processCount: Int = 1
}
