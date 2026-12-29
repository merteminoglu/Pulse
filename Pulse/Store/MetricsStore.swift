import AppKit
import Foundation
import Observation

/// One row in a panel's app list.
struct AppRow: Identifiable, Equatable {
    let id: String
    let name: String
    let bundlePath: String?
    let pid: pid_t?
    let value: Double
}

@MainActor
@Observable
final class MetricsStore {
    private(set) var cpu: CPUSample?
    private(set) var gpu: GPUSample?
    private(set) var memory: MemorySample?
    private(set) var disk: DiskSample?
    private(set) var network: NetworkSample?
    private(set) var battery: BatterySample?
    private(set) var volume: VolumeInfo?

    private(set) var history = MetricHistory()
    private(set) var appHistory = AppHistory()

    /// The open panel's app list, largest first, and what is left of the
    /// total for processes that belong to macOS or other users.
    private(set) var rows: [AppRow] = []
    private(set) var remainder: Double?
    /// The app shown in the detail view, refreshed while it is open.
    private(set) var inspected: AppUsage?
    private(set) var inspectedProcesses: [ProcessUsage] = []
    /// False until a reading had the chance to find the app: before that,
    /// not having one doesn't mean it quit.
    private(set) var inspectedWasRead = false

    var openPanel: Metric? {
        didSet {
            guard openPanel != oldValue else { return }
            panelDidChange()
            onUpdate?()
        }
    }
    /// Called after each tick, for the menu bar items.
    @ObservationIgnored var onUpdate: (() -> Void)?
    var inspectedID: String? {
        didSet {
            guard inspectedID != oldValue else { return }
            processSampler.detailAppID = inspectedID
            inspected = lastApps.first { $0.id == inspectedID }
            inspectedProcesses = []
            inspectedWasRead = false
            // Back in the GPU panel, its own list needs a new starting point.
            if inspectedID != nil || openPanel == .gpu { refreshApps() }
        }
    }

    let gpuAvailable: Bool
    let batteryAvailable: Bool
    let prefs: Prefs

    @ObservationIgnored private let cpuSampler = CPUSampler(layout: SystemInfo.coreLayout)
    @ObservationIgnored private let gpuSampler: GPUSampler?
    @ObservationIgnored private let gpuClientSampler = GPUClientSampler()
    @ObservationIgnored private let memorySampler = MemorySampler()
    @ObservationIgnored private let diskSampler = DiskSampler()
    @ObservationIgnored private let networkSampler = NetworkSampler()
    @ObservationIgnored private let batterySampler: BatterySampler?
    @ObservationIgnored private let processSampler = ProcessSampler()

    @ObservationIgnored private var scheduler: SampleScheduler?
    @ObservationIgnored private var pauseObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var pauseState = PauseState()
    @ObservationIgnored private var lastApps: [AppUsage] = []
    @ObservationIgnored private var lastProcessSample: ContinuousClock.Instant?
    @ObservationIgnored private var lastVolumeRead: ContinuousClock.Instant?
    /// Metrics whose menu bar item is shown; hidden ones are not sampled.
    private(set) var visibleMetrics: Set<Metric> = []
    @ObservationIgnored private var lastSampledMetrics: Set<Metric> = []
    /// Apps are recorded until then, because an alert may be about to fire.
    @ObservationIgnored private var troubleEnds: ContinuousClock.Instant?
    @ObservationIgnored private var alertEngine = AlertEngine()
    @ObservationIgnored let identities = IdentityCache()
    @ObservationIgnored var onAlert: ((AlertMessage, TimeInterval) -> Void)?

    init(prefs: Prefs? = nil) {
        let prefs = prefs ?? .shared
        self.prefs = prefs
        let gpu = GPUSampler()
        gpuSampler = gpu
        gpuAvailable = gpu != nil
        let battery = BatterySampler()
        batterySampler = battery
        batteryAvailable = battery != nil
        networkSampler.includesInterfaceDetails = false
        history.keepsLongRanges = prefs.keepsHistory
        appHistory.keepsLongRanges = prefs.keepsHistory
        applySampleGap()
        setupPauseNotifications()
        prefs.onAlertsChange = { [weak self] in self?.alertsDidChange() }
    }

