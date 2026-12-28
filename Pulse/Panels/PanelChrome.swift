import AppKit
import SwiftUI

/// Name, one fact about the hardware (or the moment pointed at), and range.
struct PanelHeader: View {
    let model: PanelModel
    let title: String
    let subtitle: String

    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.panelTitle)
            Text(model.cursorLabel ?? subtitle)
                .font(.panelNote)
                .monospacedDigit()
                .foregroundStyle(Palette.secondary)
                .lineLimit(1)
            Spacer(minLength: 4)
            RangePicker(model: model)
        }
        .frame(height: 21)
    }
}

/// Shown instead of a number for a moment without data.
struct NoReading: View {
    let isLive: Bool

    var body: some View {
        Text(isLive ? "Measuring" : "No data")
            .font(.system(size: 19, weight: .semibold))
            .foregroundStyle(Palette.secondary)
            .frame(height: 36)
    }
}

enum PanelLink {
    case activityMonitor, network, storage, battery

    var title: String {
        switch self {
        case .activityMonitor: return "Open Activity Monitor"
        case .network: return "Open Network Settings"
        case .storage: return "Open Storage Settings"
        case .battery: return "Open Battery Settings"
        }
    }

    func open() {
        let pane: String
        switch self {
        case .activityMonitor:
            let url = URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app")
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            return
        case .network: pane = "com.apple.Network-Settings.extension"
        case .storage: pane = "com.apple.settings.Storage"
        case .battery: pane = "com.apple.Battery-Settings.extension"
        }
        if let url = URL(string: "x-apple.systempreferences:\(pane)") { NSWorkspace.shared.open(url) }
    }
}

struct PanelFooter: View {
    let link: PanelLink

    var body: some View {
        HStack {
            PanelButton(title: link.title, action: link.open)
            Spacer()
            IconButton(symbol: "power", label: "Quit Pulse") { NSApp.terminate(nil) }
            IconButton(symbol: "gearshape", label: "Settings") { SettingsWindowController.shared.show() }
        }
        .padding(.horizontal, 4)
        .padding(.top, 6)
    }
}
