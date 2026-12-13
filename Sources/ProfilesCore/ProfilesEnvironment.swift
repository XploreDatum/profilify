import Foundation

/// Everything the core touches outside its own memory. Tests inject a fake home,
/// a fake trash and a fake command lookup so they never touch the real home.
public struct ProfilesEnvironment: Sendable {
    /// The home directory all paths are derived from.
    public var home: URL
    /// Moves an item to the Trash and returns where it ended up.
    public var trash: @Sendable (URL) throws -> URL
    /// Returns true when `name` already resolves to a command, function, alias,
    /// builtin or reserved word in the user's shell.
    public var commandExists: @Sendable (String) -> Bool
    /// Maps profile names to PIDs of processes running in that profile.
    public var runningShells: @Sendable ([RunningShells.Target]) throws -> [String: [Int32]]
    public var now: @Sendable () -> Date

    public init(
        home: URL,
        trash: @escaping @Sendable (URL) throws -> URL,
        commandExists: @escaping @Sendable (String) -> Bool,
        runningShells: @escaping @Sendable ([RunningShells.Target]) throws -> [String: [Int32]] = { try RunningShells.snapshot($0) },
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.home = home.standardizedFileURL
        self.trash = trash
        self.commandExists = commandExists
        self.runningShells = runningShells
        self.now = now
    }

    /// The real environment used by the app.
    public static func live() -> ProfilesEnvironment {
        ProfilesEnvironment(
            home: FileManager.default.homeDirectoryForCurrentUser,
            trash: { url in
                var result: NSURL?
                try FileManager.default.trashItem(at: url, resultingItemURL: &result)
                return (result as URL?) ?? url
            },
            commandExists: { name in ShellCommandLookup.exists(name) }
        )
    }

    public var zshrc: URL { home.appendingPathComponent(".zshrc") }
    public var configRoot: URL { home.appendingPathComponent(".config", isDirectory: true) }
    public var dataRoot: URL { home.appendingPathComponent(".local/share", isDirectory: true) }
    public var backupsDir: URL { home.appendingPathComponent(".config/profilify/backups", isDirectory: true) }

    public func configDir(_ name: String) -> URL { configRoot.appendingPathComponent(name, isDirectory: true) }
    public func dataDir(_ name: String) -> URL { dataRoot.appendingPathComponent(name, isDirectory: true) }
}

/// Asks the user's interactive zsh whether a name is already taken.
public enum ShellCommandLookup {
    public static func exists(_ name: String) -> Bool {
        // `whence -w` exits 0 when the name is an alias, builtin, function, command
        // or reserved word. An interactive login shell sees the same names a
        // terminal would, including functions from ~/.zshrc.
        let result = ProcessRunner.run(
            "/bin/zsh", ["-lic", "whence -w -- \"$1\" >/dev/null 2>&1", "zsh", name],
            timeout: 10
        )
        if let result, !result.timedOut { return result.status == 0 }
        // The interactive shell hung or failed to start: fall back to a plain shell.
        let plain = ProcessRunner.run("/bin/zsh", ["-c", "whence -w -- \"$1\" >/dev/null 2>&1", "zsh", name], timeout: 5)
        return plain?.status == 0
    }
}
