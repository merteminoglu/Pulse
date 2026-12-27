import AppKit
import XCTest
@testable import Pulse

/// Opens real panels over live data, the way a click would.
@MainActor
final class PanelLifecycleTests: XCTestCase {
    private func wait(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    private func wait(upTo seconds: TimeInterval, for condition: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while !condition(), Date() < end { wait(0.05) }
    }

    func testOpenSwitchInspectAndClose() throws {
        let defaults = UserDefaults(suiteName: "PulseLifecycleTests")!
        defer { defaults.removePersistentDomain(forName: "PulseLifecycleTests") }
        let store = MetricsStore(prefs: Prefs(defaults: defaults))
        store.setVisibleMetrics(Set(Metric.allCases))
        let panels = PanelController(store: store)
        let item = NSStatusBar.system.statusItem(withLength: 20)
        defer { NSStatusBar.system.removeStatusItem(item) }
        let anchor = try XCTUnwrap(item.button)
        store.start()
        defer { store.stop() }

        // The window it opens, among those of the test host.
        func panel() -> NSWindow? { NSApp.windows.last { $0 is NSPanel && $0.isVisible && $0.level == .statusBar } }

        for metric in Metric.allCases where metric != .battery || store.batteryAvailable {
            panels.toggle(metric, anchor: anchor)
            wait(0.15)
            let window = try XCTUnwrap(panel(), "\(metric) did not open")
            XCTAssertEqual(store.openPanel, metric)
            XCTAssertEqual(window.frame.width, Tokens.Panel.width(for: metric), "\(metric)")
            let screen = try XCTUnwrap(NSScreen.main)
            XCTAssertTrue(screen.frame.contains(window.frame), "\(metric) opened at \(window.frame), outside \(screen.frame)")
        }

        panels.toggle(.memory, anchor: anchor)
        wait(upTo: 3) { !store.rows.isEmpty }
        XCTAssertFalse(store.rows.isEmpty, "the app list should fill in soon after opening")
        XCTAssertEqual(store.rows.map(\.value), store.rows.map(\.value).sorted(by: >))

        panels.toggle(.cpu, anchor: anchor)
        XCTAssertFalse(store.rows.isEmpty, "switching panels should not blank the list")
        panels.toggle(.memory, anchor: anchor)

        let height = try XCTUnwrap(panel()).frame.height
        store.inspectedID = store.rows.first?.id
        wait(upTo: 3) { store.inspected != nil && !store.inspectedProcesses.isEmpty }
        XCTAssertEqual(store.inspected?.id, store.rows.first?.id)
        XCTAssertFalse(store.inspectedProcesses.isEmpty)
        wait(0.2)
        XCTAssertNotEqual(try XCTUnwrap(panel()).frame.height, height, "the panel should resize to the details")
        store.inspectedID = nil
        wait(0.2)

        panels.toggle(.memory, anchor: anchor)
        wait(0.1)
        XCTAssertNil(store.openPanel)
        XCTAssertNil(panel())
        XCTAssertNil(store.inspectedID)
    }
}
