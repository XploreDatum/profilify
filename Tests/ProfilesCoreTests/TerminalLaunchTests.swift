import Foundation
import Testing
@testable import ProfilesCore

@Suite struct TerminalLaunchTests {
    let dir = URL(fileURLWithPath: "/Users/me/.config/work", isDirectory: true)

    @Test func zshCommandLineQuotesTheShellLine() {
        let line = TerminalCommand.zshCommandLine(name: "work", configDir: dir)
        #expect(line == #"/bin/zsh -c 'export ZDOTDIR='\''/Users/me/.config/work'\''; exec -a '\''zsh[work]'\'' /bin/zsh -i'"#)
    }

    @Test func terminalAppScriptExecsInsteadOfTypingTheName() {
        let script = TerminalCommand.terminalAppScript(name: "work", configDir: dir)
        #expect(script.hasPrefix("clear; exec /bin/zsh -c '"))
        #expect(script.contains("zsh[work]"))
    }

    @Test func zshArgumentsKeepTheTag() {
        let args = TerminalCommand.zshArguments(name: "my_profile-2", configDir: dir)
        #expect(args == ["/bin/zsh", "-c", "export ZDOTDIR='/Users/me/.config/work'; exec -a 'zsh[my_profile-2]' /bin/zsh -i"])
    }

    /// The single command line must survive a real shell round trip, including a home
    /// path with spaces and quotes, and start zsh under the zsh[name] tag.
    @Test func commandLineRoundTripsThroughShell() throws {
        let weird = URL(fileURLWithPath: "/Users/me/it's a \"dir\"/.config/work", isDirectory: true)
        let line = TerminalCommand.zshCommandLine(name: "work", configDir: weird)
        // Replace the final interactive zsh with a printer so the test can inspect argv.
        let probe = line.replacingOccurrences(of: "/bin/zsh -i", with: "/bin/zsh -c '\\''print -r -- $0 $ZDOTDIR'\\''")
        let result = ProcessRunner.run("/bin/zsh", ["-f", "-c", probe], timeout: 10)
        #expect(result?.status == 0)
        #expect(result?.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == "zsh[work] \(weird.path)")
    }

    @Test func yamlQuoteEscapes() {
        #expect(WarpLaunchConfig.yamlQuote(#"a "b" \c"#) == #""a \"b\" \\c""#)
        #expect(WarpLaunchConfig.yamlQuote("x\ny") == #""x\ny""#)
    }

    @Test func yamlHasExpectedShape() {
        let home = URL(fileURLWithPath: "/Users/me", isDirectory: true)
        let yaml = WarpLaunchConfig.yaml(name: "work", configDir: dir, home: home)
        #expect(yaml.contains("\n---\nname: \"profilify-work\"\nwindows:\n  - tabs:\n      - title: \"work\"\n"))
        #expect(yaml.contains("        layout:\n          cwd: \"/Users/me\"\n          commands:\n"))
        #expect(yaml.contains(#"            - exec: "export ZDOTDIR='/Users/me/.config/work'; exec -a 'zsh[work]' /bin/zsh -i""#))
    }

    @Test func launchURLEncodesPath() {
        let url = WarpLaunchConfig.launchURL(for: URL(fileURLWithPath: "/Users/a b/.warp/launch_configurations/profilify-work.yaml"))
        #expect(url?.absoluteString == "warp://launch/profilify-work.yaml")
    }

    @Test func writeRenameRemoveOnlyTouchOwnFiles() throws {
        let c = try TestHome.make("warp")
        let env = c.env()
        try c.write("user config\n", ".warp/launch_configurations/mine.yaml")
        let file = try WarpLaunchConfig.write(name: "work", configDir: env.configDir("work"), home: env.home)
        #expect(file.lastPathComponent == "profilify-work.yaml")
        #expect(try c.read(".warp/launch_configurations/profilify-work.yaml").contains("zsh[work]"))

        try WarpLaunchConfig.rename("work", to: "job", configDir: env.configDir("job"), env: env)
        #expect(!c.exists(".warp/launch_configurations/profilify-work.yaml"))
        #expect(try c.read(".warp/launch_configurations/profilify-job.yaml").contains("zsh[job]"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: c.trash.path).contains { $0.hasPrefix("profilify-work.yaml") })

        // Renaming a profile that never had a configuration creates nothing.
        try WarpLaunchConfig.rename("other", to: "other2", configDir: env.configDir("other2"), env: env)
        #expect(!c.exists(".warp/launch_configurations/profilify-other2.yaml"))

        try WarpLaunchConfig.remove("job", env: env)
        try WarpLaunchConfig.remove("never", env: env)
        #expect(!c.exists(".warp/launch_configurations/profilify-job.yaml"))
        #expect(try c.read(".warp/launch_configurations/mine.yaml") == "user config\n")
    }
}
