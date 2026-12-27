import Foundation
import Observation

/// Signatures of the apps on screen, read once per app off the main thread.
@MainActor
@Observable
final class IdentityCache {
    private var known: [String: CodeIdentity] = [:]
    @ObservationIgnored private var pending: Set<String> = []

    subscript(appID: String) -> CodeIdentity? { known[appID] }

    func look(up appID: String, pid: pid_t) {
        guard pid != getpid(), known[appID] == nil, pending.insert(appID).inserted else { return }
        Task.detached(priority: .utility) { [weak self] in
            let identity = CodeIdentity.read(pid: pid)
            await self?.store(identity, for: appID)
        }
    }

    private func store(_ identity: CodeIdentity, for appID: String) {
        pending.remove(appID)
        if known.count >= 128 { known.removeAll() }
        known[appID] = identity
    }

    /// Apps get updated, so nothing is kept once the panel closes.
    func removeAll() {
        known.removeAll()
    }
}
