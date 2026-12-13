import Foundation

public struct Profile: Identifiable, Equatable, Sendable {
    public var name: String
    public var configDir: URL
    public var dataDir: URL
    public var configExists: Bool
    public var dataExists: Bool
    public var template: TemplateKind
    public var id: String { name }
}

public struct ProfileDetails: Equatable, Sendable {
    public var diskBytes: Int64
    public var claudeLoggedIn: Bool
    public var codexLoggedIn: Bool
}

public struct ProfilesSnapshot: Equatable, Sendable {
    public var profiles: [Profile]
    /// Unmanaged profile functions in ~/.zshrc that can be adopted into the block.
    public var adoptable: [String]
    public var hasBlock: Bool
}

/// All profile operations. Every write to ~/.zshrc is backed up first and done
/// atomically; multi-step operations undo completed steps when a later one fails.
public struct ProfileManager: Sendable {
    public let env: ProfilesEnvironment

    public init(env: ProfilesEnvironment) { self.env = env }

    private var fm: FileManager { .default }

    // MARK: Reading

    public func load() throws -> ProfilesSnapshot {
        let (doc, _) = try readDocument()
        let profiles = doc.profileNames.map(profile)
        return ProfilesSnapshot(profiles: profiles, adoptable: doc.adoptableNames, hasBlock: doc.hasBlock)
    }

    func profile(_ name: String) -> Profile {
        let config = env.configDir(name)
        let data = env.dataDir(name)
        var template = TemplateKind.custom
        for file in [".zshenv", ".zshrc"] {
            if let text = try? String(contentsOf: config.appendingPathComponent(file), encoding: .utf8) {
                template = TemplateFiles.kind(fromFileText: text)
                break
            }
        }
        return Profile(
            name: name, configDir: config, dataDir: data,
            configExists: isDirectory(config), dataExists: isDirectory(data), template: template
        )
    }

    /// Slow: walks both folders. Call off the main thread.
    public func details(for profile: Profile) -> ProfileDetails {
        let claude = profile.configDir.appendingPathComponent("claude")
        let codex = profile.configDir.appendingPathComponent("codex")
        return ProfileDetails(
            diskBytes: diskSize(profile.configDir) + diskSize(profile.dataDir),
            claudeLoggedIn: Self.claudeLoggedIn(claudeDir: claude),
            codexLoggedIn: fm.fileExists(atPath: codex.appendingPathComponent("auth.json").path)
        )
    }

    /// Claude Code keeps credentials in the Keychain on macOS, so `.credentials.json`
    /// is usually absent; a signed-in config has an `oauthAccount` (or API key) in `.claude.json`.
    static func claudeLoggedIn(claudeDir: URL) -> Bool {
        if FileManager.default.fileExists(atPath: claudeDir.appendingPathComponent(".credentials.json").path) { return true }
        guard let data = try? Data(contentsOf: claudeDir.appendingPathComponent(".claude.json")),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        if let account = json["oauthAccount"] as? [String: Any], !account.isEmpty { return true }
        if let key = json["primaryApiKey"] as? String, !key.isEmpty { return true }
        return false
    }

