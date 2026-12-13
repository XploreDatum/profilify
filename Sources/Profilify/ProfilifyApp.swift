import AppKit
import ProfilesCore
import SwiftUI

enum SettingsKey {
    static let defaultTemplate = "defaultTemplate"
    static let terminalApp = "terminalApp"
    /// "system" (default), "light" or "dark".
    static let appearance = "appearance"
}

/// Keeps the app alive in the menu bar when the main window closes, reopens the window
/// from the Dock, and applies the Appearance setting to every window.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    /// The one Sparkle updater for the app's lifetime; starts its scheduled checks now.
    let updater = AppUpdater()
    private var defaultsObserver: NSObjectProtocol?

    func applicationWillFinishLaunching(_ notification: Notification) {
        AppearanceMode.applyStored()
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { AppearanceMode.applyStored() }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        showMenuPreviewIfRequested()
        // Development aid for screenshots: PROFILIFY_OPEN_MENU=1 opens the menu bar
        // popover a moment after launch by clicking the app's own status item button.
        if ProcessInfo.processInfo.environment["PROFILIFY_OPEN_MENU"] == "1" {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(3))
                let button = NSApp.windows
                    .filter { $0.className.contains("StatusBar") }
                    .compactMap { Self.findButton(in: $0.contentView) }
                    .first
                button?.performClick(nil)
            }
        }
    }

    /// Development aid: PROFILIFY_MENU_PREVIEW=1 shows the popover's view in a plain
    /// window (same view, same model) so it can be screenshotted when the real status
    /// item can't be clicked by automation.
    private var previewWindow: NSWindow?

    private func showMenuPreviewIfRequested() {
        guard ProcessInfo.processInfo.environment["PROFILIFY_MENU_PREVIEW"] == "1" else { return }
        let host = NSHostingView(rootView: MenuBarView().environment(model).environmentObject(updater).background(.regularMaterial))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 400),
                              styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.title = "Menu Preview"
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.contentView = host
        window.setContentSize(host.fittingSize)
        window.center()
        window.makeKeyAndOrderFront(nil)
        previewWindow = window
    }

    private static func findButton(in view: NSView?) -> NSButton? {
        guard let view else { return nil }
        if let button = view as? NSButton { return button }
        for sub in view.subviews { if let b = findButton(in: sub) { return b } }
        return nil
    }

    /// profilify://open/<name> links. AppKit delivers them here whether the app was
    /// already running (window open or menu bar only) or launched by the link.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme?.lowercased() == ProfileLink.scheme {
            Task { await model.handleLink(url) }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { model.showMainWindow() }
        return true
    }
}

@main
struct ProfilifyApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    init() {
        // Needed when the binary runs outside its .app bundle (e.g. `swift run`).
        NSApplication.shared.setActivationPolicy(.regular)
    }

    var body: some Scene {
        let model = delegate.model
        let updater = delegate.updater
        Window("Profilify", id: "launcher") {
            ContentView()
                .environment(model)
                .frame(minWidth: 860, minHeight: 520)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1120, height: 720)
        .commands {
            CommandGroup(after: .appInfo) {
                CheckForUpdatesCommand(updater: updater)
            }
            CommandGroup(replacing: .newItem) {
                Button("New Profile…") { model.requestNewProfile() }
                    .keyboardShortcut("n")
            }
            CommandGroup(after: .textEditing) {
                Button("Search Profiles") {
                    model.showMainWindow()
                    model.requestSearchFocus()
                }
                .keyboardShortcut("k")
            }
            CommandGroup(after: .toolbar) {
                Button("Refresh") { Task { await model.refresh() } }
                    .keyboardShortcut("r")
            }
        }

        MenuBarExtra {
            MenuBarView()
                .environment(model)
                .environmentObject(updater)
        } label: {
            MenuBarLabel()
                .environment(model)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environmentObject(updater)
        }
    }
}

