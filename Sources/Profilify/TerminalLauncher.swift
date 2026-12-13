import AppKit
import ProfilesCore

enum TerminalApp: String, CaseIterable, Identifiable {
    case warp, iterm, wezterm, terminal

    var id: String { rawValue }

    var title: String {
        switch self {
        case .warp: return "Warp"
        case .terminal: return "Terminal"
        case .iterm: return "iTerm2"
        case .wezterm: return "WezTerm"
        }
    }

    private var bundleID: String {
        switch self {
        case .warp: return "dev.warp.Warp-Stable"
        case .terminal: return "com.apple.Terminal"
        case .iterm: return "com.googlecode.iterm2"
        case .wezterm: return "com.github.wez.wezterm"
        }
    }

    private var fallbackPath: String {
        switch self {
        case .warp: return "/Applications/Warp.app"
        case .terminal: return "/System/Applications/Utilities/Terminal.app"
        case .iterm: return "/Applications/iTerm.app"
        case .wezterm: return "/Applications/WezTerm.app"
        }
    }

    var appURL: URL? {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) { return url }
        return FileManager.default.fileExists(atPath: fallbackPath) ? URL(fileURLWithPath: fallbackPath) : nil
    }

    static var installed: [TerminalApp] { allCases.filter { $0.appURL != nil } }

    /// The stored choice if it is still installed; otherwise (never chosen, or since
    /// uninstalled) the first installed of Warp, iTerm2, WezTerm, Terminal.
    static func resolved(_ raw: String?) -> TerminalApp {
        if let raw, let app = TerminalApp(rawValue: raw), app.appURL != nil { return app }
        return allCases.first { $0.appURL != nil } ?? .terminal
    }
}

struct LaunchError: LocalizedError {
    var errorDescription: String?
}

@MainActor
enum TerminalLauncher {
    /// `home` is the home the app manages (the tab's starting folder).
    static func open(_ profile: Profile, in app: TerminalApp, home: URL) throws {
        // The profile shell is the window's own process (never typed into the user's normal
        // shell) and runs under `exec -a zsh[name]`, so running detection still sees it.
        // Closing the profile shell closes the tab.
        let name = profile.name, dir = profile.configDir
        switch app {
        case .warp:
            let file: URL
            do { file = try WarpLaunchConfig.write(name: name, configDir: dir, home: home) } catch {
                throw LaunchError(errorDescription: "Couldn't write the Warp launch configuration: \(error.localizedDescription)")
            }
            guard let url = WarpLaunchConfig.launchURL(for: file) else {
                throw LaunchError(errorDescription: "Couldn't build a Warp link for \(file.path).")
            }
            guard NSWorkspace.shared.open(url) else {
                throw LaunchError(errorDescription: "Warp didn't accept \(url.absoluteString). Is Warp installed and up to date?")
            }
        case .terminal:
            // Terminal always starts the login shell first; the script clears it and execs
            // the profile shell in its place.
            try runAppleScript("""
            tell application "Terminal"
              activate
              do script "\(appleScriptEscape(TerminalCommand.terminalAppScript(name: name, configDir: dir)))"
            end tell
            """, appName: "Terminal")
        case .iterm:
            try runAppleScript("""
            tell application "iTerm"
              activate
              create window with default profile command "\(appleScriptEscape(TerminalCommand.zshCommandLine(name: name, configDir: dir)))"
            end tell
            """, appName: "iTerm")
        case .wezterm:
            guard let bundle = app.appURL else { throw LaunchError(errorDescription: "WezTerm isn't installed.") }
            let cli = bundle.appendingPathComponent("Contents/MacOS/wezterm")
            let process = Process()
            process.executableURL = cli
            process.arguments = ["start", "--cwd", home.path, "--"] + TerminalCommand.zshArguments(name: name, configDir: dir)
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            do { try process.run() } catch {
                throw LaunchError(errorDescription: "Couldn't start \(cli.path): \(error.localizedDescription)")
            }
        }
    }

    private static func runAppleScript(_ source: String, appName: String) throws {
        guard let script = NSAppleScript(source: source) else {
            throw LaunchError(errorDescription: "Couldn't prepare the AppleScript for \(appName).")
        }
        var errorInfo: NSDictionary?
        script.executeAndReturnError(&errorInfo)
        guard let errorInfo else { return }
        let code = errorInfo[NSAppleScript.errorNumber] as? Int ?? 0
        let message = errorInfo[NSAppleScript.errorMessage] as? String ?? "Unknown AppleScript error."
        if code == -1743 {
            throw LaunchError(errorDescription: """
            Profilify isn't allowed to control \(appName). Turn on \(appName) under Profilify in \
            System Settings › Privacy & Security › Automation, then try again.
            """)
        }
        throw LaunchError(errorDescription: "\(appName) reported an error (\(code)): \(message)")
    }

    static func appleScriptEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }

    static func edit(_ file: URL) async throws {
        guard FileManager.default.fileExists(atPath: file.path) else {
            throw LaunchError(errorDescription: "\(file.path) doesn't exist.")
        }
        let workspace = NSWorkspace.shared
        guard let editor = workspace.urlForApplication(toOpen: file) ?? workspace.urlForApplication(toOpen: .plainText) else {
            throw LaunchError(errorDescription: "No app is set to open plain-text files.")
        }
        _ = try await workspace.open([file], withApplicationAt: editor, configuration: NSWorkspace.OpenConfiguration())
    }
}