    func diskSize(_ dir: URL) -> Int64 {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isRegularFileKey]
        guard let walker = fm.enumerator(at: dir, includingPropertiesForKeys: keys, options: [], errorHandler: { _, _ in true })
        else { return 0 }
        var total: Int64 = 0
        for case let url as URL in walker {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            total += Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
        }
        return total
    }

    /// PIDs of processes running inside each profile, keyed by name.
    public func runningShells(for names: [String]) throws -> [String: [Int32]] {
        try env.runningShells(names.map { RunningShells.Target(name: $0, configDir: env.configDir($0).path) })
    }

    // MARK: Adopt / remove from list

    public func adoptUnmanaged() throws {
        var (doc, original) = try readDocument()
        try doc.adoptUnmanaged()
        try writeDocument(doc, original: original)
    }

    /// Removes the function only; folders are not touched.
    public func removeFromList(_ name: String) throws {
        var (doc, original) = try readDocument()
        guard doc.profileNames.contains(name) else { throw ProfilesError.profileNotFound(name) }
        try doc.removeProfile(name)
        try writeDocument(doc, original: original)
    }

    // MARK: Create

    @discardableResult
    public func create(name: String, template: ProfileTemplate) throws -> Profile {
        var (doc, original) = try readDocument()
        try NameValidator.validate(name, existing: doc.profileNames, env: env)
        let config = env.configDir(name)
        let data = env.dataDir(name)
        let tx = Transaction(operation: "Creating “\(name)”")
        try tx.run {
            try fm.createDirectory(at: config, withIntermediateDirectories: true)
            tx.onUndo("move \(config.path) to the Trash") { _ = try env.trash(config) }
            for sub in ["claude", "codex", "xdg"] {
                try fm.createDirectory(at: config.appendingPathComponent(sub), withIntermediateDirectories: false)
            }
            try write(TemplateFiles.zshenv(name, template), config.appendingPathComponent(".zshenv"))
            try write(TemplateFiles.zshrc(name, template), config.appendingPathComponent(".zshrc"))

            try fm.createDirectory(at: data, withIntermediateDirectories: true)
            tx.onUndo("move \(data.path) to the Trash") { _ = try env.trash(data) }
            for sub in ["bin", "npm"] {
                try fm.createDirectory(at: data.appendingPathComponent(sub), withIntermediateDirectories: false)
            }

            try doc.addProfile(name)
            try writeDocument(doc, original: original)
        }
        return profile(name)
    }

    // MARK: Rename

    /// Files whose absolute paths are rewritten on rename (never logs or history).
    func knownConfigFiles(in config: URL) -> [URL] {
        var files = [".zshenv", ".zshrc", "codex/config.toml"].map { config.appendingPathComponent($0) }
        let plugins = config.appendingPathComponent("claude/plugins")
        if let items = try? fm.contentsOfDirectory(at: plugins, includingPropertiesForKeys: nil) {
            files += items.filter { $0.pathExtension == "json" }.sorted { $0.path < $1.path }
        }
        return files.filter { fm.fileExists(atPath: $0.path) }
    }

    public func rename(_ old: String, to new: String) throws {
        var (doc, original) = try readDocument()
        guard doc.profileNames.contains(old) else { throw ProfilesError.profileNotFound(old) }
        try NameValidator.validate(new, existing: doc.profileNames, env: env)
        try ensureNotRunning(old)
        let oldConfig = env.configDir(old), newConfig = env.configDir(new)
        let oldData = env.dataDir(old), newData = env.dataDir(new)
        guard isDirectory(oldConfig) else { throw ProfilesError.configFolderMissing(oldConfig.path) }

        let tx = Transaction(operation: "Renaming “\(old)” to “\(new)”")
        try tx.run {
            try move(oldConfig, to: newConfig)
            tx.onUndo("move \(newConfig.path) back to \(oldConfig.path)") { try move(newConfig, to: oldConfig) }
            if isDirectory(oldData) {
                try fm.createDirectory(at: env.dataRoot, withIntermediateDirectories: true)
                try move(oldData, to: newData)
                tx.onUndo("move \(newData.path) back to \(oldData.path)") { try move(newData, to: oldData) }
            }
            for file in knownConfigFiles(in: newConfig) {
                let text: String
                do { text = try String(contentsOf: file, encoding: .utf8) } catch {
                    throw ProfilesError.fileOperation("Couldn't read \(file.path): \(error.readable)")
                }
                let isShellFile = file.lastPathComponent.hasPrefix(".zsh")
                let updated = Self.rewrite(text, from: old, to: new, shellFile: isShellFile)
                guard updated != text else { continue }
                try SafeFile.write(updated, to: file)
                tx.onUndo("restore \(file.path)") { try SafeFile.write(text, to: file) }
            }
            try doc.renameProfile(old, to: new)
            try writeDocument(doc, original: original)
        }
    }

    /// Rewrites `/.config/<old>` and `/.local/share/<old>` path components (whole
    /// names only), plus the generated header and prompt in shell files.
    public static func rewrite(_ text: String, from old: String, to new: String, shellFile: Bool) -> String {
        let name = NSRegularExpression.escapedPattern(for: old)
        var result = replacing(#"(/\.config/|/\.local/share/)\#(name)(?![A-Za-z0-9_.-])"#, in: text, with: "$1\(new)")
        if shellFile {
            result = replacing(#"(?m)^(# Profile: )\#(name)( \(template: )"#, in: result, with: "$1\(new)$2")
            result = replacing(#"(?m)^(PROMPT='\[)\#(name)(\] )"#, in: result, with: "$1\(new)$2")
        }
        return result
    }

    /// `template` may use `$1`-style references; names are validated, so they
    /// contain no template metacharacters.
    private static func replacing(_ pattern: String, in text: String, with template: String) -> String {
        let re = try! NSRegularExpression(pattern: pattern)
        return re.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
    }

    // MARK: Delete

    /// Moves both folders to the Trash (never a permanent delete) and removes the function.
    public func delete(_ name: String) throws {
        var (doc, original) = try readDocument()
        guard doc.profileNames.contains(name) else { throw ProfilesError.profileNotFound(name) }
        try ensureNotRunning(name)
        let tx = Transaction(operation: "Deleting “\(name)”")
        try tx.run {
            for dir in [env.configDir(name), env.dataDir(name)] where exists(dir) {
                let trashed: URL
                do { trashed = try env.trash(dir) } catch {
                    throw ProfilesError.fileOperation("Couldn't move \(dir.path) to the Trash: \(error.readable)")
                }
                tx.onUndo("put \(dir.path) back from the Trash (\(trashed.path))") { try move(trashed, to: dir) }
            }
            try doc.removeProfile(name)
            try writeDocument(doc, original: original)
        }
    }

    // MARK: Helpers

    private func ensureNotRunning(_ name: String) throws {
        if let pids = try runningShells(for: [name])[name], !pids.isEmpty { throw ProfilesError.profileRunning(name) }
    }

    private func isDirectory(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        return fm.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }

    private func exists(_ url: URL) -> Bool {
        (try? url.checkResourceIsReachable()) == true || (try? fm.destinationOfSymbolicLink(atPath: url.path)) != nil
    }

    private func move(_ from: URL, to: URL) throws {
        do { try fm.moveItem(at: from, to: to) } catch {
            throw ProfilesError.fileOperation("Couldn't move \(from.path) to \(to.path): \(error.readable)")
        }
    }

    private func write(_ text: String, _ url: URL) throws {
        do { try Data(text.utf8).write(to: url, options: .withoutOverwriting) } catch {
            throw ProfilesError.fileOperation("Couldn't write \(url.path): \(error.readable)")
        }
    }

    func readDocument() throws -> (ZshrcDocument, String) {
        let url = env.zshrc
        let text: String
        if fm.fileExists(atPath: url.path) {
            do { text = try String(contentsOf: url, encoding: .utf8) } catch {
                throw ProfilesError.fileOperation("Couldn't read \(url.path): \(error.readable)")
            }
        } else {
            text = ""
        }
        return (try ZshrcDocument(text: text), text)
    }

    /// Backs up ~/.zshrc, then replaces it atomically. Refuses if the file changed
    /// since it was read, so edits made elsewhere are never overwritten.
    func writeDocument(_ doc: ZshrcDocument, original: String) throws {
        let (_, current) = try readDocument()
        guard current == original else {
            throw ProfilesError.fileOperation("~/.zshrc changed while Profilify was editing it. Nothing was written; refresh and try again.")
        }
        guard doc.text != original else { return }
        try SafeFile.backup(env.zshrc, into: env.backupsDir, prefix: "zshrc", date: env.now())
        try SafeFile.write(doc.text, to: env.zshrc)
    }
}

/// Runs steps and, if one throws, runs the recorded undo actions in reverse.
final class Transaction {
    let operation: String
    private var undos: [(String, () throws -> Void)] = []

    init(operation: String) { self.operation = operation }

    func onUndo(_ description: String, _ action: @escaping () throws -> Void) {
        undos.append((description, action))
    }

    func run(_ body: () throws -> Void) throws {
        do {
            try body()
        } catch {
            let cause = error.readable
            var problems: [String] = []
            for (description, action) in undos.reversed() {
                do { try action() } catch { problems.append("Couldn't \(description): \(error.readable)") }
            }
            undos = []
            throw problems.isEmpty
                ? ProfilesError.rolledBack(operation: operation, cause: cause)
                : ProfilesError.rollbackFailed(operation: operation, cause: cause, rollbackProblems: problems)
        }
    }
}
