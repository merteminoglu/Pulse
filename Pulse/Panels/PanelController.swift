import AppKit
import SwiftUI

private final class FloatingPanelWindow: NSPanel {
    var onEscape: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape
            onEscape?()
        } else {
            super.keyDown(with: event)
        }
    }
}

@MainActor
final class PanelController: NSObject, NSWindowDelegate {
    private let store: MetricsStore
    private let model: PanelModel
    /// Left and right arrow: the neighbouring item's panel.
    var onStep: ((Int) -> Void)?
    private var panelWindow: FloatingPanelWindow?
    private var globalClickMonitor: Any?
    private var localKeyMonitor: Any?

    // Geometry of the open panel; its top edge stays pinned under the menu bar.
    private var panelTopY: CGFloat = 0
    private var panelX: CGFloat = 0
    private var panelWidth: CGFloat = Tokens.Panel.width
    private var panelMaxHeight: CGFloat = 0
    private var fitScheduled = false
    private var contentHeight: CGFloat = 0

    init(store: MetricsStore) {
        self.store = store
        model = PanelModel(store: store)
        super.init()
    }

    func toggle(_ metric: Metric, anchor: NSStatusBarButton) {
        if store.openPanel == metric {
            close()
        } else {
            show(metric, anchor: anchor)
        }
    }

    func close() {
        guard store.openPanel != nil else { return }
        store.openPanel = nil
        model.unpin()

        if let monitor = globalClickMonitor {
            NSEvent.removeMonitor(monitor)
            globalClickMonitor = nil
        }
        if let monitor = localKeyMonitor {
            NSEvent.removeMonitor(monitor)
            localKeyMonitor = nil
        }

        panelWindow?.orderOut(nil)
        releaseContentWhenIdle()
    }

    /// show() always builds a fresh hosting view, so drop the old one rather
    /// than keep its SwiftUI graph alive while nobody sees it. Not right away:
    /// close() can run inside the panel's own button action (footer Options
    /// menu → hide an item), and the view must outlive that call. Default
    /// mode only, so it waits until any menu tracking has ended.
    private func releaseContentWhenIdle() {
        RunLoop.main.perform(inModes: [.default]) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.store.openPanel == nil else { return }
                self.panelWindow?.contentView = nil
                AppIconCache.removeAll()
                self.store.identities.removeAll()
            }
        }
    }

    /// The moment the open panel is pinned to.
    var shownMoment: TimeInterval? { model.isPinned ? model.cursorTime : nil }

    /// Opens a panel under its item, or at the end of the menu bar when the
    /// item is hidden. With a time, looks back to that moment.
    func show(_ metric: Metric, anchor: NSStatusBarButton?, at time: TimeInterval? = nil) {
        let buttonWindow = anchor?.window
        guard let screen = buttonWindow?.screen ?? NSScreen.main ?? NSScreen.screens.first else { return }
        let wasOpen = (store.openPanel != nil)
        store.inspectedID = nil
        store.openPanel = metric
        model.unpin()
        if let time { model.lookBack(to: time) }

        let window = ensurePanelWindow()
        let maxHeight = max(240, screen.visibleFrame.height - 48)
        let hostingView = NSHostingView(rootView: PanelHostView(metric: metric, model: model, maxHeight: maxHeight) { [weak self] in
            self?.scheduleFit(height: $0)
        })
        hostingView.sizingOptions = [.intrinsicContentSize]

        let width = Tokens.Panel.width(for: metric)
        panelWidth = width
        let minX = screen.visibleFrame.minX + Tokens.Panel.screenInset
        let maxX = screen.visibleFrame.maxX - width - Tokens.Panel.screenInset
        let buttonFrame = buttonWindow?.frame ?? .zero
        // An item in the menu bar's overflow has no place on screen: stay
        // where the last panel was, or open at the end of the menu bar.
        let isInMenuBar = buttonWindow != nil && buttonFrame.maxY > screen.visibleFrame.maxY && buttonFrame.minY < screen.frame.maxY
            && buttonFrame.midX > screen.frame.minX && buttonFrame.midX < screen.frame.maxX
        if isInMenuBar {
            panelX = min(max(buttonFrame.minX, minX), maxX)
            panelTopY = buttonFrame.minY - Tokens.Panel.gapBelowMenuBar
        } else {
            panelX = wasOpen ? min(panelX, maxX) : maxX
            panelTopY = screen.visibleFrame.maxY - Tokens.Panel.gapBelowMenuBar
        }
        panelMaxHeight = maxHeight

        let targetFrame = frameFitting(hostingView)
        // From here on the content reports its height as it lays out. Leaving
        // this on would measure the whole panel a second time every tick.
        hostingView.sizingOptions = []
        window.contentView = hostingView

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !wasOpen {
            let startFrame = reduceMotion
                ? targetFrame
                : NSRect(
                    x: targetFrame.origin.x,
                    y: targetFrame.origin.y + Tokens.Panel.gapBelowMenuBar,
                    width: targetFrame.width,
                    height: targetFrame.height
                )
            window.setFrame(startFrame, display: true)
            window.alphaValue = 0
            window.makeKeyAndOrderFront(nil)

            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = Tokens.Motion.open
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                window.animator().alphaValue = 1
                if !reduceMotion {
                    window.animator().setFrame(targetFrame, display: true)
                }
            }
        } else {
            window.setFrame(targetFrame, display: true)
            window.alphaValue = 1
            window.makeKeyAndOrderFront(nil)
        }

        installMonitorsIfNeeded()
    }

    private func frameFitting(_ view: NSView) -> NSRect {
        frame(height: view.fittingSize.height)
    }

    private func frame(height: CGFloat) -> NSRect {
        let height = min(panelMaxHeight, max(1, height))
        return NSRect(x: panelX, y: panelTopY - height, width: panelWidth, height: height)
    }

    /// Coalesces size changes into one resize per runloop turn, outside the
    /// layout that reported them.
    private func scheduleFit(height: CGFloat) {
        contentHeight = height
        guard !fitScheduled else { return }
        fitScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.fitScheduled = false
            guard self.store.openPanel != nil, let window = self.panelWindow else { return }
            let target = self.frame(height: self.contentHeight)
            if abs(window.frame.height - target.height) > 0.5 {
                window.setFrame(target, display: true)
            }
        }
    }

    private func ensurePanelWindow() -> FloatingPanelWindow {
        if let existing = panelWindow {
            return existing
        }
        let panel = FloatingPanelWindow(
            contentRect: NSRect(x: 0, y: 0, width: Tokens.Panel.width, height: 360),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.delegate = self
        panel.onEscape = { [weak self] in
            self?.close()
        }
        panelWindow = panel
        return panel
    }

    private func installMonitorsIfNeeded() {
        if globalClickMonitor == nil {
            globalClickMonitor = NSEvent.addGlobalMonitorForEvents(
                matching: [.leftMouseDown, .rightMouseDown]
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.close()
                }
            }
        }

        if localKeyMonitor == nil {
            localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                let handled = MainActor.assumeIsolated { self?.handleKey(event) ?? false }
                return handled ? nil : event
            }
        }
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        // The settings window has its own use for these keys.
        guard event.window === panelWindow, store.openPanel != nil else { return false }
        switch event.keyCode {
        case 53:    // Escape backs out one step at a time
            if model.isPinned { model.unpin() }
            else if store.inspectedID != nil { store.inspectedID = nil }
            else { DispatchQueue.main.async { [weak self] in self?.close() } }
        case 123, 124:
            let direction = event.keyCode == 124 ? 1 : -1
            guard store.inspectedID == nil else { return false }
            if store.openPanel == .timeline { model.step(direction) } else { onStep?(direction) }
        default:
            return false
        }
        return true
    }

    func windowDidResignKey(_ notification: Notification) {
        close()
    }
}