private struct MenuBarLabel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Image(nsImage: StatusIcon.image(running: model.anyRunning))
            .accessibilityLabel(model.anyRunning ? "Profilify, \(model.runningCount) running" : "Profilify")
            .onAppear { model.openWindowAction = openWindow }
            // The label lives for the whole session, so it keeps the running dot fresh even
            // while no window is open. Only `ps` runs here, never the folder-size scan.
            .task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(15))
                    await model.refreshRunning()
                }
            }
    }
}

struct SettingsView: View {
    @AppStorage(SettingsKey.defaultTemplate) private var defaultTemplate = ProfileTemplate.inherit.rawValue
    @AppStorage(SettingsKey.terminalApp) private var terminalApp: String?
    @AppStorage(SettingsKey.appearance) private var appearance = AppearanceMode.system.rawValue
    @EnvironmentObject private var updater: AppUpdater

    var body: some View {
        Form {
            Section {
                Picker(selection: Binding(
                    get: { AppearanceMode(rawValue: appearance) ?? .system },
                    set: { appearance = $0.rawValue }
                )) {
                    ForEach(AppearanceMode.allCases) { Text($0.title).tag($0) }
                } label: {
                    SettingLabel(title: "Appearance", systemImage: "circle.lefthalf.filled", color: Color(hex: 0x5B5BD6))
                }
                .pickerStyle(.segmented)
            } footer: {
                Text("System follows macOS. Applies to the window, sheets and the menu bar popover.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Picker(selection: $defaultTemplate) {
                    ForEach(ProfileTemplate.allCases) { Text($0.title).tag($0.rawValue) }
                } label: {
                    SettingLabel(title: "Default template", systemImage: "doc.badge.plus", color: Color(hex: 0xE8890C))
                }
                Picker(selection: Binding(
                    get: { TerminalApp.resolved(terminalApp).rawValue },
                    set: { terminalApp = $0 }
                )) {
                    ForEach(TerminalApp.installed) { Text($0.title).tag($0.rawValue) }
                } label: {
                    SettingLabel(title: "Open profiles in", systemImage: "terminal", color: Color(hex: 0x6E6E73))
                }
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text(ProfileTemplate(rawValue: defaultTemplate)?.summary ?? "")
                    if TerminalApp.resolved(terminalApp) == .terminal {
                        Label("Prompt themes like agnoster need a Powerline font; set one in Terminal › Settings › Profiles, or use Warp/iTerm2.",
                              systemImage: "textformat")
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Toggle(isOn: Binding(
                    get: { updater.automaticallyChecksForUpdates },
                    set: { updater.setAutomaticallyChecks($0) }
                )) {
                    SettingLabel(title: "Automatically check for updates", systemImage: "arrow.triangle.2.circlepath", color: Color(hex: 0x0A6FE0))
                }
                Toggle(isOn: Binding(
                    get: { updater.automaticallyDownloadsUpdates },
                    set: { updater.setAutomaticallyDownloads($0) }
                )) {
                    SettingLabel(title: "Automatically download and install", systemImage: "arrow.down.circle", color: Color(hex: 0x2E9D4F))
                }
                .disabled(!updater.automaticallyChecksForUpdates)
            } footer: {
                HStack {
                    Text(updater.isAvailable
                         ? "Profilify \(Self.versionString). Updates are signed and checked daily."
                         : "Updates are only available in the installed app.")
                    Spacer()
                    Button("Check Now") { updater.checkForUpdates() }
                        .buttonStyle(FlatButtonStyle(kind: .outline, height: 26, fullWidth: false))
                        .disabled(!updater.canCheckForUpdates)
                }
                .font(.caption).foregroundStyle(.secondary)
            }
            .disabled(!updater.isAvailable)
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .frame(width: 480, height: TerminalApp.resolved(terminalApp) == .terminal ? 446 : 416)
    }

    private static var versionString: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }
}

/// System Settings-style row label: white symbol in a coloured rounded square.
private struct SettingLabel: View {
    let title: String
    let systemImage: String
    let color: Color

    var body: some View {
        Label {
            Text(title)
        } icon: {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(color)
                .frame(width: 22, height: 22)
                .overlay(Image(systemName: systemImage).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white))
                .accessibilityHidden(true)
        }
    }
}
