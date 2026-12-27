import SwiftUI

enum Thresholds {
    static func pressureColor(_ p: MemoryPressure) -> Color {
        switch p {
        case .normal: return Palette.good
        case .warning: return Palette.warning
        case .critical: return Palette.critical
        }
    }

    static func pressureLabel(_ p: MemoryPressure) -> String {
        switch p {
        case .normal: return "Normal"
        case .warning: return "Elevated"
        case .critical: return "Critical"
        }
    }
}
