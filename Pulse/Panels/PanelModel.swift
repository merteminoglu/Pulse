import Foundation
import Observation

/// What the open panel is looking at: the range, and a moment in the past
/// while the pointer is over a chart. Charts hold still while it is.
@MainActor
@Observable
final class PanelModel {
    let store: MetricsStore
    let prefs: Prefs

    /// Position on the chart, 0 (oldest) to 1 (now); nil means now.
    private(set) var cursor: Double?
    private(set) var isPinned = false
    var expandedLane: Metric?
    /// Fixed in tests, so pictures don't show a real one.
    @ObservationIgnored var uptime: () -> TimeInterval = { SystemInfo.uptimeSeconds }

    private struct Frozen {
        let history: MetricHistory
        let apps: AppHistory
        let end: TimeInterval
    }
    private var frozen: Frozen?

    init(store: MetricsStore) {
        self.store = store
        prefs = store.prefs
    }

    var range: HistoryRange {
        get { prefs.keepsHistory ? prefs.range : .minute }
        set {
            unpin()
            prefs.range = newValue
        }
    }

    var history: MetricHistory { frozen?.history ?? store.history }
    var appHistory: AppHistory { frozen?.apps ?? store.appHistory }
    var points: [Snapshot] { history.points(range) }

    var timeframe: Timeframe {
        Timeframe(range: range, end: frozen?.end ?? store.history.last?.time ?? 0, interval: store.refreshSeconds)
    }

    var cursorTime: TimeInterval? { cursor.map { timeframe.time($0) } }

    /// The reading at the cursor, or the latest one. Nil when there is no
    /// data for the moment pointed at.
    func shown(in points: [Snapshot]) -> Snapshot? {
        guard let cursorTime else { return points.last }
        return points.nearest(to: cursorTime, tolerance: timeframe.maxGap)
    }

    /// "24 s ago", or the time of day for the longer ranges.
    var cursorLabel: String? {
        guard let cursorTime else { return nil }
        if range == .minute { return Fmt.ago(timeframe.end - cursorTime) }
        return Fmt.clock(cursorTime)
    }

    func hover(at fraction: Double) {
        guard !isPinned else { return }
        move(to: fraction)
    }

    func hoverEnded() {
        if !isPinned { unpin() }
    }

    func togglePin(at fraction: Double) {
        if isPinned {
            unpin()
        } else {
            move(to: fraction)
            isPinned = true
        }
    }

    /// One reading earlier or later, for the arrow keys.
    func step(_ direction: Int) {
        let step = max(range.step, range == .minute ? Double(store.refreshSeconds) : 0) / range.span
        move(to: (cursor ?? 1) + Double(direction) * step)
        isPinned = true
    }

    func unpin() {
        cursor = nil
        isPinned = false
        frozen = nil
    }

    private func move(to fraction: Double) {
        if frozen == nil {
            frozen = Frozen(history: store.history, apps: store.appHistory, end: store.history.last?.time ?? 0)
        }
        cursor = min(1, max(0, fraction))
    }
}
