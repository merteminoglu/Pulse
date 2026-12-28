import AppKit
import SwiftUI

enum Tokens {
    enum MenuBar {
        static let itemHeight: CGFloat = 22   // standard menu bar thickness
        static let itemPadX: CGFloat = 0   // macOS already spaces status items apart
        static let labelSize: CGFloat = 8
        static let valueSize: CGFloat = 12
        static let netSize: CGFloat = 9
        static let numberWeight: CGFloat = 480  // SF weight axis: between regular (400) and medium (510)
        static let statMinWidth: CGFloat = 27   // fits "88%" at valueSize; "100%" widens the item
        static let netWidth: CGFloat = 44       // rate column; fits "88.8 KB/s" at netSize
        static let chartHeight: CGFloat = 16
        static let graphBars = 12
    }

    enum Panel {
        static let width: CGFloat = 320
        static let timelineWidth: CGFloat = 500
        static let radius: CGFloat = 20
        static let inset: CGFloat = 8
        static let cardRadius: CGFloat = 12     // concentric with the panel: radius - inset
        static let cardPadX: CGFloat = 12
        static let cardPadY: CGFloat = 11
        static let cardGap: CGFloat = 6
        static let gapBelowMenuBar: CGFloat = 6
        static let screenInset: CGFloat = 8
        static let chartHeight: CGFloat = 92
        static let rowHeight: CGFloat = 27
        static let icon: CGFloat = 18
        static let topN: Int = 5

        static func width(for metric: Metric) -> CGFloat {
            metric == .timeline ? timelineWidth : width
        }
    }

    enum Motion {
        static let open: Double = 0.16
        static let slide: CGFloat = 6
        static let scale: CGFloat = 0.985
    }
}

/// One hue per metric, checked for contrast and colour-blind separation on
/// both the light and the dark panel. Second and third steps are the same hue.
enum Palette {
    /// The same colours for Core Graphics. They resolve against the view's
    /// appearance at the moment of drawing.
    enum Drawn {
        static let cpu = dynamic(0x257DE0, 0x338CED)
        static let cpuSystem = dynamic(0x0F4A96, 0x9DC8F7)
        static let gpu = dynamic(0xF47230, 0xE76624)
        static let memory = dynamic(0x00A383, 0x00A888)
        static let memoryWired = dynamic(0x00614F, 0x7FDCC8)
        static let memoryCompressed = dynamic(0x6FD0BB, 0x0B6B59)
        static let disk = dynamic(0xD98F00, 0xD28E05)
        static let network = dynamic(0xDD5F95, 0xE24D8B)
        static let battery = dynamic(0x008A17, 0x0AAC23)
        /// The second direction of a two-way chart, and what isn't an app's.
        static let neutral = ink(0.38)
        static let grid = ink(0.085)
        static let track = ink(0.115)
        static let tertiary = ink(0.52)

        static func color(for metric: Metric) -> NSColor {
            switch metric {
            case .cpu, .timeline: return cpu
            case .gpu: return gpu
            case .memory: return memory
            case .disk: return disk
            case .network: return network
            case .battery: return battery
            }
        }

        fileprivate static func ink(_ alpha: CGFloat) -> NSColor {
            dynamic(0x000000, 0xFFFFFF, lightAlpha: alpha, darkAlpha: alpha)
        }

        fileprivate static func dynamic(_ light: UInt32, _ dark: UInt32, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) -> NSColor {
            func color(_ hex: UInt32, _ alpha: CGFloat) -> NSColor {
                NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                        blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
            }
            let lightColor = color(light, lightAlpha), darkColor = color(dark, darkAlpha)
            return NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? darkColor : lightColor }
        }
    }

    static let cpu = Color(nsColor: Drawn.cpu)
    static let cpuSystem = Color(nsColor: Drawn.cpuSystem)
    static let gpu = Color(nsColor: Drawn.gpu)
    static let memory = Color(nsColor: Drawn.memory)
    static let memoryWired = Color(nsColor: Drawn.memoryWired)
    static let memoryCompressed = Color(nsColor: Drawn.memoryCompressed)
    static let disk = Color(nsColor: Drawn.disk)
    static let network = Color(nsColor: Drawn.network)
    static let battery = Color(nsColor: Drawn.battery)
    static let neutral = Color(nsColor: Drawn.neutral)
    static let grid = Color(nsColor: Drawn.grid)
    static let track = Color(nsColor: Drawn.track)
    static let good = Color(nsColor: Drawn.dynamic(0x008A17, 0x38C14C))
    static let warning = Color(nsColor: Drawn.dynamic(0xA86500, 0xFBB315))
    static let critical = Color(nsColor: Drawn.dynamic(0xC92F30, 0xF0605F))
    static let card = Color(nsColor: Drawn.dynamic(0xFFFFFF, 0xFFFFFF, lightAlpha: 0.62, darkAlpha: 0.07))
    static let cardEdge = Color.primary.opacity(0.05)
    static let hover = Color.primary.opacity(0.08)
    static let button = Color.primary.opacity(0.09)
    static let secondary = Color.primary.opacity(0.68)
    static let tertiary = Color.primary.opacity(0.57)
}

extension Font {
    static let panelTitle = Font.system(size: 13, weight: .semibold)
    static let panelBody = Font.system(size: 13)
    static let panelNote = Font.system(size: 11)
    static let panelAxis = Font.system(size: 10)
}
