import Foundation

/// Command strings the terminal launchers use. The profile shell is always started as
/// the window's own process (`/bin/zsh -c '<shellLine>'`), never typed into the user's
/// normal shell, so the `zsh[name]` tag that running detection relies on is kept.
public enum TerminalCommand {
    /// `/bin/zsh -c 'export ZDOTDIR=…; exec -a '\''zsh[name]'\'' /bin/zsh -i'` as one command line,
    /// for terminals that take a single command string (Terminal.app, iTerm2).
    public static func zshCommandLine(name: String, configDir: URL) -> String {
        "/bin/zsh -c " + LaunchCommand.shellQuote(LaunchCommand.shellLine(name: name, configDir: configDir))
    }

    /// The same as an argv array, for terminals that take arguments (WezTerm).
    public static func zshArguments(name: String, configDir: URL) -> [String] {
        ["/bin/zsh", "-c", LaunchCommand.shellLine(name: name, configDir: configDir)]
    }

    /// What Terminal.app's `do script` runs. Terminal always starts the login shell first,
    /// so the line clears its prompt and `exec`s the profile shell in its place.
    public static func terminalAppScript(name: String, configDir: URL) -> String {
        "clear; exec " + zshCommandLine(name: name, configDir: configDir)
    }
}

/// Warp launch configurations (`~/.warp/launch_configurations/profilify-<name>.yaml`),
/// opened with `warp://launch/<path>`. Profilify only ever touches files it named
/// `profilify-*.yaml` in that folder.
public enum WarpLaunchConfig {
    public static let prefix = "profilify-"

    public static func directory(home: URL) -> URL {
        home.appendingPathComponent(".warp/launch_configurations", isDirectory: true)
    }

    public static func fileURL(name: String, home: URL) -> URL {
        directory(home: home).appendingPathComponent("\(prefix)\(name).yaml")
    }

    /// One window, one tab titled with the profile name, starting in the home folder.
    /// Warp runs the command in its session shell; the line ends in `exec`, so the
    /// session shell is replaced by the tagged profile shell (closing it closes the tab).
    public static func yaml(name: String, configDir: URL, home: URL) -> String {
        """
        # Written by Profilify.app; overwritten each time "\(name)" is opened in Warp.
        ---
        name: \(yamlQuote(prefix + name))
        windows:
          - tabs:
              - title: \(yamlQuote(name))
                layout:
                  cwd: \(yamlQuote(home.path))
                  commands:
                    - exec: \(yamlQuote(LaunchCommand.shellLine(name: name, configDir: configDir)))

        """
    }

    /// A YAML double-quoted scalar.
    public static func yamlQuote(_ s: String) -> String {
        var out = "\""
        for ch in s.unicodeScalars {
            switch ch {
            case "\\": out += "\\\\"
            case "\"": out += "\\\""
            case "\n": out += "\\n"
            case "\t": out += "\\t"
            default:
                if ch.value < 0x20 { out += String(format: "\\x%02X", ch.value) } else { out.unicodeScalars.append(ch) }
            }
        }
        return out + "\""
    }

    /// `warp://launch/<file name>`. Warp resolves the path against its own
    /// launch_configurations folder (an absolute path is rejected: its log says
    /// "couldn't find a matching file path"), so only the file name is used.
    public static func launchURL(for file: URL) -> URL? {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#")
        guard let name = file.lastPathComponent.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return URL(string: "warp://launch/" + name)
    }

    /// Writes (or overwrites) the profile's launch configuration and returns its URL.
    @discardableResult
    public static func write(name: String, configDir: URL, home: URL) throws -> URL {
        let dir = directory(home: home)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch {
            throw ProfilesError.fileOperation("Couldn't create \(dir.path): \(error.readable)")
        }
        let file = fileURL(name: name, home: home)
        try SafeFile.write(yaml(name: name, configDir: configDir, home: home), to: file)
        return file
    }

    /// After a profile rename: when the old profile had a configuration, the new name gets
    /// a fresh one and the old file goes to the Trash. Does nothing otherwise.
    public static func rename(_ old: String, to new: String, configDir newConfigDir: URL, env: ProfilesEnvironment) throws {
        let oldFile = fileURL(name: old, home: env.home)
        guard FileManager.default.fileExists(atPath: oldFile.path) else { return }
        try write(name: new, configDir: newConfigDir, home: env.home)
        try trash(oldFile, env: env)
    }

    /// After a profile delete: moves its configuration (if any) to the Trash.
    public static func remove(_ name: String, env: ProfilesEnvironment) throws {
        let file = fileURL(name: name, home: env.home)
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        try trash(file, env: env)
    }

    private static func trash(_ file: URL, env: ProfilesEnvironment) throws {
        do { _ = try env.trash(file) } catch {
            throw ProfilesError.fileOperation("Couldn't move \(file.path) to the Trash: \(error.readable)")
        }
    }
}
