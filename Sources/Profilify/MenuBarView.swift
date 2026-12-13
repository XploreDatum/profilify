import AppKit
import ProfilesCore
import SwiftUI

/// The menu bar popover (design C): type to filter, arrows + Return to open, ⌘1–⌘9.
struct MenuBarView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openSettings) private var openSettings
    @EnvironmentObject private var updater: AppUpdater
    @State private var query = ""
    @State private var highlighted = 0
    @FocusState private var searchFocused: Bool

    private var results: [Profile] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return model.profiles }
        // Prefix matches first, then other matches, each in list order.
        let matches = model.profiles.filter { $0.name.lowercased().contains(q) }
        return matches.filter { $0.name.lowercased().hasPrefix(q) } + matches.filter { !$0.name.lowercased().hasPrefix(q) }
    }

    var body: some View {
        let list = results
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Profiles").font(.system(size: 15, weight: .bold)).accessibilityAddTraits(.isHeader)
                Spacer()
                Button {
                    close()
                    NSApp.activate(ignoringOtherApps: true)
                    openSettings()
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 14))
                        .foregroundStyle(Palette.secondary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Settings")
                .accessibilityLabel("Settings")
            }
            .padding(.horizontal, 6)
            .padding(.top, 4)
            .padding(.bottom, 4)

            SearchField(prompt: "Type a profile name…", text: $query, height: 30, focus: $searchFocused)
                .padding(.horizontal, 2)
                .padding(.bottom, 6)
                .onKeyPress(.downArrow) { moveHighlight(1, count: list.count) }
                .onKeyPress(.upArrow) { moveHighlight(-1, count: list.count) }
                .onSubmit { open(at: highlighted, in: list) }

            if let error = model.loadError {
                message("Can't read ~/.zshrc", detail: error, systemImage: "exclamationmark.triangle")
            } else if model.profiles.isEmpty {
                message(model.isRefreshing ? "Loading…" : "No profiles yet", detail: model.isRefreshing ? nil : "Create one with New Profile…", systemImage: "terminal")
            } else if list.isEmpty {
                message("No profile matches “\(query)”", detail: nil, systemImage: "magnifyingglass")
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(Array(list.enumerated()), id: \.element.id) { index, profile in
                                MenuRow(profile: profile, index: index, highlighted: index == highlighted)
                                    .id(profile.id)
                                    .onHover { if $0 { highlighted = index } }
                                    .onTapGesture { open(at: index, in: list) }
                                    .accessibilityAddTraits(.isButton)
                                    .accessibilityAction { open(at: index, in: list) }
                                    .contextMenu {
                                        Button("Open Shell") { open(at: index, in: list) }
                                            .disabled(!profile.configExists)
                                        Menu("Open in") {
                                            ForEach(TerminalApp.installed) { app in
                                                Button(app.title) {
                                                    close()
                                                    model.openShell(profile, in: app)
                                                }
                                            }
                                        }
                                        .disabled(!profile.configExists)
                                        Divider()
                                        Button("Copy Command") { model.copyCommand(profile) }
                                        Button("Copy Link") { model.copyLink(profile) }
                                        Button("Copy Open Command") { model.copyOpenCommand(profile) }
                                            .help("Copies open profilify://open/\(profile.name), for pasting into a terminal")
                                    }
                            }
                        }
                    }
                    // An explicit height: a ScrollView with only a max height collapses inside
                    // the self-sizing popover. Rows are 48pt plus 2pt spacing; up to ~7 show.
                    .frame(height: min(CGFloat(list.count) * 50 - 2, 348))
                    .scrollBounceBehavior(.basedOnSize)
                    .onChange(of: highlighted) {
                        if list.indices.contains(highlighted) { proxy.scrollTo(list[highlighted].id) }
                    }
                }
            }

            Rectangle().fill(Palette.separator).frame(height: 1).padding(.horizontal, 4).padding(.vertical, 6)

            FooterButton(title: "New Profile…", systemImage: "plus.circle", shortcut: "⌘N") {
                close()
                model.requestNewProfile()
            }
            .keyboardShortcut("n")
            FooterButton(title: "Manage Profiles…", systemImage: "sidebar.left", shortcut: nil) {
                close()
                model.showMainWindow()
            }
            if updater.isAvailable {
                FooterButton(title: "Check for Updates…", systemImage: "arrow.triangle.2.circlepath", shortcut: nil) {
                    close()
                    updater.checkForUpdates()
                }
                .disabled(!updater.canCheckForUpdates)
            }
            FooterButton(title: "Quit Profilify", systemImage: "power", shortcut: "⌘Q") {
                NSApp.terminate(nil)
            }
            .keyboardShortcut("q")

            // ⌘1…⌘9 open the matching row directly.
            ForEach(0..<9, id: \.self) { i in
                Button("") { open(at: i, in: list) }
                    .keyboardShortcut(KeyEquivalent(Character(String(i + 1))))
                    .frame(width: 0, height: 0)
                    .opacity(0)
                    .accessibilityHidden(true)
            }
            .frame(width: 0, height: 0)
        }
        .padding(10)
        .frame(width: 360)
        .foregroundStyle(Palette.text)
        .onAppear {
            query = ""
            highlighted = 0
            searchFocused = true
            Task { await model.refresh() }
        }
        .onChange(of: query) { highlighted = 0 }
    }

    private func moveHighlight(_ step: Int, count: Int) -> KeyPress.Result {
        guard count > 0 else { return .ignored }
        highlighted = min(max(highlighted + step, 0), count - 1)
        return .handled
    }

    private func open(at index: Int, in list: [Profile]) {
        guard list.indices.contains(index) else { NSSound.beep(); return }
        let profile = list[index]
        guard profile.configExists else {
            close()
            model.selection = profile.name
            model.showMainWindow()
            return
        }
        close()
        model.openShell(profile)
    }

    private func close() { dismiss() }

    private func message(_ title: String, detail: String?, systemImage: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: systemImage).font(.system(size: 20)).foregroundStyle(Palette.secondary)
                .accessibilityHidden(true)
            Text(title).font(.system(size: 13, weight: .semibold))
            if let detail {
                Text(detail).font(.system(size: 11)).foregroundStyle(Palette.secondary).multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
    }
}

