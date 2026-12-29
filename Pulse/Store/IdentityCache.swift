import Foundation
import Observation

/// Signatures of the apps on screen, read once per app off the main thread.
@MainActor
@Observable
final class IdentityCache {
    private struct Entry {
        let identity: CodeIdentity
        let pid: pid_t
        let read: ContinuousClock.Instant
    }

    private var known: [String: Entry] = [:]
    @ObservationIgnored private var pending: Set<String> = []

    subscript(appID: String) -> CodeIdentity? { known[appID]?.identity }

    func look(up appID: String, pid: pid_t) {
        guard pid != getpid(), isStale(appID, pid), pending.insert(appID).inserted else { return }
        Task.detached(priority: .utility) { [weak self] in
            let identity = CodeIdentity.read(pid: pid)
            await self?.store(Entry(identity: identity, pid: pid, read: .now), for: appID)
        }
    }

    /// What was launched since may not be what was there before, even at the
    /// same path. Once a minute, for tools that start over and over.
    private func isStale(_ appID: String, _ pid: pid_t) -> Bool {
        guard let entry = known[appID] else { return true }
        return entry.pid != pid && .now - entry.read > .seconds(60)
    }

    private func store(_ entry: Entry, for appID: String) {
        pending.remove(appID)
        if known.count >= 128 { known.removeAll() }
        known[appID] = entry
    }

    /// Apps get updated, so nothing is kept once the panel closes.
    func removeAll() {
        known.removeAll()
    }
}