private struct VisualEffectMaterialView: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .popover
        view.state = .active
        view.blendingMode = .behindWindow
        view.wantsLayer = true
        view.layer?.cornerRadius = Tokens.Panel.radius
        view.layer?.cornerCurve = .continuous
        view.layer?.masksToBounds = true
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = .popover
        nsView.state = .active
    }
}

private struct PanelHostView: View {
    let metric: Metric
    let model: PanelModel
    let maxHeight: CGFloat
    let onHeightChange: (CGFloat) -> Void
    @State private var needsScrolling = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Tokens.Panel.radius, style: .continuous)
        Group {
            if needsScrolling {
                ScrollView(.vertical, showsIndicators: false) { content }
            } else {
                content
            }
        }
        .frame(width: Tokens.Panel.width(for: metric))
        .frame(maxHeight: maxHeight, alignment: .top)
        .background(VisualEffectMaterialView())
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.5))
        .scaleEffect(appeared || reduceMotion ? 1.0 : Tokens.Motion.scale, anchor: .top)
        .onAppear {
            withAnimation(.easeOut(duration: Tokens.Motion.open)) { appeared = true }
        }
    }

    /// Natural height; scrolls only when the screen is too short for it.
    private var content: some View {
        PanelContent(metric: metric, model: model)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { height in
                needsScrolling = height > maxHeight
                onHeightChange(height)
            }
    }
}

/// A panel's content without its window, so it can also be rendered in tests.
struct PanelContent: View {
    let metric: Metric
    let model: PanelModel

    var body: some View {
        Group {
            if let id = model.store.inspectedID {
                AppInspector(model: model, id: id).id(id)
            } else {
                switch metric {
                case .cpu: CPUPanel(model: model)
                case .gpu: GPUPanel(model: model)
                case .memory: MemoryPanel(model: model)
                case .disk: DiskPanel(model: model)
                case .network: NetworkPanel(model: model)
                case .battery: BatteryPanel(model: model)
                case .timeline: TimelinePanel(model: model)
                }
            }
        }
        .font(.panelBody)
        .padding(Tokens.Panel.inset)
        .frame(width: Tokens.Panel.width(for: metric))
    }
}
