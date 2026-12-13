import AppKit
import Observation
import ProfilesCore
import SwiftUI

@MainActor @Observable
final class AppModel {
    let manager: ProfileManager

    private(set) var profiles: [Profile] = []
    private(set) var adoptable: [String] = []
    private(set) var details: [String: ProfileDetails] = [:]
    /// PIDs per profile name. nil when `ps` failed, so the state is unknown.
    private(set) var running: [String: [Int32]]? = [:]
    private(set) var loadError: String?
    private(set) var isRefreshing = false
    private(set) var isWorking = false
    /// True once the first refresh finished (successfully or not).
    private(set) var hasLoaded = false

    var selection: String?
    var showCreate = false
    var renaming: Profile?
    var deleting: Profile?
    var changingIcon: Profile?
    var showAdoptPrompt = false
    private var offeredAdoption = false
    private var refreshGeneration = 0

    enum Filter: Hashable { case all, running }
    var filter: Filter = .all
    var search = ""
    /// Bumped by ⌘K; the header search field focuses itself when it changes.
    private(set) var searchFocusRequest = 0

    private let appearanceStore: AppearanceStore
    private(set) var appearances = AppearanceTable()
    /// Set when appearance.json exists but can't be read; the next save backs it up first.
    private var appearanceFileCorrupt = false

    /// Captured from a long-lived view so the menu bar and Dock can (re)open the main window.
    var openWindowAction: OpenWindowAction?

    /// PROFILIFY_HOME points the whole app at a fake home (development and screenshots
    /// only); otherwise the real home is used.
    static func defaultManager() -> ProfileManager {
        var env = ProfilesEnvironment.live()
        if let fake = ProcessInfo.processInfo.environment["PROFILIFY_HOME"], !fake.isEmpty {
            env.home = URL(fileURLWithPath: fake, isDirectory: true).standardizedFileURL
        }
        return ProfileManager(env: env)
    }

    init(manager: ProfileManager = AppModel.defaultManager()) {
        self.manager = manager
        self.appearanceStore = AppearanceStore(env: manager.env)
        loadAppearances()
    }

    var selectedProfile: Profile? { profiles.first { $0.name == selection } }

    func isRunning(_ name: String) -> Bool? { running.map { !($0[name] ?? []).isEmpty } }

    func shellCount(_ name: String) -> Int { running?[name]?.count ?? 0 }

    var runningCount: Int { profiles.filter { isRunning($0.name) == true }.count }

    var anyRunning: Bool { runningCount > 0 }

    /// Profiles after the header filter and search text.
    var visibleProfiles: [Profile] {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        return profiles.filter { profile in
            (filter == .all || isRunning(profile.name) == true)
                && (query.isEmpty || profile.name.lowercased().contains(query))
        }
    }

    func requestSearchFocus() { searchFocusRequest += 1 }

    /// `~`-abbreviated path relative to the home the app manages.
    func displayPath(_ url: URL) -> String {
        let home = manager.env.home.path
        let path = url.path
        if path == home { return "~" }
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }

    // MARK: Appearance (icon + colour)

    func appearance(for name: String) -> ProfileAppearance { appearances.appearance(for: name) }

    private func loadAppearances() {
        do {
            appearances = try appearanceStore.load()
            appearanceFileCorrupt = false
        } catch {
            appearanceFileCorrupt = FileManager.default.fileExists(atPath: appearanceStore.file.path)
            appearances = AppearanceTable()
        }
    }

    /// Applies a change to the table and saves it; on failure the old table is kept.
    private func updateAppearances(_ title: String, _ change: (inout AppearanceTable) -> Void) {
        var table = appearances
        change(&table)
        guard table != appearances else { return }
        do {
            try appearanceStore.save(table, backupCorrupt: appearanceFileCorrupt)
            appearances = table
            appearanceFileCorrupt = false
        } catch {
            report(title, error)
        }
    }

    func setAppearance(_ appearance: ProfileAppearance, for name: String) {
        updateAppearances("Couldn't save the icon for “\(name)”") { $0.set(appearance, for: name) }
    }