    // MARK: - Interval

    /// Seconds between samples. The delta samplers' sleep/wake threshold
    /// scales with the interval (`SampleGap`), so long intervals keep their
    /// readings; idle cost falls in proportion.
    static let refreshChoices = [1, 2, 3, 5, 10]
    private static let refreshKey = "refreshIntervalSeconds"

    private(set) var refreshSeconds: Int = {
        let saved = UserDefaults.standard.integer(forKey: refreshKey)
        return refreshChoices.contains(saved) ? saved : 1
    }()

    func setRefreshSeconds(_ seconds: Int) {
        guard Self.refreshChoices.contains(seconds), seconds != refreshSeconds else { return }
        refreshSeconds = seconds
        UserDefaults.standard.set(seconds, forKey: Self.refreshKey)
        applySampleGap()
        let wasRunning = scheduler != nil
        scheduler?.stop()
        scheduler = nil
        if wasRunning { start() }
    }

    private func applySampleGap() {
        let gap = SampleGap.maxGap(forInterval: refreshSeconds)
        cpuSampler.maxGap = gap
        diskSampler.maxGap = gap
        networkSampler.maxGap = gap
        // Read every 10 s in the background whatever the interval is.
        processSampler.maxGap = max(gap, SampleGap.maxGap(forInterval: Self.backgroundAppInterval))
    }

    func start() {
        // Resuming calls start() again; a refresh change while paused waits for it.
        guard !pauseState.isPaused else { return }
        if scheduler == nil {
            // Fires on the main queue: the samplers run there anyway, so a
            // background timer only added a thread wake and a Task per tick.
            scheduler = SampleScheduler(
                interval: .seconds(refreshSeconds),
                tolerance: SampleGap.leeway(forInterval: refreshSeconds),
                queue: .main
            ) { [weak self] in
                MainActor.assumeIsolated { self?.tick() }
            }
        }
        // Prime initial baseline so the next tick has a delta
        tick()
        scheduler?.start()
    }

    func stop() {
        scheduler?.stop()
    }

    func handleWake() {
        cpuSampler.reset()
        gpuSampler?.reset()
        gpuClientSampler.reset()
        memorySampler.reset()
        diskSampler.reset()
        networkSampler.reset()
        batterySampler?.reset()
        processSampler.reset()
        lastProcessSample = nil
    }

    // MARK: - What to sample

    /// Stops sampling metrics whose item is hidden. A metric shown again
    /// reads as the placeholder until its first fresh sample, never a rate
    /// computed across the time it was hidden.
    func setVisibleMetrics(_ metrics: Set<Metric>) {
        visibleMetrics = metrics
        sampledMetricsDidChange()
        onUpdate?()
        dropAppHistoryIfUnused()
    }

    private func sampledMetricsDidChange() {
        let wanted = sampledMetrics
        for metric in lastSampledMetrics.subtracting(wanted) { clear(metric) }
        lastSampledMetrics = wanted
    }

    private func alertsDidChange() {
        alertEngine.reset(except: prefs.alerts)
        if !AlertEngine.isBuilding(alertReadings(), enabled: prefs.alerts) { endTrouble() }
        sampledMetricsDidChange()
        dropAppHistoryIfUnused()
    }

    private func dropAppHistoryIfUnused() {
        if !visibleMetrics.contains(.timeline), prefs.alerts.isEmpty, openPanel != .timeline { appHistory.removeAll() }
    }

    private func clear(_ metric: Metric) {
        switch metric {
        case .cpu: cpuSampler.reset(); cpu = nil
        case .gpu: gpuSampler?.reset(); gpu = nil
        case .memory: memorySampler.reset(); memory = nil
        case .disk: diskSampler.reset(); disk = nil
        case .network: networkSampler.reset(); network = nil
        case .battery: batterySampler?.reset(); battery = nil
        case .timeline: break
        }
    }

    private static let timelineMetrics: Set<Metric> = [.cpu, .gpu, .memory, .disk, .network]

