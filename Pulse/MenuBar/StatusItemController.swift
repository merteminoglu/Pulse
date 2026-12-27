import AppKit

/// One menu bar item per metric, so each can be ⌘-dragged among other apps'
/// items. The autosave name makes macOS remember position and visibility.
/// Left click toggles the metric's panel; right or control click opens Options.
///
/// The readout is drawn as a template image rather than a live view: that way
/// macOS tints it like every other item (dimmed on an inactive display,
/// inverted on light/dark menu bars, highlighted while its panel is open).
@MainActor
final class StatusItemController: NSObject {
    let metric: Metric
    private let store: MetricsStore
    private let panels: PanelController
    private let options: OptionsMenu
    private var statusItem: NSStatusItem?
    private var lastContent: StatusItemContent?
    private var returnObservers: [NSObjectProtocol] = []

    init(metric: Metric, store: MetricsStore, panels: PanelController, options: OptionsMenu) {
        self.metric = metric
        self.store = store
        self.panels = panels
        self.options = options
        super.init()

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = "Pulse.\(metric.rawValue)"
        // Items added after 1.0 wait to be asked for, once; macOS remembers
        // the choice from then on.
        let introduced = "introduced.\(metric.rawValue)"
        if !metric.isShownByDefault, !UserDefaults.standard.bool(forKey: introduced) {
            UserDefaults.standard.set(true, forKey: introduced)
            item.isVisible = false
        }
        self.statusItem = item

        if let button = item.button {
            button.target = self
            button.action = #selector(handleClick(_:))
            button.sendAction(on: [.leftMouseDown, .rightMouseUp])
            button.imagePosition = .imageOnly
            button.imageScaling = .scaleNone
            button.setAccessibilityLabel("Pulse \(metric.title)")
        }
        update()
    }

    var isVisible: Bool {
        get { statusItem?.isVisible ?? false }
        set {
            statusItem?.isVisible = newValue
            update()
        }
    }

    /// Shows the store's latest readings. Called for all items in one go after
    /// each tick, so they end up in one screen update.
    func update() {
        guard let item = statusItem, item.isVisible, let button = item.button else { return }
        let isOpen = store.openPanel == metric
        if button.isHighlighted != isOpen { button.highlight(isOpen) }

        // In the menu bar's overflow an item has no screen. Nobody can see it,
        // so it is only drawn again when it comes back.
        if let window = button.window, window.screen == nil, lastContent != nil {
            observeReturn(of: window)
            return
        }

        let content = StatusItemContent(metric: metric, store: store)
        guard content != lastContent else { return }
        lastContent = content
        let image = StatusItemImage.make(content)
        button.image = image
        // A new length relays out the whole menu bar; most ticks keep the width.
        let length = image.size.width + Tokens.MenuBar.itemPadX * 2
        if item.length != length { item.length = length }
    }

    /// The moment the item is back on a screen, not at the next tick.
    private func observeReturn(of window: NSWindow) {
        guard returnObservers.isEmpty else { return }
        for name in [NSWindow.didChangeScreenNotification, NSWindow.didMoveNotification] {
            returnObservers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.didMove() }
            })
        }
    }

    private func didMove() {
        guard statusItem?.button?.window?.screen != nil else { return }
        returnObservers.forEach(NotificationCenter.default.removeObserver)
        returnObservers = []
        update()
    }

    @objc
    private func handleClick(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let wantsMenu = event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true
        if wantsMenu {
            panels.close()
            options.popUp(below: sender)
        } else {
            togglePanel()
        }
        // The click itself toggles the button's highlight; restore ours.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.statusItem?.button?.highlight(self.store.openPanel == self.metric)
        }
    }

    func togglePanel() {
        guard let button = statusItem?.button else { return }
        panels.toggle(metric, anchor: button)
    }

    /// Where the item sits in the menu bar, for walking through them in order.
    var position: CGFloat { statusItem?.button?.window?.frame.minX ?? 0 }

    func remove() {
        returnObservers.forEach(NotificationCenter.default.removeObserver)
        returnObservers = []
        if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }
}
