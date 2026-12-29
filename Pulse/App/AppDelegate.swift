import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var store: MetricsStore?
    private var panelController: PanelController?
    private var statusItems: [StatusItemController] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        installMainMenu()

        let metricsStore = MetricsStore()
        let panels = PanelController(store: metricsStore)
        self.store = metricsStore
        self.panelController = panels

        // NSStatusBar inserts items right-to-left, so they are created in
        // reverse. After the first launch macOS restores any ⌘-drag order.
        let options = OptionsMenu.shared
        for metric in Metric.allCases.reversed() where isAvailable(metric, metricsStore) {
            statusItems.append(StatusItemController(metric: metric, store: metricsStore, panels: panels, options: options))
        }
        // Menu lists them in reading order.
        options.items = statusItems.reversed()
        options.store = metricsStore
        options.onVisibilityChange = { [weak self, weak panels] in
            panels?.close()
            self?.updateVisibleMetrics()
        }

        // Never come up with everything hidden: there'd be no way to reach Pulse.
        if !statusItems.contains(where: \.isVisible) {
            statusItems.last?.isVisible = true
        }
        updateVisibleMetrics()
        metricsStore.onUpdate = { [weak self] in self?.statusItems.forEach { $0.update() } }
        metricsStore.prefs.onStyleChange = { [weak self] in self?.statusItems.forEach { $0.update() } }
        panels.onStep = { [weak self] in self?.stepPanel($0) }
        SettingsWindowController.shared.store = metricsStore
        metricsStore.onAlert = { AlertNotifier.shared.post($0, time: $1) }
        AlertNotifier.shared.start { [weak self] in self?.open($0) }

        metricsStore.start()
    }

    private func isAvailable(_ metric: Metric, _ store: MetricsStore) -> Bool {
        switch metric {
        case .gpu: return store.gpuAvailable
        case .battery: return store.batteryAvailable
        default: return true
        }
    }

    private func open(_ destination: AlertDestination) {
        guard let panelController else { return }
        switch destination {
        case .timeline(let time):
            panelController.show(.timeline, anchor: anchor(for: .timeline), at: time)
        case .disk:
            panelController.show(.disk, anchor: anchor(for: .disk))
        case .app(let id):
            panelController.show(.cpu, anchor: anchor(for: .cpu))
            store?.inspectedID = id
        }
    }

    /// The item itself, or any other in the menu bar while it is hidden.
    private func anchor(for metric: Metric) -> NSStatusBarButton? {
        let shown = statusItems.filter(\.isOnScreen)
        return (shown.first { $0.metric == metric } ?? shown.min { $0.position < $1.position })?.button
    }

    /// Opens the panel of the next item along the menu bar.
    private func stepPanel(_ direction: Int) {
        let shown = statusItems.filter(\.isVisible).sorted { $0.position < $1.position }
        guard shown.count > 1, let index = shown.firstIndex(where: { $0.metric == store?.openPanel }) else { return }
        shown[(index + direction + shown.count) % shown.count].togglePanel()
    }

    @objc private func openSettings() { SettingsWindowController.shared.show() }

    /// Never shown (Pulse has no menu bar of its own), but its key
    /// equivalents still work while a panel or the settings window is key.
    private func installMainMenu() {
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        appMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        appMenu.addItem(withTitle: "Quit Pulse", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let appItem = NSMenuItem()
        appItem.submenu = appMenu
        let mainMenu = NSMenu()
        mainMenu.addItem(appItem)
        NSApp.mainMenu = mainMenu
    }

    private func updateVisibleMetrics() {
        store?.setVisibleMetrics(Set(statusItems.filter(\.isVisible).map(\.metric)))
    }

    func applicationWillTerminate(_ notification: Notification) {
        // The items go with the process. Removing them here makes older
        // versions of macOS forget where the user dragged them.
        panelController?.close()
        store?.stop()
    }
}
