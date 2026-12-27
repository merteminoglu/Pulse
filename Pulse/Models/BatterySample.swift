import Foundation

struct BatterySample: Equatable {
    enum State: Equatable {
        case onBattery, charging, pluggedIn, charged
    }

    let level: Double               // 0…100
    let state: State
    let minutesRemaining: Int?      // to empty or to full, whichever applies
    let systemWatts: Double?        // what the whole Mac draws
    let cycles: Int?
}
