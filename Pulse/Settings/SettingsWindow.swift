import AppKit
import SwiftUI

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    static let shared = SettingsWindowController()

    var store: MetricsStore?
    private var window: NSWindow?

    func show() {
        guard let store else { return }
        if window == nil {
            let hosting = NSHostingController(rootView: SettingsView(store: store, options: OptionsMenu.shared))
            let window = NSWindow(contentViewController: hosting)
            window.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
            window.title = "Pulse Settings"
            window.titlebarAppearsTransparent = true
            window.toolbarStyle = .unified
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 700, height: 470))
            window.center()
            window.delegate = self
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    /// Built again next time: no reason to keep a window few people open.
    func windowWillClose(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in
            self?.window?.contentViewController = nil
            self?.window = nil
        }
    }
}

struct SettingsView: View {
    enum Pane: String, CaseIterable, Identifiable {
        case general = "General", menuBar = "Menu Bar", alerts = "Alerts"

        var id: String { rawValue }
        var symbol: String {
            switch self {
            case .general: return "gearshape"
            case .menuBar: return "menubar.rectangle"
            case .alerts: return "bell"
            }
        }
    }

    let store: MetricsStore
    let options: OptionsMenu
    @State var pane = Pane.menuBar

    var body: some View {
        NavigationSplitView {
            List(Pane.allCases, selection: Binding(get: { pane }, set: { if let new = $0 { pane = new } })) { pane in
                Label(pane.rawValue, systemImage: pane.symbol).tag(pane)
            }
            .navigationSplitViewColumnWidth(190)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            Group {
                switch pane {
                case .general: GeneralPane(store: store, prefs: store.prefs)
                case .menuBar: MenuBarPane(store: store, prefs: store.prefs, options: options)
                case .alerts: AlertsPane(prefs: store.prefs)
                }
            }
            .formStyle(.grouped)
            .navigationTitle(pane.rawValue)
        }
        .frame(width: 700, height: 470)
    }
}

private struct GeneralPane: View {
    let store: MetricsStore
    @Bindable var prefs: Prefs
    @State private var opensAtLogin = LoginItem.isEnabled

    var body: some View {
        Form {
            Section {
                Toggle("Open at login", isOn: $opensAtLogin)
                    .onChange(of: opensAtLogin) { _, new in
                        guard new != LoginItem.isEnabled else { return }
                        LoginItem.set(new)
                        opensAtLogin = LoginItem.isEnabled
                    }
                Picker("Update every", selection: Binding(get: { store.refreshSeconds }, set: store.setRefreshSeconds)) {
                    ForEach(MetricsStore.refreshChoices, id: \.self) { Text($0 == 1 ? "1 second" : "\($0) seconds").tag($0) }
                }
            }
            Section {
                Picker("App CPU use", selection: $prefs.cpuPerCore) {
                    Text("Share of this Mac").tag(false)
                    Text("Like Activity Monitor").tag(true)
                }
            } footer: {
                Note("As a share of this Mac, the apps add up to the total. Activity Monitor counts each core as 100%, so one app can show \(SystemInfo.coreLayout.total * 100)%.")
            }
            Section {
                Toggle("Keep 24 hours of history", isOn: $prefs.keepsHistory)
                    .onChange(of: prefs.keepsHistory) { store.historyPreferenceDidChange() }
            } footer: {
                Note("History is kept in memory and is gone when you quit Pulse. Pulse never connects to the internet.")
            }
        }
        // It may have been changed, or allowed, in System Settings.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            opensAtLogin = LoginItem.isEnabled
        }
    }
}

private struct MenuBarPane: View {
    let store: MetricsStore
    let prefs: Prefs
    let options: OptionsMenu
    private var visible: Set<Metric> { store.visibleMetrics }

    private var metrics: [Metric] { options.items.map(\.metric) }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 16) {
                    ForEach(metrics.filter(visible.contains)) { metric in
                        Image(nsImage: StatusItemImage.make(StatusItemContent(metric: metric, store: store)))
                            .renderingMode(.template)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 40)
                .accessibilityHidden(true)
            }
            Section {
                ForEach(metrics) { metric in
                    HStack {
                        Toggle(isOn: Binding(get: { visible.contains(metric) }, set: { options.setVisible($0, metric) })) {
                            Text(metric.title)
                            if metric == .timeline { Text("Every metric on one time axis") }
                        }
                        .toggleStyle(.checkbox)
                        // Keep at least one item, or there'd be no way back into Pulse.
                        .disabled(visible == [metric])
                        Spacer()
                        if metric != .timeline {
                            Picker("\(metric.title) style", selection: Binding(get: { prefs.style(metric) }, set: { prefs.setStyle($0, for: metric) })) {
                                ForEach(MenuBarStyle.allCases) { Text($0.title).tag($0) }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .fixedSize()
                            .disabled(!visible.contains(metric))
                        }
                    }
                }
            } footer: {
                Note("Hold Command and drag an item in the menu bar to move it.")
            }
        }
    }
}

private struct AlertsPane: View {
    let prefs: Prefs
    @State private var isDenied = false

    var body: some View {
        Form {
            Section {
                ForEach(AlertRule.allCases) { rule in
                    Toggle(rule.title, isOn: Binding(get: { prefs.alerts.contains(rule) }, set: { set(rule, $0) }))
                }
            } footer: {
                Note("macOS asks for permission to show notifications when you turn on your first alert. Click an alert to see what caused it.")
            }
            if isDenied, !prefs.alerts.isEmpty {
                Section {
                    HStack {
                        Text("Notifications are turned off for Pulse")
                        Spacer()
                        Button("Open Notification Settings") { AlertNotifier.shared.openNotificationSettings() }
                    }
                }
            }
        }
        .task { isDenied = await AlertNotifier.shared.isDenied() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { isDenied = await AlertNotifier.shared.isDenied() }
        }
    }

    private func set(_ rule: AlertRule, _ on: Bool) {
        prefs.setAlert(rule, on: on)
        guard on else { return }
        Task { isDenied = !(await AlertNotifier.shared.requestPermission()) }
    }
}

private struct Note: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
