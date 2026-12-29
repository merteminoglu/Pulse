import AppKit
import SwiftUI

/// Everything Pulse can say about one app without extra permissions: what it
/// uses, who signed it, where it runs from and what started it.
struct AppInspector: View {
    let model: PanelModel
    let id: String
    @State private var facts: ProcessFacts?
    @State private var identity: CodeIdentity?
    @State private var trail: [(cpu: Double, memory: Double)] = []

    var body: some View {
        let store = model.store
        let app = store.inspected
        let perCore = model.prefs.cpuPerCore ? 1 : 1 / Double(max(1, SystemInfo.coreLayout.total))

        VStack(spacing: Tokens.Panel.cardGap) {
            header(app)
            if let app {
                HStack(spacing: Tokens.Panel.cardGap) {
                    usage("CPU", Fmt.share(app.cpuPercent * perCore), trail.map(\.cpu), Palette.Drawn.cpu)
                    usage("Memory", Fmt.bytes(app.memoryBytes), trail.map(\.memory), Palette.Drawn.memory)
                }
                identityCard
                if store.inspectedProcesses.count > 1 { processes(store.inspectedProcesses, perCore) }
                AppActions(app: app, facts: facts) { store.inspectedID = nil }
            } else {
                Card {
                    Text(store.inspectedWasRead ? "This app is no longer running." : "Measuring")
                        .foregroundStyle(Palette.secondary)
                }
            }
        }
        .font(.panelBody)
        .onChange(of: app, initial: true) { _, app in
            guard let app else { return }
            trail.append((app.cpuPercent, Double(app.memoryBytes)))
            if trail.count > 60 { trail.removeFirst() }
        }
        .task(id: app?.mainPID) {
            guard let pid = app?.mainPID else { return }
            // Up to 100 ms for a large app, so not on the main thread.
            let result = await Task.detached(priority: .userInitiated) {
                (ProcessFacts.read(pid: pid), CodeIdentity.read(pid: pid))
            }.value
            facts = result.0
            identity = result.1
        }
    }