private struct MenuRow: View {
    @Environment(AppModel.self) private var model
    let profile: Profile
    let index: Int
    let highlighted: Bool

    var body: some View {
        HStack(spacing: 10) {
            ProfileIconView(appearance: model.appearance(for: profile.name), size: 32)
                .overlay(
                    RoundedRectangle(cornerRadius: 32 * 0.27, style: .continuous)
                        .strokeBorder(.white.opacity(highlighted ? 0.3 : 0), lineWidth: 1)
                )
            VStack(alignment: .leading, spacing: 1) {
                Text(profile.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                subtitle.font(.system(size: 11)).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(trailing)
                .font(.system(size: 12))
                .foregroundStyle(highlighted ? .white.opacity(0.9) : Palette.secondary)
        }
        .padding(8)
        .foregroundStyle(highlighted ? .white : Palette.text)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(highlighted ? Palette.accentFill : .clear))
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityHint("Opens a shell for \(profile.name)")
    }

    private var trailing: String {
        if highlighted { return "Open ↩" }
        return index < 9 ? "⌘\(index + 1)" : ""
    }

    @ViewBuilder private var subtitle: some View {
        let shells = model.shellCount(profile.name)
        if !profile.configExists {
            Label("Folder missing", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(highlighted ? .white : Palette.warning)
        } else if model.isRunning(profile.name) == true {
            HStack(spacing: 5) {
                Circle().fill(highlighted ? .white : Palette.green).frame(width: 6, height: 6)
                Text("Running · \(shells) shell\(shells == 1 ? "" : "s")")
            }
            .foregroundStyle(highlighted ? .white.opacity(0.9) : Palette.greenText)
        } else {
            Text(detailText).foregroundStyle(highlighted ? .white.opacity(0.9) : Palette.secondary)
        }
    }

    private var detailText: String {
        guard let details = model.details[profile.name] else { return "…" }
        var signedIn: [String] = []
        if details.claudeLoggedIn { signedIn.append("Claude ✓") }
        if details.codexLoggedIn { signedIn.append("Codex ✓") }
        let auth = signedIn.isEmpty ? "Not signed in" : signedIn.joined(separator: " · ")
        return "\(auth) · \(formatBytes(details.diskBytes))"
    }

    private var accessibilityText: String {
        var parts = [profile.name]
        if !profile.configExists { parts.append("folder missing") }
        else if model.isRunning(profile.name) == true { parts.append("running") }
        else { parts.append(detailText.replacingOccurrences(of: "✓", with: "signed in")) }
        if index < 9 { parts.append("Command \(index + 1)") }
        return parts.joined(separator: ", ")
    }
}

private struct FooterButton: View {
    let title: String
    let systemImage: String
    let shortcut: String?
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: systemImage).frame(width: 16).accessibilityHidden(true)
                Text(title)
                Spacer()
                if let shortcut {
                    Text(shortcut).font(.system(size: 12)).foregroundStyle(Palette.secondary).accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 34)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(hovering && isEnabled ? Palette.fill : .clear))
            .contentShape(Rectangle())
            .opacity(isEnabled ? 1 : 0.45)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// Status item image: the terminal symbol, plus a green dot while any profile shell runs.
enum StatusIcon {
    @MainActor static func image(running: Bool) -> NSImage {
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        let symbol = NSImage(systemSymbolName: "apple.terminal", accessibilityDescription: "Profilify")?
            .withSymbolConfiguration(config)
            ?? NSImage(systemSymbolName: "terminal", accessibilityDescription: "Profilify")!
        guard running else {
            symbol.isTemplate = true
            return symbol
        }
        let size = NSSize(width: symbol.size.width + 5, height: max(symbol.size.height, 16))
        // Drawn on demand, so labelColor resolves against the menu bar's appearance.
        let image = NSImage(size: size, flipped: false) { rect in
            let glyph = NSRect(x: 0, y: (rect.height - symbol.size.height) / 2, width: symbol.size.width, height: symbol.size.height)
            symbol.draw(in: glyph)
            NSColor.labelColor.set()
            glyph.fill(using: .sourceAtop)
            let dot = NSRect(x: rect.width - 7, y: rect.height - 7, width: 7, height: 7)
            NSColor(hex: 0x32D74B).setFill()
            NSBezierPath(ovalIn: dot).fill()
            return true
        }
        image.isTemplate = false
        image.accessibilityDescription = "Profilify, a profile shell is running"
        return image
    }
}
