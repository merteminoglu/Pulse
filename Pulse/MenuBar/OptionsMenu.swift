import AppKit

/// Right-click menu on any Pulse item: show or hide each one, the update
/// interval, settings, quit.
@MainActor
final class OptionsMenu: NSObject {
    static let shared = OptionsMenu()

    /// Set by the app delegate once the status items exist.
    var items: [StatusItemController] = []
    var store: MetricsStore?
    var onVisibilityChange: (() -> Void)?

    func popUp(below view: NSView) {
        buildMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: view.bounds.height + 4), in: view)
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        menu.addItem(.sectionHeader(title: "Show in Menu Bar"))
        let visibleCount = items.filter(\.isVisible).count
        for controller in items {
            let entry = NSMenuItem(title: controller.metric.title,
                                   action: #selector(toggleVisibility(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = controller.metric.rawValue
            entry.state = controller.isVisible ? .on : .off
            // Keep at least one item, or there'd be no way back into Pulse.
            entry.isEnabled = !(controller.isVisible && visibleCount == 1)
            menu.addItem(entry)
        }

        let tip = NSMenuItem(title: "Hold ⌘ and drag an item to move it", action: nil, keyEquivalent: "")
        tip.isEnabled = false
        menu.addItem(tip)

        menu.addItem(.separator())

        if let store {
            let refresh = NSMenuItem(title: "Update Every", action: nil, keyEquivalent: "")
            let submenu = NSMenu()
            for seconds in MetricsStore.refreshChoices {
                let choice = NSMenuItem(title: seconds == 1 ? "1 second" : "\(seconds) seconds",
                                        action: #selector(setRefresh(_:)), keyEquivalent: "")
                choice.target = self
                choice.tag = seconds
                choice.state = store.refreshSeconds == seconds ? .on : .off
                submenu.addItem(choice)
            }
            refresh.submenu = submenu
            menu.addItem(refresh)
        }

        menu.addItem(.separator())

        let settings = NSMenuItem(title: "Settings…", action: #selector(openSettings(_:)), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)

        let quit = NSMenuItem(title: "Quit Pulse", action: #selector(quit(_:)), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        return menu
    }

    @objc
    private func toggleVisibility(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let controller = items.first(where: { $0.metric.rawValue == raw }) else { return }
        setVisible(!controller.isVisible, controller.metric)
    }

    var visibleMetrics: Set<Metric> { Set(items.filter(\.isVisible).map(\.metric)) }

    func setVisible(_ visible: Bool, _ metric: Metric) {
        guard let controller = items.first(where: { $0.metric == metric }), controller.isVisible != visible else { return }
        // Keep at least one item, or there'd be no way back into Pulse.
        if !visible, visibleMetrics.count == 1 { return }
        controller.isVisible = visible
        onVisibilityChange?()
    }

    @objc
    private func setRefresh(_ sender: NSMenuItem) {
        store?.setRefreshSeconds(sender.tag)
    }

    @objc
    private func openSettings(_ sender: NSMenuItem) {
        SettingsWindowController.shared.show()
    }

    @objc
    private func quit(_ sender: NSMenuItem) {
        NSApp.terminate(nil)
    }
}