    private var sampledMetrics: Set<Metric> {
        var result = visibleMetrics
        // An alert can open the panel of an item that is hidden.
        if let openPanel { result.insert(openPanel) }
        if result.contains(.timeline) { result.formUnion(Self.timelineMetrics) }
        if !prefs.alerts.isDisjoint(with: [.cpu, .busyApp, .unidentifiedApp]) { result.insert(.cpu) }
        if prefs.alerts.contains(.memory) { result.insert(.memory) }
        return result
    }

    /// Timeline can say what was running earlier, so it needs a reading now
    /// and then while its panel is closed.
    private var recordsApps: Bool {
        visibleMetrics.contains(.timeline) && prefs.keepsHistory
    }

    private static let backgroundAppInterval = 10

    /// Walking every process costs more than all the other samplers
    /// combined: every tick only while a list is on screen.
    private var showsApps: Bool {
        switch openPanel {
        case .cpu, .memory, .disk, .battery, .timeline: return true
        case .gpu: return inspectedID != nil
        case .network, nil: return false
        }
    }

    var watchesApps: Bool {
        recordsApps || prefs.alerts.contains(where: \.needsApps) || troubleEnds != nil
    }

    func historyPreferenceDidChange() {
        history.keepsLongRanges = prefs.keepsHistory
        appHistory.keepsLongRanges = prefs.keepsHistory
        if !prefs.keepsHistory { prefs.range = .minute }
    }

    /// Reads apps in the background only while an alert is building up, so it
    /// can name who is behind it and Timeline can show them.
    func noteTrouble(_ readings: AlertReadings, now: ContinuousClock.Instant) {
        if AlertEngine.isBuilding(readings, enabled: prefs.alerts) {
            // Outlasts a dip of a few seconds, which would cost the baseline.
            troubleEnds = now + .seconds(30)
        } else if let troubleEnds, now >= troubleEnds {
            endTrouble()
        }
    }

    private func endTrouble() {
        guard troubleEnds != nil else { return }
        troubleEnds = nil
        forgetAppsIfUnused()
    }

    private func forgetAppsIfUnused() {
        guard openPanel == nil, !watchesApps else { return }
        processSampler.reset()
        lastProcessSample = nil
        lastApps = []
    }

    // MARK: - Tick

    private func tick() {
        let now = ContinuousClock.now
        let wanted = sampledMetrics
        var snapshot = Snapshot(time: Date().timeIntervalSinceReferenceDate)

        if wanted.contains(.cpu), let s = cpuSampler.sample(now: now) {
            cpu = s
            snapshot.cpu = CPUPoint(user: s.user, system: s.system, cores: s.perCore.map(Float.init))
        }
        if wanted.contains(.gpu), let s = gpuSampler?.sample(now: now) {
            gpu = s
            snapshot.gpu = s.utilization
        }
        if wanted.contains(.memory), let s = memorySampler.sample(now: now) {
            memory = s
            snapshot.memory = MemoryPoint(app: Double(s.app), wired: Double(s.wired), compressed: Double(s.compressed),
                                          swap: Double(s.swapUsed), pressure: s.pressurePercent)
        }
        if wanted.contains(.disk), let s = diskSampler.sample(now: now) {
            disk = s
            snapshot.disk = RatePoint(inbound: s.readPerSec, outbound: s.writePerSec)
        }
        if wanted.contains(.network), let s = networkSampler.sample(now: now) {
            network = s
            snapshot.network = RatePoint(inbound: s.rxPerSec, outbound: s.txPerSec)
        }
        if wanted.contains(.battery), let s = batterySampler?.sample(now: now) {
            if s != battery { battery = s }
            snapshot.battery = BatteryPoint(level: s.level, watts: s.systemWatts)
        }
        history.append(snapshot)
        onUpdate?()

        if !prefs.alerts.isEmpty { noteTrouble(alertReadings(), now: now) }
        if openPanel != nil || watchesApps { sampleApps(now: now) }
        if !prefs.alerts.isEmpty { checkAlerts(now: now, time: snapshot.time) }
    }

    // MARK: - Apps

