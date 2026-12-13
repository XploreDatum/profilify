import AppKit
import ProfilesCore
import SwiftUI

/// Main window: header bar, grid of profile tiles, inspector on the right (design B).
struct ContentView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            HeaderBar()
            Rectangle().fill(Palette.separator).frame(height: 1)
            HStack(spacing: 0) {
                MainArea()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Rectangle().fill(Palette.separator).frame(width: 1)
                InspectorView()
                    .frame(width: 300)
                    .frame(maxHeight: .infinity)
                    .background(Palette.bar)
            }
        }
        .background(Palette.window)
        .foregroundStyle(Palette.text)
        .ignoresSafeArea(.container, edges: .top)
        .task { await model.refresh() }
        .onAppear { model.openWindowAction = openWindow }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await model.refresh() }
        }
        .sheet(isPresented: $model.showCreate) { CreateProfileSheet().environment(model) }
        .sheet(item: $model.renaming) { RenameProfileSheet(profile: $0).environment(model) }
        .sheet(item: $model.changingIcon) { ChangeIconSheet(profile: $0).environment(model) }
        .confirmationDialog(
            "Delete “\(model.deleting?.name ?? "")”?",
            isPresented: Binding(get: { model.deleting != nil }, set: { if !$0 { model.deleting = nil } }),
            presenting: model.deleting
        ) { profile in
            Button("Move to Trash", role: .destructive) { Task { await model.delete(profile.name) } }
            Button("Cancel", role: .cancel) {}
        } message: { profile in
            Text("""
            These folders will be moved to the Trash (you can put them back from there):
            \([profile.configDir, profile.dataDir].map(\.path).filter { FileManager.default.fileExists(atPath: $0) }.joined(separator: "\n"))

            The “\(profile.name)” command will be removed from ~/.zshrc. Close any terminal still using this profile first.
            """)
        }
        .alert(
            "Adopt existing profiles?",
            isPresented: $model.showAdoptPrompt
        ) {
            Button("Adopt") { Task { await model.adopt() } }
            Button("Not Now", role: .cancel) {}
        } message: {
            Text("""
            ~/.zshrc defines these profile commands outside Profilify: \(model.adoptable.joined(separator: ", ")).

            Adopting moves them into one managed block (duplicates are merged). Nothing else in ~/.zshrc changes, and a backup is saved first.
            """)
        }
    }
}

// MARK: Header

private struct HeaderBar: View {
    @Environment(AppModel.self) private var model
    @FocusState private var searchFocused: Bool

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 16) {
            Text("Profilify")
                .font(.system(size: 15, weight: .bold))
                .accessibilityAddTraits(.isHeader)
            FilterControl()
            Spacer(minLength: 8)
            SearchField(prompt: "Search profiles", text: $model.search, hint: "⌘K", focus: $searchFocused)
                .frame(maxWidth: 260)
                .onKeyPress(.escape) {
                    guard !model.search.isEmpty else { return .ignored }
                    model.search = ""
                    return .handled
                }
            Button { Task { await model.refresh() } } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 32, height: 32)
                    .rotationEffect(.degrees(model.isRefreshing ? 180 : 0))
                    .animation(.easeInOut(duration: 0.4), value: model.isRefreshing)
            }
            .buttonStyle(FlatButtonStyle(kind: .fill, height: 32, fullWidth: false))
            .disabled(model.isRefreshing)
            .help("Reload profiles and running shells (⌘R)")
            .accessibilityLabel("Refresh")
            Button { model.showCreate = true } label: {
                Label("New", systemImage: "plus").labelStyle(.titleAndIcon)
            }
            .buttonStyle(FlatButtonStyle(kind: .accent, height: 32, fullWidth: false))
            .help("New profile (⌘N)")
            .accessibilityLabel("New profile")
        }
        // Room for the window's traffic lights, which sit over the hidden title bar.
        .padding(.leading, 84)
        .padding(.trailing, 20)
        .frame(height: 60)
        .background(Palette.bar)
        .background(WindowDragArea())
        .onChange(of: model.searchFocusRequest) { searchFocused = true }
    }
}

