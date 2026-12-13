import AppKit
import ProfilesCore
import SwiftUI

/// Right-hand inspector of the main window (design B).
struct InspectorView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let profile = model.selectedProfile {
            ProfileInspector(profile: profile)
        } else {
            VStack(spacing: 10) {
                Image(systemName: "sidebar.right")
                    .font(.system(size: 28, weight: .light))
                    .foregroundStyle(Palette.secondary)
                    .accessibilityHidden(true)
                Text(model.profiles.isEmpty ? "No profile to show" : "Select a profile")
                    .font(.system(size: 13, weight: .semibold))
                Text("Its folders, size and actions appear here.")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct ProfileInspector: View {
    @Environment(AppModel.self) private var model
    let profile: Profile
    @State private var copied = false
    @State private var linkCopied = false

    private var details: ProfileDetails? { model.details[profile.name] }

    var body: some View {
        let lock = model.lockReason(profile)
        let locked = lock != nil || !profile.configExists
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(spacing: 10) {
                    Button { model.changingIcon = profile } label: {
                        ProfileIconView(appearance: model.appearance(for: profile.name), size: 72)
                    }
                    .buttonStyle(.plain)
                    .help("Change icon…")
                    .accessibilityLabel("Change icon for \(profile.name)")
                    Text(profile.name)
                        .font(.system(size: 20, weight: .bold))
                        .lineLimit(1)
                        .accessibilityAddTraits(.isHeader)
                    Button { copy() } label: {
                        Text(copied ? "Copied" : "$ \(profile.name)")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(copied ? Palette.greenText : Palette.text)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Palette.fill))
                    }
                    .buttonStyle(.plain)
                    .help("Copy the command “\(profile.name)”")
                    .accessibilityLabel("Copy command \(profile.name)")
                }
                .frame(maxWidth: .infinity)

                if !profile.configExists {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Folder missing", systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Palette.warning)
                        Text("The “\(profile.name)” command in ~/.zshrc points to \(model.displayPath(profile.configDir)), which no longer exists.")
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.secondary)
                        Button("Remove from List") { Task { await model.removeFromList(profile.name) } }
                            .buttonStyle(FlatButtonStyle(kind: .fill))
                            .disabled(model.isWorking)
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.fill.opacity(0.6)))
                }

                VStack(spacing: 10) {
                    InfoRow(label: "Template") { Text(profile.template.title) }
                    InfoRow(label: "Data") {
                        Text(model.displayPath(profile.dataDir) + (profile.dataExists ? "" : " (missing)"))
                            .font(.system(size: 12, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(profile.dataDir.path)
                    }
                    InfoRow(label: "Size") {
                        if let details { Text(formatBytes(details.diskBytes)) }
                        else { ProgressView().controlSize(.mini).accessibilityLabel("Calculating size") }
                    }
                    InfoRow(label: "Shell") {
                        switch model.isRunning(profile.name) {
                        case .some(true):
                            let n = model.shellCount(profile.name)
                            Text("Running · \(n) process\(n == 1 ? "" : "es")").foregroundStyle(Palette.greenText)
                        case .some(false): Text("Not running")
                        case .none: Text("Unknown").foregroundStyle(Palette.secondary)
                        }
                    }
                }
                .font(.system(size: 12))

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    Button("Reveal") { model.reveal(profile) }
                        .buttonStyle(FlatButtonStyle(kind: .fill))
                        .disabled(!profile.configExists && !profile.dataExists)
                        .help("Show the profile's folders in Finder")
                    Button("Edit .zshenv") { model.editZshenv(profile) }
                        .buttonStyle(FlatButtonStyle(kind: .fill))
                        .disabled(!profile.configExists)
                    Button("Rename") { model.renaming = profile }
                        .buttonStyle(FlatButtonStyle(kind: .fill))
                        .disabled(locked)
                    Button("Delete") { model.deleting = profile }
                        .buttonStyle(FlatButtonStyle(kind: .danger))
                        .disabled(locked)
                        .help("Move the profile's folders to the Trash")
                }

                HStack(spacing: 8) {
                    Menu {
                        ForEach(TerminalApp.installed) { app in
                            Button(app.title) { model.openShell(profile, in: app) }
                        }
                    } label: {
                        Label("Open in", systemImage: "terminal")
                    }
                    .menuStyle(.button)
                    .buttonStyle(FlatButtonStyle(kind: .fill))
                    .disabled(!profile.configExists)
                    .help("Open in a specific terminal, just this once")
                    Button { copyLink() } label: {
                        Label(linkCopied ? "Copied" : "Copy Link", systemImage: "link")
                    }
                    .buttonStyle(FlatButtonStyle(kind: .fill))
                    .help("Copies profilify://open/\(profile.name) for Raycast, Shortcuts or a browser. Right-click for the terminal version.")
                    .contextMenu {
                        Button("Copy Open Command") { model.copyOpenCommand(profile) }
                    }
                }

                if let lock, profile.configExists {
                    Label(lock, systemImage: "lock.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.secondary)
                }

                Text("Open terminals need `source ~/.zshrc` or a new tab to see changes. Profile shells opened before Profilify managed a command can't be detected as running until reopened.")
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.secondary)
                    .padding(.top, 6)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 24)
        }
        .contextMenu { ProfileContextMenu(profile: profile) }
        .onChange(of: profile.name) { copied = false; linkCopied = false }
    }

    private func copyLink() {
        model.copyLink(profile)
        linkCopied = true
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            linkCopied = false
        }
    }

    private func copy() {
        model.copyCommand(profile)
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            copied = false
        }
    }
}

private struct InfoRow<Value: View>: View {
    let label: String
    @ViewBuilder let value: Value

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label).foregroundStyle(Palette.secondary)
            Spacer(minLength: 8)
            value
        }
        .accessibilityElement(children: .combine)
    }
}