    // MARK: Windows

    func showMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        // openWindow brings an existing `Window` scene to the front or recreates it after close.
        if let openWindowAction {
            openWindowAction(id: "launcher")
        } else if let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("launcher") == true }) {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        }
    }

    func requestNewProfile() {
        showMainWindow()
        showCreate = true
    }

    // MARK: Actions on a profile

    /// Opens a profile shell in `terminal`, or in the Settings default when nil.
    /// A one-off choice ("Open in ▸") never changes the default.
    func openShell(_ profile: Profile, in terminal: TerminalApp? = nil) {
        let app = terminal ?? TerminalApp.resolved(UserDefaults.standard.string(forKey: SettingsKey.terminalApp))
        do {
            try TerminalLauncher.open(profile, in: app, home: manager.env.home)
        } catch {
            report("Couldn't open a terminal", error)
        }
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            await refresh()
        }
    }

    func reveal(_ profile: Profile) {
        let urls = [profile.configDir, profile.dataDir].filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !urls.isEmpty else { NSSound.beep(); return }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    func copyLink(_ profile: Profile) {
        guard let url = ProfileLink.url(for: profile.name) else { NSSound.beep(); return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.absoluteString, forType: .string)
    }

    /// The link wrapped for pasting into a terminal: `open profilify://open/<name>`.
    func copyOpenCommand(_ profile: Profile) {
        guard let url = ProfileLink.url(for: profile.name) else { NSSound.beep(); return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("open \(url.absoluteString)", forType: .string)
    }

    /// Handles `profilify://open/<name>[?terminal=…]`. Only ever opens a managed profile's
    /// shell; anything else is reported and nothing runs.
    func handleLink(_ url: URL) async {
        if !hasLoaded { await refresh() }
        if let loadError {
            report("Couldn't open the link", LaunchError(errorDescription: "~/.zshrc couldn't be read: \(loadError)"))
            return
        }
        do {
            let link = try ProfileLink.parse(url, existing: profiles.map(\.name), terminals: TerminalApp.allCases.map(\.rawValue))
            guard let profile = profiles.first(where: { $0.name == link.name }) else { return }
            guard profile.configExists else {
                report("Couldn't open “\(profile.name)”", ProfilesError.configFolderMissing(profile.configDir.path))
                return
            }
            let requested = link.terminal.flatMap(TerminalApp.init(rawValue:)).flatMap { $0.appURL == nil ? nil : $0 }
            openShell(profile, in: requested)
        } catch {
            report("Couldn't open the link", error)
        }
    }

    func copyCommand(_ profile: Profile) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(profile.name, forType: .string)
    }

    func editZshenv(_ profile: Profile) {
        let file = profile.configDir.appendingPathComponent(".zshenv")
        Task {
            do { try await TerminalLauncher.edit(file) }
            catch { report("Couldn't open .zshenv", error) }
        }
    }

    /// Reason rename/delete are unavailable, or nil when allowed.
    func lockReason(_ profile: Profile) -> String? {
        if isWorking { return "Another change is in progress." }
        switch isRunning(profile.name) {
        case .none: return "Couldn't check for running shells. Refresh to try again."
        case .some(true):
            let pids = (running?[profile.name] ?? []).map(String.init).joined(separator: ", ")
            return "A shell for this profile is running (PID \(pids)). Exit it, then refresh."
        case .some(false): return nil
        }
    }

    // MARK: Loading

    func refresh() async {
        refreshGeneration += 1
        let generation = refreshGeneration
        isRefreshing = true
        defer { if generation == refreshGeneration { isRefreshing = false } }
        loadAppearances()
        let manager = self.manager
        let result = await Task.detached { () -> Result<(ProfilesSnapshot, [String: [Int32]]?), Error> in
            Result {
                let snapshot = try manager.load()
                let running = try? manager.runningShells(for: snapshot.profiles.map(\.name))
                return (snapshot, running)
            }
        }.value
        guard generation == refreshGeneration else { return }
        hasLoaded = true
        switch result {
        case .failure(let error):
            loadError = error.localizedDescription
            profiles = []
            adoptable = []
        case .success(let (snapshot, running)):
            loadError = nil
            profiles = snapshot.profiles
            adoptable = snapshot.adoptable
            self.running = running
            if let selection, !profiles.contains(where: { $0.name == selection }) { self.selection = nil }
            if selection == nil { selection = profiles.first?.name }
            if !adoptable.isEmpty && !offeredAdoption {
                offeredAdoption = true
                showAdoptPrompt = true
            }
            loadDetails(for: snapshot.profiles, generation: generation)
        }
    }

    /// Updates only the running-shell state (cheap: one `ps`). Skipped while a full
    /// refresh or a change is in flight, which update it anyway.
    func refreshRunning() async {
        guard !isRefreshing, !isWorking, loadError == nil, !profiles.isEmpty else { return }
        let manager = self.manager
        let names = profiles.map(\.name)
        let generation = refreshGeneration
        let result = await Task.detached { try? manager.runningShells(for: names) }.value
        guard generation == refreshGeneration else { return }
        if result != running { running = result }
    }

    private func loadDetails(for profiles: [Profile], generation: Int) {
        let manager = self.manager
        for profile in profiles {
            Task {
                let details = await Task.detached { manager.details(for: profile) }.value
                if generation == refreshGeneration { self.details[profile.name] = details }
            }
        }
    }

    // MARK: Changes

    /// Runs a core operation off the main thread, then refreshes. Errors become alerts
    /// unless `rethrow` is set, in which case the caller (a sheet) shows them inline.
    @discardableResult
    func perform(_ title: String, rethrow: Bool = false, _ work: @escaping @Sendable (ProfileManager) throws -> Void) async throws -> Bool {
        isWorking = true
        let manager = self.manager
        let result = await Task.detached { Result { try work(manager) } }.value
        isWorking = false
        await refresh()
        switch result {
        case .success: return true
        case .failure(let error):
            if rethrow { throw error }
            report(title, error)
            return false
        }
    }

    func create(name: String, template: ProfileTemplate, appearance: ProfileAppearance? = nil) async throws {
        try await perform("Couldn't create profile", rethrow: true) { try $0.create(name: name, template: template) }
        if let appearance { setAppearance(appearance, for: name) }
        selection = name
    }

    func rename(_ old: String, to new: String) async throws {
        try await perform("Couldn't rename profile", rethrow: true) { try $0.rename(old, to: new) }
        do { try WarpLaunchConfig.rename(old, to: new, configDir: manager.env.configDir(new), env: manager.env) }
        catch { report("Couldn't update the Warp launch configuration", error) }
        updateAppearances("Couldn't move the icon of “\(old)” to “\(new)”") { $0.rename(old, to: new) }
        selection = new
    }

    func delete(_ name: String) async {
        if (try? await perform("Couldn't delete “\(name)”", { try $0.delete(name) })) == true {
            do { try WarpLaunchConfig.remove(name, env: manager.env) }
            catch { report("Couldn't remove the Warp launch configuration", error) }
            updateAppearances("Couldn't forget the icon of “\(name)”") { $0.remove(name) }
        }
    }

    func removeFromList(_ name: String) async {
        if (try? await perform("Couldn't remove “\(name)” from the list", { try $0.removeFromList(name) })) == true {
            updateAppearances("Couldn't forget the icon of “\(name)”") { $0.remove(name) }
        }
    }

    func adopt() async {
        _ = try? await perform("Couldn't adopt existing profiles") { try $0.adoptUnmanaged() }
    }

    /// Shows an error as a sheet on the main window, or as a standalone alert when the
    /// app runs from the menu bar only. (An AppKit alert: the SwiftUI `.alert` on the main
    /// window never presented errors raised outside a view action, e.g. from a link.)
    func report(_ title: String, _ error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: "OK")
        // A window that already shows a sheet queues this one until that sheet closes.
        if let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("launcher") == true && $0.isVisible }) {
            alert.beginSheetModal(for: window)
        } else {
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }
}
