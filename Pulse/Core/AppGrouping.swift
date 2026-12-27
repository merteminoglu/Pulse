import Foundation

/// Which app a process belongs to, from its executable path alone.
enum AppGrouping {
    /// The bundle to file the process under, or nil for a plain executable.
    ///
    /// The outermost bundle wins, so a browser's helpers count towards the
    /// browser. Apps shipped inside another app's `Applications` folder (the
    /// ones in Xcode, for instance) are apps of their own.
    static func bundlePath(forExecutable path: String) -> String? {
        guard path.contains(".app/") else { return nil }
        let parts = path.split(separator: "/", omittingEmptySubsequences: true)
        var found: Int?
        for (i, part) in parts.enumerated().dropLast() where part.hasSuffix(".app") {
            if found == nil || (i > 0 && parts[i - 1] == "Applications") {
                found = i
            }
        }
        guard let found else { return nil }
        return "/" + parts[...found].joined(separator: "/")
    }

    static func displayName(forExecutable path: String) -> String {
        String(path.split(separator: "/").last ?? "")
    }
}
