import Foundation
@testable import ProfilesCore

/// Every test works in its own folder under <package>/testhome/runN/, never the real home.
enum TestHome {
    static let packageRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// testhome/runN for this test process: the first N not used by an earlier run.
    static let runDir: URL = {
        let base = packageRoot.appendingPathComponent("testhome")
        let fm = FileManager.default
        var n = 1
        while true {
            let dir = base.appendingPathComponent("run\(n)")
            if (try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: nil)) != nil,
               (try? fm.contentsOfDirectory(atPath: dir.path))?.isEmpty == true,
               !fm.fileExists(atPath: dir.appendingPathComponent(".claimed").path) {
                fm.createFile(atPath: dir.appendingPathComponent(".claimed").path, contents: nil)
                return dir
            }
            n += 1
        }
    }()

    struct Case {
        let root: URL
        let home: URL
        let trash: URL
    }

    static func make(_ label: String) throws -> Case {
        let root = runDir.appendingPathComponent("\(label)-\(UUID().uuidString.prefix(8))")
        let home = root.appendingPathComponent("home")
        let trash = root.appendingPathComponent("Trash")
        for dir in [home, trash, home.appendingPathComponent(".config"), home.appendingPathComponent(".local/share")] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return Case(root: root, home: home, trash: trash)
    }
}

extension TestHome.Case {
    func env(
        commands: Set<String> = [],
        running: [String: [Int32]] = [:],
        trash customTrash: (@Sendable (URL) throws -> URL)? = nil
    ) -> ProfilesEnvironment {
        let trashDir = trash
        return ProfilesEnvironment(
            home: home,
            trash: customTrash ?? { url in
                let dest = trashDir.appendingPathComponent("\(url.lastPathComponent)-\(UUID().uuidString.prefix(6))")
                try FileManager.default.moveItem(at: url, to: dest)
                return dest
            },
            commandExists: { commands.contains($0) },
            runningShells: { targets in running.filter { name in targets.contains { $0.name == name.key } } },
            now: { Date(timeIntervalSince1970: 1_800_000_000) }
        )
    }

    func write(_ text: String, _ relative: String) throws {
        let url = home.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    func read(_ relative: String) throws -> String {
        try String(contentsOf: home.appendingPathComponent(relative), encoding: .utf8)
    }

    func exists(_ relative: String) -> Bool {
        FileManager.default.fileExists(atPath: home.appendingPathComponent(relative).path)
    }

    /// A copy of the user's real mantle layout (format only), with absolute paths into this fake home.
    func makeMantle() throws {
        let h = home.path
        try write("""
        export ZDOTDIR="$HOME/.config/mantle"
        export NPM_CONFIG_PREFIX="$HOME/.local/share/mantle/npm"
        export CLAUDE_CONFIG_DIR="$HOME/.config/mantle/claude"
        export CODEX_HOME="$HOME/.config/mantle/codex"
        export XDG_CONFIG_HOME="$HOME/.config/mantle/xdg"
        export PATH="$NPM_CONFIG_PREFIX/bin:$HOME/.local/share/mantle/bin:$PATH"
        export HISTFILE="$ZDOTDIR/.zsh_history"

        """, ".config/mantle/.zshenv")
        try write("""
        export ZSH="$HOME/.config/mantle/oh-my-zsh"
        export ZSH_CACHE_DIR="$HOME/.config/mantle/cache"
        export HISTFILE="$HOME/.config/mantle/.zsh_history"
        ZSH_THEME="agnoster"

        """, ".config/mantle/.zshrc")
        try write("""
        {"official":{"installLocation":"\(h)/.config/mantle/claude/plugins/marketplaces/official"},
         "other":{"installLocation":"\(h)/.config/mantlex/should-not-change"}}
        """, ".config/mantle/claude/plugins/known_marketplaces.json")
        try write("""
        {"plugins":{"a":[{"installPath":"\(h)/.config/mantle/claude/plugins/cache/a/1.0.0"}]}}
        """, ".config/mantle/claude/plugins/installed_plugins.json")
        try write("cd \(h)/.config/mantle/claude\n", ".config/mantle/.zsh_history")
        try write("{\"display\":\"\(h)/.config/mantle\"}\n", ".config/mantle/claude/history.jsonl")
        try write("", ".config/mantle/oh-my-zsh/oh-my-zsh.sh")
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".local/share/mantle/bin"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".local/share/mantle/npm"), withIntermediateDirectories: true)
    }
}

/// The exact shape of the user's real ~/.zshrc around the duplicated mantle function.
let duplicatedMantleZshrc = """
# pnpm
export PNPM_HOME='/Users/example/Library/pnpm'
# pnpm end

mantle() {
  env ZDOTDIR="$HOME/.config/mantle" /bin/zsh -i
}

mantle() {
  env ZDOTDIR="$HOME/.config/mantle" /bin/zsh -i
}

# 0.security CLI
export PATH='/Users/example/.0/bin':"$PATH"

"""