/// Lets the header background drag the window, as a title bar would.
private struct WindowDragArea: View {
    var body: some View {
        if #available(macOS 15.0, *) {
            Color.clear.contentShape(Rectangle()).gesture(WindowDragGesture())
        } else {
            Color.clear
        }
    }
}

private struct FilterControl: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 0) {
            segment("All \(model.profiles.count)", .all)
            segment("Running \(model.runningCount)", .running)
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.fill))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Filter")
    }

    private func segment(_ title: String, _ value: AppModel.Filter) -> some View {
        let on = model.filter == value
        return Button { model.filter = value } label: {
            Text(title)
                .font(.system(size: 13, weight: on ? .semibold : .regular))
                .foregroundStyle(on ? Palette.text : Palette.secondary)
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(on ? Palette.segmentOn : .clear)
                        .shadow(color: .black.opacity(on ? 0.12 : 0), radius: 1, y: 0.5)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: Grid and empty states

private struct MainArea: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let error = model.loadError {
            ContentUnavailableView {
                Label("Can't Read ~/.zshrc", systemImage: "exclamationmark.triangle")
            } description: {
                Text(error)
            } actions: {
                Button("Retry") { Task { await model.refresh() } }
                    .buttonStyle(FlatButtonStyle(kind: .accent, fullWidth: false))
            }
        } else if model.profiles.isEmpty {
            if model.isRefreshing {
                ProgressView("Loading profiles…").controlSize(.small)
            } else {
                ContentUnavailableView {
                    Label("No Profiles Yet", systemImage: "terminal")
                } description: {
                    Text("A profile is a shell command with its own Claude, Codex and tool settings.")
                } actions: {
                    Button("New Profile…") { model.showCreate = true }
                        .buttonStyle(FlatButtonStyle(kind: .accent, fullWidth: false))
                    if !model.adoptable.isEmpty {
                        Button("Adopt Existing Profiles…") { model.showAdoptPrompt = true }
                            .buttonStyle(FlatButtonStyle(kind: .fill, fullWidth: false))
                    }
                }
            }
        } else if model.visibleProfiles.isEmpty {
            let searching = !model.search.trimmingCharacters(in: .whitespaces).isEmpty
            ContentUnavailableView {
                Label(searching ? "No Results for “\(model.search)”" : "No Running Profiles",
                      systemImage: searching ? "magnifyingglass" : "moon.zzz")
            } description: {
                Text(searching ? "Check the spelling or clear the search." : "Profiles with an open shell show up here.")
            } actions: {
                Button(searching ? "Clear Search" : "Show All") {
                    model.search = ""
                    model.filter = .all
                }
                .buttonStyle(FlatButtonStyle(kind: .fill, fullWidth: false))
            }
        } else {
            ProfileGrid()
        }
    }
}

private struct ProfileGrid: View {
    @Environment(AppModel.self) private var model
    @FocusState private var gridFocused: Bool

    private let columns = [GridItem(.adaptive(minimum: 300), spacing: 16, alignment: .top)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if !model.adoptable.isEmpty { AdoptBanner() }
                LazyVGrid(columns: columns, alignment: .leading, spacing: 16) {
                    ForEach(model.visibleProfiles) { profile in
                        ProfileTile(profile: profile)
                    }
                    NewProfileTile()
                }
            }
            .padding(24)
        }
        .focusable()
        .focusEffectDisabled()
        .focused($gridFocused)
        .onKeyPress(keys: [.leftArrow, .upArrow]) { _ in move(-1) }
        .onKeyPress(keys: [.rightArrow, .downArrow]) { _ in move(1) }
        .onKeyPress(.return) {
            guard let profile = model.selectedProfile, model.lockReason(profile) == nil, profile.configExists else {
                return .ignored
            }
            model.renaming = profile
            return .handled
        }
        .onDeleteCommand {
            if let profile = model.selectedProfile, model.lockReason(profile) == nil, profile.configExists {
                model.deleting = profile
            } else {
                NSSound.beep()
            }
        }
    }

    private func move(_ step: Int) -> KeyPress.Result {
        let list = model.visibleProfiles
        guard !list.isEmpty else { return .ignored }
        let current = list.firstIndex { $0.name == model.selection } ?? (step > 0 ? -1 : list.count)
        let next = min(max(current + step, 0), list.count - 1)
        model.selection = list[next].name
        return .handled
    }
}