    private func header(_ app: AppUsage?) -> some View {
        HStack(spacing: 10) {
            IconButton(symbol: "chevron.left", label: "Back") { model.store.inspectedID = nil }
            AppIcon(bundlePath: app?.bundlePath ?? (id.hasSuffix(".app") ? id : nil), size: 36)
            VStack(alignment: .leading, spacing: 1) {
                Text(app?.name ?? AppGrouping.displayName(forExecutable: id))
                    .font(.system(size: 15, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                if let app {
                    Text(subtitle(app)).font(.panelNote).monospacedDigit().foregroundStyle(Palette.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
    }

    private func subtitle(_ app: AppUsage) -> String {
        guard let started = facts?.started else { return "PID \(app.mainPID)" }
        return "PID \(app.mainPID), running \(Fmt.minutes(max(0, Int(Date().timeIntervalSince(started) / 60))))"
    }

    private func usage(_ label: String, _ value: String, _ values: [Double], _ color: NSColor) -> some View {
        Card {
            Text(label).font(.panelNote).foregroundStyle(Palette.secondary)
            Figure(value, size: .medium)
            Sparkline(values: values, color: color).frame(height: 34).padding(.top, 7)
        }
    }

    private var identityCard: some View {
        Card {
            HStack {
                Text("Identity").font(.panelTitle)
                Spacer()
                if let identity { status(identity) }
            }
            .padding(.bottom, 4)
            detail("Signed by", identity?.signer)
            detail("Team ID", identity.map { $0.teamID ?? missing($0) })
            detail("Identifier", identity.map { $0.identifier ?? missing($0) })
            detail("Parent", facts?.parent)
            detail("Path", facts?.path, wraps: true)
        }
    }

    private func missing(_ identity: CodeIdentity) -> String {
        identity.origin == .replaced || identity.origin == .unknown ? "Unknown" : "None"
    }

    @ViewBuilder
    private func status(_ identity: CodeIdentity) -> some View {
        if identity.origin == .unknown {
            StatusLabel(text: "Unknown", symbol: "questionmark.circle.fill", color: Palette.secondary)
        } else if identity.origin == .replaced {
            StatusLabel(text: "File replaced", symbol: "exclamationmark.triangle.fill", color: Palette.warning)
        } else if identity.origin == .unsigned {
            StatusLabel(text: "Unsigned", symbol: "exclamationmark.triangle.fill", color: Palette.warning)
        } else if !identity.isValid {
            StatusLabel(text: "Invalid signature", symbol: "xmark.octagon.fill", color: Palette.critical)
        } else if identity.origin == .adHoc {
            StatusLabel(text: "Ad hoc signed", symbol: "exclamationmark.triangle.fill", color: Palette.warning)
        } else {
            StatusLabel(text: "Valid signature", symbol: "checkmark.circle.fill", color: Palette.good)
        }
    }

    private func detail(_ label: String, _ value: String?, wraps: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label).font(.panelNote).foregroundStyle(Palette.secondary).fixedSize()
            Spacer(minLength: 0)
            Text(value ?? " ")
                .font(.system(size: 12))
                .lineLimit(wraps ? 4 : 1)
                .truncationMode(.middle)
                .fixedSize(horizontal: false, vertical: wraps)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
        .frame(minHeight: 21)
        .padding(.top, wraps ? 3 : 0)
    }

    private func processes(_ list: [ProcessUsage], _ perCore: Double) -> some View {
        Card {
            CardTitle(title: "Processes", note: "\(list.count)").padding(.bottom, 4)
            ForEach(list.prefix(6)) { process in
                HStack(spacing: 7) {
                    Text(process.name).lineLimit(1).truncationMode(.middle)
                    Text(String(process.id)).font(.panelNote).foregroundStyle(Palette.secondary).fixedSize()
                    Spacer(minLength: 4)
                    Text(Fmt.share(process.cpuPercent * perCore)).fixedSize()
                    Text(Fmt.bytes(process.memoryBytes)).foregroundStyle(Palette.secondary)
                        .frame(width: 66, alignment: .trailing)
                }
                .monospacedDigit()
                .frame(height: 22)
            }
            if list.count > 6 {
                Text("and \(list.count - 6) more").font(.panelNote).foregroundStyle(Palette.secondary).frame(height: 20)
            }
        }
    }
}

private struct Sparkline: View {
    let values: [Double]
    let color: NSColor

    var body: some View {
        Drawing { context, size in
            guard values.count > 1, let peak = values.max(), peak > 0 else { return }
            let step = size.width / 59
            let start = size.width - CGFloat(values.count - 1) * step
            let line = values.enumerated().map { i, v in
                CGPoint(x: start + CGFloat(i) * step, y: size.height - 1 - (size.height - 4) * v / (peak * 1.1))
            }
            context.addLines(between: line + [CGPoint(x: size.width, y: size.height), CGPoint(x: start, y: size.height)])
            context.setFillColor(color.cgColor.copy(alpha: 0.2) ?? color.cgColor)
            context.fillPath()
            context.addLines(between: line)
            context.setStrokeColor(color.cgColor)
            context.setLineWidth(1.75)
            context.setLineJoin(.round)
            context.strokePath()
        }
        .accessibilityHidden(true)
    }
}

private struct AppActions: View {
    let app: AppUsage
    let facts: ProcessFacts?
    let onQuit: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            // Several copies of a command line tool have no single one to quit.
            if app.mainPID != getpid(), app.bundlePath != nil || app.processCount == 1 {
                PanelButton(title: "Quit") { quit(force: false) }
                PanelButton(title: "Force Quit…", action: confirmForceQuit)
            }
            Spacer()
            PanelButton(title: "Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: app.bundlePath ?? facts?.path ?? app.id)])
            }
        }
        .padding(.horizontal, 4)
    }

    private func confirmForceQuit() {
        let alert = NSAlert()
        alert.messageText = "Force \(app.name) to quit?"
        alert.informativeText = "You will lose any unsaved changes."
        alert.addButton(withTitle: "Force Quit").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn { quit(force: true) }
    }

    private func quit(force: Bool) {
        // The pid may have been reused since it was read.
        guard let facts, facts.pid == app.mainPID, ProcessFacts.read(pid: app.mainPID)?.isSameProcess(as: facts) == true else {
            NSSound.beep()
            return
        }
        if let running = NSRunningApplication(processIdentifier: app.mainPID) {
            _ = force ? running.forceTerminate() : running.terminate()
        } else {
            kill(app.mainPID, force ? SIGKILL : SIGTERM)
        }
        onQuit()
    }
}
