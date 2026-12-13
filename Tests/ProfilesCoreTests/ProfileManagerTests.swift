import Foundation
import Testing
@testable import ProfilesCore

@Suite struct ProfileManagerTests {
    // MARK: Validation

    @Test(arguments: ["", "Work", "1work", "-x", "wo rk", "work.x", "a" + String(repeating: "b", count: 31), "if", "export"])
    func rejectsBadNames(name: String) {
        #expect(NameValidator.syntaxProblem(name) != nil)
    }

    @Test(arguments: ["w", "work", "work-2", "my_profile", "a" + String(repeating: "b", count: 30)])
    func acceptsGoodNames(name: String) {
        #expect(NameValidator.syntaxProblem(name) == nil)
    }

    @Test func rejectsCollisions() throws {
        let c = try TestHome.make("validate")
        let env = c.env(commands: ["git"])
        try FileManager.default.createDirectory(at: env.configDir("taken"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: env.dataDir("data"), withIntermediateDirectories: true)
        #expect(throws: ProfilesError.self) { try NameValidator.validate("taken", existing: [], env: env) }
        #expect(throws: ProfilesError.self) { try NameValidator.validate("data", existing: [], env: env) }
        #expect(throws: ProfilesError.self) { try NameValidator.validate("git", existing: [], env: env) }
        #expect(throws: ProfilesError.self) { try NameValidator.validate("work", existing: ["work"], env: env) }
        try NameValidator.validate("fresh", existing: ["work"], env: env)
    }

    @Test func realShellLookupFindsBuiltinsAndCommands() {
        #expect(ShellCommandLookup.exists("ls"))
        #expect(ShellCommandLookup.exists("cd"))
        #expect(!ShellCommandLookup.exists("zz-profilify-unused-name"))
    }

    // MARK: Create

    @Test func createsInheritProfile() throws {
        let c = try TestHome.make("create-inherit")
        try c.write("export A=1\n", ".zshrc")
        let manager = ProfileManager(env: c.env())
        let profile = try manager.create(name: "work", template: .inherit)
        #expect(profile.template == .template(.inherit))
        for dir in [".config/work/claude", ".config/work/codex", ".config/work/xdg", ".local/share/work/bin", ".local/share/work/npm"] {
            #expect(c.exists(dir), "\(dir) missing")
        }
        let zshenv = try c.read(".config/work/.zshenv")
        let zshrc = try c.read(".config/work/.zshrc")
        #expect(zshenv.hasPrefix("# Profile: work (template: inherit) — managed by Profilify.app\n"))
        #expect(zshenv.contains(#"export CLAUDE_CONFIG_DIR="$HOME/.config/work/claude""#))
        #expect(zshrc.contains(#"source "$HOME/.zshrc""#))
        #expect(zshrc.range(of: #"source "$HOME/.zshrc""#)!.lowerBound < zshrc.range(of: "export CODEX_HOME")!.lowerBound)
        #expect(try c.read(".zshrc").contains(ZshrcDocument.functionLine("work")))
        #expect(try manager.load().profiles.map(\.name) == ["work"])
    }

    @Test func createsCleanProfileThatIsolatesInRealZsh() throws {
        let c = try TestHome.make("create-clean")
        let manager = ProfileManager(env: c.env())
        try manager.create(name: "clean1", template: .clean)
        let zshrc = try c.read(".config/clean1/.zshrc")
        #expect(zshrc.contains("PROMPT='[clean1] %~ %# '"))
        #expect(!zshrc.contains("oh-my-zsh"))
        #expect(!c.exists(".config/clean1/oh-my-zsh"))
        #expect(try manager.load().profiles.first?.template == .template(.clean))

        let out = try zsh(home: c.home, zdotdir: c.home.appendingPathComponent(".config/clean1"),
                          #"echo "$CLAUDE_CONFIG_DIR $CODEX_HOME $NPM_CONFIG_PREFIX""#)
        let h = c.home.path
        #expect(out == "\(h)/.config/clean1/claude \(h)/.config/clean1/codex \(h)/.local/share/clean1/npm")
    }

    @Test func inheritProfileWinsOverMainZshrc() throws {
        let c = try TestHome.make("inherit-zsh")
        try c.write("""
        export CLAUDE_CONFIG_DIR=/wrong
        export PATH="/main/bin:$PATH"
        export MAIN_LOADED=yes

        """, ".zshrc")
        try c.write("export FROM_ZSHENV=yes\n", ".zshenv")
        try ProfileManager(env: c.env()).create(name: "inh", template: .inherit)
        let out = try zsh(home: c.home, zdotdir: c.home.appendingPathComponent(".config/inh"),
                          #"echo "$MAIN_LOADED $FROM_ZSHENV $CLAUDE_CONFIG_DIR ${PATH%%:*}""#)
        #expect(out == "yes yes \(c.home.path)/.config/inh/claude \(c.home.path)/.local/share/inh/npm/bin")
    }

    @Test func createRollsBackWhenZshrcCannotBeWritten() throws {
        let c = try TestHome.make("create-rollback")
        try c.write("export A=1\n", ".zshrc")
        try c.write("not a folder", ".config/profilify") // backups folder can't be created
        let manager = ProfileManager(env: c.env())
        #expect(throws: ProfilesError.self) { try manager.create(name: "work", template: .clean) }
        #expect(!c.exists(".config/work"))
        #expect(!c.exists(".local/share/work"))
        #expect(try c.read(".zshrc") == "export A=1\n")
    }

    // MARK: Adopt, backups, symlinks

    @Test func adoptBacksUpPreservesPermissionsAndWritesThroughSymlink() throws {
        let c = try TestHome.make("adopt")
        try c.write(duplicatedMantleZshrc, "dotfiles/zshrc")
        let real = c.home.appendingPathComponent("dotfiles/zshrc")
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: real.path)
        try FileManager.default.createSymbolicLink(atPath: c.home.appendingPathComponent(".zshrc").path, withDestinationPath: "dotfiles/zshrc")
        try c.makeMantle()

        let manager = ProfileManager(env: c.env())
        let before = try manager.load()
        #expect(before.profiles.isEmpty && before.adoptable == ["mantle"] && !before.hasBlock)
        try manager.adoptUnmanaged()

        let after = try manager.load()
        #expect(after.profiles.map(\.name) == ["mantle"])
        #expect(after.profiles[0].template == .custom)
        #expect(after.adoptable.isEmpty)
        let link = try FileManager.default.destinationOfSymbolicLink(atPath: c.home.appendingPathComponent(".zshrc").path)
        #expect(link == "dotfiles/zshrc")
        let perms = try FileManager.default.attributesOfItem(atPath: real.path)[.posixPermissions] as? Int
        #expect(perms == 0o600)
        let backups = try FileManager.default.contentsOfDirectory(atPath: c.home.appendingPathComponent(".config/profilify/backups").path)
        #expect(backups.count == 1)
        #expect(backups[0].hasPrefix("zshrc-") && backups[0].hasSuffix(".bak"))
        #expect(try c.read(".config/profilify/backups/\(backups[0])") == duplicatedMantleZshrc)

        // A second write in the same second gets its own backup.
        try manager.create(name: "second", template: .clean)
        #expect(try FileManager.default.contentsOfDirectory(atPath: c.home.appendingPathComponent(".config/profilify/backups").path).count == 2)
    }

    @Test func refusesToOverwriteExternalEdits() throws {
        let c = try TestHome.make("external-edit")
        try c.write("export A=1\n", ".zshrc")
        let manager = ProfileManager(env: c.env())
        let (doc, original) = try manager.readDocument()
        try c.write("export A=2\n", ".zshrc")
        var edited = doc
        try edited.addProfile("work")
        #expect(throws: ProfilesError.self) { try manager.writeDocument(edited, original: original) }
        #expect(try c.read(".zshrc") == "export A=2\n")
    }

    // MARK: Rename

    @Test func renameMovesFoldersAndRewritesKnownFilesOnly() throws {
        let c = try TestHome.make("rename")
        try c.makeMantle()
        try c.write(duplicatedMantleZshrc, ".zshrc")
        let manager = ProfileManager(env: c.env())
        try manager.adoptUnmanaged()
        try manager.rename("mantle", to: "forge")

        let h = c.home.path
        #expect(!c.exists(".config/mantle") && !c.exists(".local/share/mantle"))
        #expect(c.exists(".config/forge/claude") && c.exists(".local/share/forge/npm"))
        let zshenv = try c.read(".config/forge/.zshenv")
        #expect(zshenv.contains(#"ZDOTDIR="$HOME/.config/forge""#))
        #expect(zshenv.contains("$HOME/.local/share/forge/bin"))
        #expect(!zshenv.contains("mantle"))
        #expect(try c.read(".config/forge/.zshrc").contains(#"ZSH="$HOME/.config/forge/oh-my-zsh""#))
        let known = try c.read(".config/forge/claude/plugins/known_marketplaces.json")
        #expect(known.contains("\(h)/.config/forge/claude/plugins/marketplaces/official"))
        #expect(known.contains("\(h)/.config/mantlex/should-not-change"))
        #expect(try c.read(".config/forge/claude/plugins/installed_plugins.json").contains("\(h)/.config/forge/claude/plugins/cache"))
        // History and logs keep their old paths.
        #expect(try c.read(".config/forge/.zsh_history") == "cd \(h)/.config/mantle/claude\n")
        #expect(try c.read(".config/forge/claude/history.jsonl").contains("/.config/mantle\""))
        #expect(try manager.load().profiles.map(\.name) == ["forge"])
        #expect(try c.read(".zshrc").contains(ZshrcDocument.functionLine("forge")))
    }

    @Test func renameUpdatesGeneratedHeaderAndPrompt() throws {
        let c = try TestHome.make("rename-clean")
        let manager = ProfileManager(env: c.env())
        try manager.create(name: "old", template: .clean)
        try manager.rename("old", to: "new")
        let zshrc = try c.read(".config/new/.zshrc")
        #expect(zshrc.hasPrefix("# Profile: new (template: clean)"))
        #expect(zshrc.contains("PROMPT='[new] %~ %# '"))
        #expect(try c.read(".config/new/.zshenv").hasPrefix("# Profile: new (template: clean)"))
        let out = try zsh(home: c.home, zdotdir: c.home.appendingPathComponent(".config/new"), #"echo "$CODEX_HOME""#)
        #expect(out == "\(c.home.path)/.config/new/codex")
    }

    @Test func renameRollsBackWhenAFileCannotBeRewritten() throws {
        let c = try TestHome.make("rename-rollback-file")
        try c.makeMantle()
        try c.write(duplicatedMantleZshrc, ".zshrc")
        let manager = ProfileManager(env: c.env())
        try manager.adoptUnmanaged()
        let zshrcBefore = try c.read(".zshrc")
        let zshenvBefore = try c.read(".config/mantle/.zshenv")
        let plugins = c.home.appendingPathComponent(".config/mantle/claude/plugins")
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: plugins.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: plugins.path) }

        do {
            try manager.rename("mantle", to: "forge")
            Issue.record("rename should have failed")
        } catch let error as ProfilesError {
            guard case .rolledBack = error else { Issue.record("expected rolledBack, got \(error)"); return }
            #expect(error.localizedDescription.contains("every change was undone"))
        }
        #expect(c.exists(".config/mantle") && c.exists(".local/share/mantle/npm"))
        #expect(!c.exists(".config/forge") && !c.exists(".local/share/forge"))
        #expect(try c.read(".config/mantle/.zshenv") == zshenvBefore)
        #expect(try c.read(".zshrc") == zshrcBefore)
    }

    @Test func renameRollsBackWhenZshrcWriteFails() throws {
        let c = try TestHome.make("rename-rollback-zshrc")
        try c.write("export A=1\n", ".zshrc")
        let manager = ProfileManager(env: c.env())
        try manager.create(name: "old", template: .inherit)
        // Make the backups folder read-only so the final ~/.zshrc write fails.
        let backups = c.home.appendingPathComponent(".config/profilify/backups").path
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: backups)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: backups) }
        let zshrcBefore = try c.read(".zshrc")

        #expect(throws: ProfilesError.self) { try manager.rename("old", to: "new") }
        #expect(c.exists(".config/old/.zshenv") && c.exists(".local/share/old/bin"))
        #expect(!c.exists(".config/new") && !c.exists(".local/share/new"))
        #expect(try c.read(".config/old/.zshenv").hasPrefix("# Profile: old (template: inherit)"))
        #expect(try c.read(".config/old/.zshrc").contains("$HOME/.config/old/claude"))
        #expect(try c.read(".zshrc") == zshrcBefore)
    }

    @Test func renameAndDeleteRefuseWhileRunning() throws {
        let c = try TestHome.make("running")
        let manager = ProfileManager(env: c.env(running: ["busy": [123]]))
        try manager.create(name: "busy", template: .clean)
        #expect(throws: ProfilesError.profileRunning("busy")) { try manager.rename("busy", to: "idle") }
        #expect(throws: ProfilesError.profileRunning("busy")) { try manager.delete("busy") }
        #expect(c.exists(".config/busy"))
    }

    @Test func renameValidatesTheNewName() throws {
        let c = try TestHome.make("rename-validate")
        let manager = ProfileManager(env: c.env())
        try manager.create(name: "a", template: .clean)
        try manager.create(name: "b", template: .clean)
        #expect(throws: ProfilesError.self) { try manager.rename("a", to: "b") }
        #expect(throws: ProfilesError.self) { try manager.rename("a", to: "Bad") }
        #expect(throws: ProfilesError.profileNotFound("zzz")) { try manager.rename("zzz", to: "c") }
    }

    @Test func launchCommandOpensATaggedIsolatedShell() throws {
        let c = try TestHome.make("launch")
        try ProfileManager(env: c.env()).create(name: "tagged", template: .clean)
        let line = LaunchCommand.shellLine(name: "tagged", configDir: c.home.appendingPathComponent(".config/tagged"))
        #expect(line == "export ZDOTDIR='\(c.home.path)/.config/tagged'; exec -a 'zsh[tagged]' /bin/zsh -i")
        let result = try #require(ProcessRunner.run(
            "/usr/bin/env", ["-i", "HOME=\(c.home.path)", "/bin/zsh", "-c", line + #" -c 'echo "$0 $CODEX_HOME"'"#],
            timeout: 20
        ))
        #expect(result.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == "zsh[tagged] \(c.home.path)/.config/tagged/codex")
    }

    @Test func managedFunctionRunsATaggedIsolatedShell() throws {
        let c = try TestHome.make("function")
        let manager = ProfileManager(env: c.env())
        try manager.create(name: "fn", template: .clean)
        // Source only the managed block (the fake ~/.zshrc) and call the function.
        let result = try #require(ProcessRunner.run(
            "/usr/bin/env", ["-i", "HOME=\(c.home.path)", "/bin/zsh", "-c",
                             #"source "$HOME/.zshrc"; fn -c 'echo "$0 $CLAUDE_CONFIG_DIR"'"#],
            timeout: 20
        ))
        #expect(result.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == "zsh[fn] \(c.home.path)/.config/fn/claude")
    }

    @Test func rewriteOnlyTouchesWholeNames() {
        let text = #"a="$HOME/.config/old" b=/x/.config/old/claude c=/x/.config/older d=/x/.local/share/old/npm e=/x/.config/old.bak f=/other/old"#
        let out = ProfileManager.rewrite(text, from: "old", to: "new", shellFile: false)
        #expect(out == #"a="$HOME/.config/new" b=/x/.config/new/claude c=/x/.config/older d=/x/.local/share/new/npm e=/x/.config/old.bak f=/other/old"#)
    }

    // MARK: Delete

    @Test func deleteMovesFoldersToTrashAndRemovesFunction() throws {
        let c = try TestHome.make("delete")
        let manager = ProfileManager(env: c.env())
        try manager.create(name: "gone", template: .clean)
        try manager.create(name: "kept", template: .clean)
        try manager.delete("gone")
        #expect(!c.exists(".config/gone") && !c.exists(".local/share/gone"))
        let trashed = try FileManager.default.contentsOfDirectory(atPath: c.trash.path).sorted()
        #expect(trashed.count == 2)
        #expect(trashed.allSatisfy { $0.hasPrefix("gone-") })
        #expect(try manager.load().profiles.map(\.name) == ["kept"])
        #expect(!(try c.read(".zshrc")).contains("gone()"))
    }

    @Test func deleteRestoresFromTrashWhenASecondStepFails() throws {
        let c = try TestHome.make("delete-rollback")
        let trashDir = c.trash
        let calls = Counter()
        let env = c.env(trash: { url in
            if calls.next() == 2 { throw ProfilesError.fileOperation("Trash is full") }
            let dest = trashDir.appendingPathComponent(url.lastPathComponent + "-t")
            try FileManager.default.moveItem(at: url, to: dest)
            return dest
        })
        let manager = ProfileManager(env: env)
        try manager.create(name: "x", template: .clean)
        let zshrc = try c.read(".zshrc")
        #expect(throws: ProfilesError.self) { try manager.delete("x") }
        #expect(c.exists(".config/x/.zshenv") && c.exists(".local/share/x/npm"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: trashDir.path).isEmpty)
        #expect(try c.read(".zshrc") == zshrc)
    }

    @Test func removeFromListKeepsFolders() throws {
        let c = try TestHome.make("remove-from-list")
        try c.write("""
        # >>> Profilify (managed by Profilify.app — edit via the app) >>>
        ghost() { env ZDOTDIR="$HOME/.config/ghost" /bin/zsh -i "$@"; }
        # <<< Profilify <<<

        """, ".zshrc")
        let manager = ProfileManager(env: c.env())
        let profile = try #require(try manager.load().profiles.first)
        #expect(!profile.configExists)
        try manager.removeFromList("ghost")
        #expect(try manager.load().profiles.isEmpty)
    }

    // MARK: Details

    @Test func detailsReportLoginsAndSize() throws {
        let c = try TestHome.make("details")
        try c.makeMantle()
        try c.write(#"{"oauthAccount":{"emailAddress":"x"},"projects":{}}"#, ".config/mantle/claude/.claude.json")
        try c.write("{}", ".config/mantle/codex/auth.json")
        try c.write(duplicatedMantleZshrc, ".zshrc")
        let manager = ProfileManager(env: c.env())
        try manager.adoptUnmanaged()
        let details = manager.details(for: try #require(try manager.load().profiles.first))
        #expect(details.claudeLoggedIn && details.codexLoggedIn)
        #expect(details.diskBytes > 0)

        try c.write(#"{"projects":{}}"#, ".config/mantle/claude/.claude.json")
        #expect(!ProfileManager.claudeLoggedIn(claudeDir: c.home.appendingPathComponent(".config/mantle/claude")))
        try c.write("{}", ".config/mantle/claude/.credentials.json")
        #expect(ProfileManager.claudeLoggedIn(claudeDir: c.home.appendingPathComponent(".config/mantle/claude")))
    }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func next() -> Int { lock.withLock { value += 1; return value } }
}

/// Runs an interactive zsh with an empty environment, as a fresh terminal would.
func zsh(home: URL, zdotdir: URL, _ script: String) throws -> String {
    let result = try #require(ProcessRunner.run(
        "/usr/bin/env", ["-i", "HOME=\(home.path)", "ZDOTDIR=\(zdotdir.path)", "/bin/zsh", "-i", "-c", script],
        timeout: 20
    ))
    #expect(result.status == 0)
    return result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
}