private struct AdoptBanner: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "tray.and.arrow.down").foregroundStyle(Palette.accent).accessibilityHidden(true)
            Text("~/.zshrc has \(model.adoptable.count) profile command\(model.adoptable.count == 1 ? "" : "s") Profilify doesn't manage yet: \(model.adoptable.joined(separator: ", ")).")
                .font(.system(size: 12))
                .foregroundStyle(Palette.secondary)
            Spacer()
            Button("Adopt…") { model.showAdoptPrompt = true }
                .buttonStyle(FlatButtonStyle(kind: .fill, height: 28, fullWidth: false))
                .help("Move profile commands already in ~/.zshrc into Profilify's managed block")
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.tile))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.tileBorder, lineWidth: 1))
    }
}

// MARK: Tiles

struct ProfileTile: View {
    @Environment(AppModel.self) private var model
    let profile: Profile

    private var selected: Bool { model.selection == profile.name }
    private var details: ProfileDetails? { model.details[profile.name] }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                ProfileIconView(appearance: model.appearance(for: profile.name), size: 52)
                VStack(alignment: .leading, spacing: 2) {
                    Text(profile.name)
                        .font(.system(size: 17, weight: .bold))
                        .lineLimit(1)
                    Text(model.displayPath(profile.configDir))
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(Palette.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                StatusBadge(profile: profile)
            }
            HStack(spacing: 6) {
                if profile.configExists {
                    Chip(text: chipText("Claude", details?.claudeLoggedIn), positive: details?.claudeLoggedIn == true)
                    Chip(text: chipText("Codex", details?.codexLoggedIn), positive: details?.codexLoggedIn == true)
                }
                if profile.configExists || profile.dataExists {
                    Chip(text: details.map { formatBytes($0.diskBytes) } ?? "Calculating…")
                }
            }
            if profile.configExists {
                HStack(spacing: 6) {
                    Button("Open shell") {
                        model.selection = profile.name
                        model.openShell(profile)
                    }
                    .buttonStyle(FlatButtonStyle(kind: selected ? .primary : .outline, height: 36, radius: 9))
                    .help(model.isRunning(profile.name) == true ? "Open another shell for \(profile.name)" : "Open \(profile.name) in a new terminal window")
                    Menu {
                        ForEach(TerminalApp.installed) { app in
                            Button(app.title) {
                                model.selection = profile.name
                                model.openShell(profile, in: app)
                            }
                        }
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 12, weight: .semibold))
                            .frame(width: 36, height: 36)
                            .contentShape(Rectangle())
                    }
                    .menuStyle(.button)
                    .menuIndicator(.hidden)
                    .buttonStyle(FlatButtonStyle(kind: selected ? .primary : .outline, height: 36, radius: 9, fullWidth: false))
                    .fixedSize()
                    .help("Open in another terminal, just this once")
                    .accessibilityLabel("Open \(profile.name) in")
                }
            } else {
                Button("Remove from List") { Task { await model.removeFromList(profile.name) } }
                    .buttonStyle(FlatButtonStyle(kind: .outline, height: 36, radius: 9))
                    .disabled(model.isWorking)
                    .help("Remove the “\(profile.name)” command from ~/.zshrc. No folders are touched.")
            }
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Palette.tile))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(selected ? Palette.accent : Palette.tileBorder, lineWidth: selected ? 2 : 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onTapGesture { model.selection = profile.name }
        .contextMenu { ProfileContextMenu(profile: profile) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilitySummary)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .accessibilityAction(named: "Select") { model.selection = profile.name }
    }

    private func chipText(_ tool: String, _ value: Bool?) -> String {
        switch value {
        case .some(true): return "\(tool) ✓"
        case .some(false): return "\(tool) –"
        case .none: return "\(tool) …"
        }
    }

    private var accessibilitySummary: String {
        var parts = [profile.name]
        if !profile.configExists {
            parts.append("folder missing")
        } else {
            switch model.isRunning(profile.name) {
            case .some(true): parts.append("running")
            case .some(false): parts.append("idle")
            case .none: parts.append("shell state unknown")
            }
            if let details {
                parts.append(details.claudeLoggedIn ? "Claude signed in" : "Claude not signed in")
                parts.append(details.codexLoggedIn ? "Codex signed in" : "Codex not signed in")
                parts.append(formatBytes(details.diskBytes))
            }
        }
        return parts.joined(separator: ", ")
    }
}

