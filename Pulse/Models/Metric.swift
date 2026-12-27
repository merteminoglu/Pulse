import Foundation

/// A menu bar item and the panel it opens. The raw value is part of the
/// status item's autosave name, so it must not change.
enum Metric: String, CaseIterable, Identifiable {
    case cpu
    case gpu
    case memory
    case disk
    case network
    case battery
    case timeline

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cpu: return "CPU"
        case .gpu: return "GPU"
        case .memory: return "Memory"
        case .disk: return "Disk"
        case .network: return "Network"
        case .battery: return "Battery"
        case .timeline: return "Timeline"
        }
    }

    var menuBarLabel: String {
        switch self {
        case .cpu: return "CPU"
        case .gpu: return "GPU"
        case .memory: return "MEM"
        case .disk: return "DSK"
        case .network: return "NET"
        case .battery: return "BAT"
        case .timeline: return ""
        }
    }

    /// Added after 1.0: these stay out of the menu bar until asked for.
    var isShownByDefault: Bool {
        switch self {
        case .cpu, .gpu, .memory, .network: return true
        case .disk, .battery, .timeline: return false
        }
    }
}
