import Darwin
import Foundation
import Security

/// Who signed a running process, read from the kernel's view of its code and
/// the signature on disk. Never goes online.
struct CodeIdentity: Equatable, Sendable {
    enum Origin: Equatable, Sendable {
        case apple, appStore, developerID, otherCertificate, adHoc, unsigned, unknown
        /// The file is no longer the one that is running: an update, or
        /// someone covering their tracks. Its signature says nothing.
        case replaced
    }

    let origin: Origin
    let signer: String
    let teamID: String?
    let identifier: String?
    /// The kernel still considers the running code intact.
    let isValid: Bool

    /// Nobody vouches for this code.
    var isUnidentified: Bool { origin == .adHoc || origin == .unsigned }

    /// Takes up to 100 ms for a large app that hasn't been read before.
    static func read(pid: pid_t) -> CodeIdentity {
        var code: SecCode?
        guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid: pid] as CFDictionary, [], &code) == errSecSuccess,
              let code else {
            return CodeIdentity(origin: .unknown, signer: "Can't be read", teamID: nil, identifier: nil, isValid: false)
        }
        let validity = SecCodeCheckValidity(code, .noNetworkAccess, nil)
        if validity == errSecCSStaticCodeChanged {
            return CodeIdentity(origin: .replaced, signer: "Unknown, file was replaced", teamID: nil, identifier: nil, isValid: false)
        }
        let isValid = validity == errSecSuccess

        var onDisk: SecStaticCode?
        var info: CFDictionary?
        guard SecCodeCopyStaticCode(code, [], &onDisk) == errSecSuccess, let onDisk,
              SecCodeCopySigningInformation(onDisk, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let details = info as? [String: Any] else {
            return CodeIdentity(origin: .unknown, signer: "Can't be read", teamID: nil, identifier: nil, isValid: false)
        }
        guard let identifier = details[kSecCodeInfoIdentifier as String] as? String else {
            return CodeIdentity(origin: .unsigned, signer: "Not signed", teamID: nil, identifier: nil, isValid: isValid)
        }

        let flags = (details[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value ?? 0
        let leaf = (details[kSecCodeInfoCertificates as String] as? [SecCertificate])?.first
            .flatMap { SecCertificateCopySubjectSummary($0) as String? }
        let (origin, signer) = classify(
            isPlatform: details[kSecCodeInfoPlatformIdentifier as String] != nil,
            isAdHoc: flags & SecCodeSignatureFlags.adhoc.rawValue != 0,
            leaf: leaf)
        return CodeIdentity(origin: origin, signer: signer,
                            teamID: details[kSecCodeInfoTeamIdentifier as String] as? String,
                            identifier: identifier, isValid: isValid)
    }

    static func classify(isPlatform: Bool, isAdHoc: Bool, leaf: String?) -> (Origin, String) {
        if isPlatform { return (.apple, "Apple, part of macOS") }
        guard let leaf else {
            return isAdHoc ? (.adHoc, "No developer identity") : (.unsigned, "Not signed")
        }
        if leaf == "Apple Mac OS Application Signing" { return (.appStore, "Mac App Store") }
        if leaf == "Software Signing" || leaf == "macOS Software Signing" { return (.apple, "Apple") }
        let prefix = "Developer ID Application: "
        if leaf.hasPrefix(prefix) {
            var name = String(leaf.dropFirst(prefix.count))
            if name.hasSuffix(")"), let open = name.range(of: " (", options: .backwards) {
                name = String(name[..<open.lowerBound])
            }
            return (.developerID, "\(name) (Developer ID)")
        }
        return (.otherCertificate, leaf)
    }
}

/// The facts about a process that don't change while it runs.
struct ProcessFacts: Equatable, Sendable {
    let pid: pid_t
    let path: String
    let parent: String?
    let started: Date?

    /// The parent may have changed: orphans are handed to launchd.
    func isSameProcess(as other: ProcessFacts) -> Bool {
        pid == other.pid && path == other.path && started == other.started
    }

    static func read(pid: pid_t) -> ProcessFacts? {
        guard let path = ProcessSampler.executablePath(pid) else { return nil }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else {
            return ProcessFacts(pid: pid, path: path, parent: nil, started: nil)
        }
        let parentPID = pid_t(info.pbi_ppid)
        let parentName = ProcessSampler.executablePath(parentPID).map(AppGrouping.displayName)
        return ProcessFacts(
            pid: pid, path: path,
            parent: parentName.map { "\($0) (\(parentPID))" } ?? "PID \(parentPID)",
            started: Date(timeIntervalSince1970: TimeInterval(info.pbi_start_tvsec)))
    }
}