private struct StatusBadge: View {
    @Environment(AppModel.self) private var model
    let profile: Profile

    var body: some View {
        Group {
            if !profile.configExists {
                Label("Folder missing", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Palette.warning)
            } else {
                switch model.isRunning(profile.name) {
                case .some(true):
                    HStack(spacing: 6) {
                        Circle().fill(Palette.green).frame(width: 8, height: 8)
                        Text("Running")
                    }
                    .foregroundStyle(Palette.greenText)
                case .some(false):
                    Text("Idle").foregroundStyle(Palette.secondary)
                case .none:
                    Text("Unknown").foregroundStyle(Palette.secondary)
                        .help("Couldn't check for running shells. Refresh to try again.")
                }
            }
        }
        .font(.system(size: 12))
        .lineLimit(1)
        .fixedSize()
    }
}

/// "Open in ▸": every installed terminal, for this one launch only (the Settings
/// default is untouched).
struct OpenInMenu: View {
    @Environment(AppModel.self) private var model
    let profile: Profile

    var body: some View {
        Menu("Open in") {
            ForEach(TerminalApp.installed) { app in
                Button(app.title) { model.openShell(profile, in: app) }
            }
        }
        .disabled(!profile.configExists)
    }
}

/// Shared by tiles and the inspector.
struct ProfileContextMenu: View {
    @Environment(AppModel.self) private var model
    let profile: Profile

    var body: some View {
        let locked = model.lockReason(profile) != nil || !profile.configExists
        Button("Open Shell") { model.openShell(profile) }
            .disabled(!profile.configExists)
        OpenInMenu(profile: profile)
        Button("Rename…") { model.renaming = profile }
            .disabled(locked)
        Button("Change Icon…") { model.changingIcon = profile }
        Divider()
        Button("Reveal in Finder") { model.reveal(profile) }
            .disabled(!profile.configExists && !profile.dataExists)
        Button("Copy Command") { model.copyCommand(profile) }
        Button("Copy Link") { model.copyLink(profile) }
            .help("Copies profilify://open/\(profile.name)")
        Button("Copy Open Command") { model.copyOpenCommand(profile) }
            .help("Copies open profilify://open/\(profile.name), for pasting into a terminal")
        Divider()
        Button("Delete…", role: .destructive) { model.deleting = profile }
            .disabled(locked)
    }
}

private struct NewProfileTile: View {
    @Environment(AppModel.self) private var model
    @State private var hovering = false

    var body: some View {
        Button { model.showCreate = true } label: {
            VStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Palette.fill)
                    .frame(width: 44, height: 44)
                    .overlay {
                        Image(systemName: "plus")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(Palette.text)
                    }
                Text("New profile").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.text)
                Text("Inherit your shell, or start clean").font(.system(size: 12)).foregroundStyle(Palette.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 176)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(hovering ? Palette.fill.opacity(0.5) : .clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Palette.dashed, style: StrokeStyle(lineWidth: 2, dash: [6, 5]))
            )
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel("New profile")
        .accessibilityHint("Inherit your shell, or start clean")
    }
}