    private func panelDidChange() {
        sampledMetricsDidChange()
        networkSampler.includesInterfaceDetails = (openPanel == .network)
        if openPanel == .network, let current = network {
            network = current.replacingPrimary(networkSampler.currentInterface())
        }
        rows = []
        remainder = nil
        if openPanel == nil {
            inspectedID = nil
            gpuClientSampler.reset()
            forgetAppsIfUnused()
            dropAppHistoryIfUnused()
            return
        }
        if openPanel == .disk || openPanel == .timeline { readVolumeIfNeeded(now: .now) }
        // Coming from another panel the last reading is seconds old: show it
        // while the next one is taken.
        if showsApps, !lastApps.isEmpty { updateRows(lastApps) }
        refreshApps()
    }

    /// Reads right away, then once more after a short window so the list
    /// fills in as the panel opens instead of a full interval later.
    private func refreshApps() {
        let hadBaseline = lastProcessSample != nil && openPanel != .gpu
        sampleApps(now: .now)
        guard !hadBaseline || rows.isEmpty else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            MainActor.assumeIsolated { self?.sampleApps(now: .now) }
        }
    }

    private func sampleApps(now: ContinuousClock.Instant) {
        if openPanel == .gpu, inspectedID == nil {
            sampleGPUApps(now: now)
            return
        }
        guard showsApps || watchesApps else { return }
        if let last = lastProcessSample {
            // A tick right after the quick first reading would measure over
            // a sliver of time; and nobody is looking when it's closed.
            let minimum: Duration = showsApps ? .milliseconds(300) : .milliseconds(Self.backgroundAppInterval * 1_000 - 500)
            if now - last < minimum { return }
        }
        lastProcessSample = now
        guard let apps = processSampler.sample(now: now) else { return }
        lastApps = apps
        if watchesApps || openPanel == .timeline {
            appHistory.append(time: Date().timeIntervalSinceReferenceDate, apps: apps.compactMap(slice))
        }
        if openPanel == .timeline {
            for app in appHistory.records(.minute).last?.apps ?? [] {
                if let pid = apps.first(where: { $0.id == app.id })?.mainPID { identities.look(up: app.id, pid: pid) }
            }
        } else if showsApps {
            updateRows(apps)
        }
        if let inspectedID {
            inspected = apps.first { $0.id == inspectedID }
            inspectedProcesses = processSampler.detail
            inspectedWasRead = true
        }
    }

    private func slice(_ app: AppUsage) -> AppSlice? {
        let share = share(app.cpuPercent)
        // Most apps idle most of the time; don't sort hundreds of them.
        guard share > 0.05 || app.memoryBytes > 150_000_000 || app.diskPerSec > 100_000 else { return nil }
        return AppSlice(id: app.id, name: app.name, bundlePath: app.bundlePath,
                        cpu: share, memory: app.memoryBytes, disk: app.diskPerSec)
    }

    /// Per-core percent to share of the whole Mac.
    func share(_ cpuPercent: Double) -> Double {
        cpuPercent / Double(max(1, SystemInfo.coreLayout.total))
    }

    private func updateRows(_ apps: [AppUsage]) {
        let value: (AppUsage) -> Double
        let total: Double?
        let minimum: Double
        switch openPanel {
        case .cpu:
            value = { [cores = Double(max(1, SystemInfo.coreLayout.total))] in $0.cpuPercent / cores }
            total = cpu?.total
            minimum = 0.05
        case .memory:
            value = { Double($0.memoryBytes) }
            total = nil
            minimum = 1
        case .disk:
            value = \.diskPerSec
            total = disk.map { $0.readPerSec + $0.writePerSec }
            minimum = 1_000
        case .battery:
            value = \.watts
            total = nil
            minimum = 0.01
        case .gpu:      // its list comes from the graphics driver
            return
        default:
            rows = []
            remainder = nil
            return
        }
        rows = ProcessSampler.top(apps, limit: Tokens.Panel.topN, by: value)
            .filter { value($0) >= minimum }
            .map { AppRow(id: $0.id, name: $0.name, bundlePath: $0.bundlePath, pid: $0.mainPID, value: value($0)) }
        remainder = total.map { max(0, $0 - apps.reduce(0) { $0 + value($1) }) }
        for row in rows { if let pid = row.pid { identities.look(up: row.id, pid: pid) } }
    }

    private func sampleGPUApps(now: ContinuousClock.Instant) {
        guard let apps = gpuClientSampler.sample(now: now, maxGap: SampleGap.maxGap(forInterval: refreshSeconds)) else { return }
        rows = apps.prefix(Tokens.Panel.topN).filter { $0.percent >= 0.05 }
            .map {
                // Signal 0 only asks whether we could: other users' processes can't be inspected.
                AppRow(id: $0.id, name: $0.name, bundlePath: $0.bundlePath,
                       pid: kill($0.pid, 0) == 0 ? $0.pid : nil, value: $0.percent)
            }
    }

    private func readVolumeIfNeeded(now: ContinuousClock.Instant) {
        if let lastVolumeRead, now - lastVolumeRead < .seconds(60) { return }
        lastVolumeRead = now
        Task { [weak self] in
            let info = await Task.detached(priority: .userInitiated) { DiskSampler.startupVolume() }.value
            self?.volume = info
        }
    }

    // MARK: - Alerts

    private func alertReadings() -> AlertReadings {
        AlertReadings(cpu: cpu?.total, pressure: memory?.pressure, diskAvailable: volume?.available)
    }

    private func checkAlerts(now: ContinuousClock.Instant, time: TimeInterval) {
        if prefs.alerts.contains(.diskSpace) { readVolumeIfNeeded(now: now) }
        var readings = alertReadings()
        if watchesApps {
            if let top = lastApps.max(by: { $0.cpuPercent < $1.cpuPercent }) {
                readings.busiestApp = (top.id, top.name, share(top.cpuPercent))
            }
            if prefs.alerts.contains(.unidentifiedApp) {
                for app in lastApps where share(app.cpuPercent) > 1 && app.mainPID != getpid() {
                    identities.look(up: app.id, pid: app.mainPID)
                    if identities[app.id]?.isUnidentified == true {
                        readings.unidentifiedApps.append((app.id, app.name, app.id))
                    }
                }
            }
        }
        for message in alertEngine.evaluate(readings, enabled: prefs.alerts, now: time) { onAlert?(message, time) }
    }

    // MARK: - Pausing

    /// Nobody can see the readouts while the system or display sleeps or
    /// another user's session is in front, so stop sampling and redrawing.
    private func setupPauseNotifications() {
        let center = NSWorkspace.shared.notificationCenter
        let pairs: [(pause: Notification.Name, resume: Notification.Name, reason: PauseReason)] = [
            (NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification, .systemSleep),
            (NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification, .displaySleep),
            (NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification, .sessionInactive),
        ]
        for pair in pairs {
            let reason = pair.reason
            pauseObservers.append(center.addObserver(forName: pair.pause, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.pause(reason) }
            })
            pauseObservers.append(center.addObserver(forName: pair.resume, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.resume(reason) }
            })
        }
    }

    private func pause(_ reason: PauseReason) {
        if pauseState.pause(reason) { stop() }
    }

    private func resume(_ reason: PauseReason) {
        if pauseState.resume(reason) {
            handleWake()
            start()
        }
    }
}

#if DEBUG
extension MetricsStore {
    func setHistory(_ history: MetricHistory) { self.history = history }

    func setRows(_ rows: [AppRow], remainder: Double?) {
        self.rows = rows
        self.remainder = remainder
    }

    /// Fixed data, for rendering panels in tests.
    func fill(cpu: CPUSample, gpu: GPUSample, memory: MemorySample, disk: DiskSample, network: NetworkSample,
              battery: BatterySample, volume: VolumeInfo, history: MetricHistory, appHistory: AppHistory,
              rows: [AppRow], remainder: Double?, inspected: AppUsage? = nil, processes: [ProcessUsage] = []) {
        self.cpu = cpu
        self.gpu = gpu
        self.memory = memory
        self.disk = disk
        self.network = network
        self.battery = battery
        self.volume = volume
        self.history = history
        self.appHistory = appHistory
        self.rows = rows
        self.remainder = remainder
        self.inspected = inspected
        inspectedProcesses = processes
    }
}
#endif
