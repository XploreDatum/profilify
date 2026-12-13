import Foundation

/// Finds processes belonging to a profile. Two signals, either one counts:
/// 1. A profile shell runs as `zsh[<name>]` (argv[0] set by `exec -a` in the managed
///    function and in the app's launch command), visible in `ps` args.
/// 2. Programs started inside the profile carry `ZDOTDIR=<config dir>` in their
///    environment. `ps -E` shows that for the user's own non-system binaries
///    (claude, node…) but macOS hides it for Apple binaries such as /bin/zsh.
public enum RunningShells {
    public struct Target: Hashable, Sendable {
        public var name: String
        public var configDir: String
        public init(name: String, configDir: String) {
            self.name = name
            self.configDir = configDir
        }
    }

    /// Maps each profile name to the PIDs found for it.
    public static func parse(psOutput: String, targets: [Target]) -> [String: [Int32]] {
        var result: [String: [Int32]] = [:]
        for line in psOutput.split(separator: "\n") {
            let trimmed = line.drop { $0 == " " }
            guard let space = trimmed.firstIndex(of: " "), let pid = Int32(trimmed[..<space]) else { continue }
            let args = trimmed[space...].drop { $0 == " " }
            for target in targets {
                let tag = LaunchCommand.shellTag(target.name)
                let tagged = args.hasPrefix(tag) && (args.count == tag.count || args.dropFirst(tag.count).first == " ")
                if tagged || containsAssignment(args, "ZDOTDIR=" + target.configDir) {
                    result[target.name, default: []].append(pid)
                }
            }
        }
        return result
    }

    /// True when `token` appears as a whole word: preceded by a space (or the start)
    /// and followed by a space, a trailing slash or the end of the line.
    static func containsAssignment(_ text: Substring, _ token: String) -> Bool {
        var search = text.startIndex..<text.endIndex
        while let r = text.range(of: token, range: search) {
            let before = r.lowerBound == text.startIndex ? " " : text[text.index(before: r.lowerBound)]
            let after = r.upperBound == text.endIndex ? " " : text[r.upperBound]
            if before == " " && (after == " " || after == "/") { return true }
            search = r.upperBound..<text.endIndex
        }
        return false
    }

    public static func snapshot(_ targets: [Target]) throws -> [String: [Int32]] {
        guard let out = ProcessRunner.run("/bin/ps", ["-axww", "-E", "-o", "pid=,args="], timeout: 10),
              !out.timedOut, out.status == 0 else {
            throw ProfilesError.fileOperation("Couldn't list running processes with /bin/ps, so it's unknown whether a profile shell is open.")
        }
        let own = getpid()
        return parse(psOutput: out.stdout, targets: targets).mapValues { $0.filter { $0 != own } }
            .filter { !$0.value.isEmpty }
    }
}
