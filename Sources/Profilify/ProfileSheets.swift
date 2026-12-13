import ProfilesCore
import SwiftUI

struct CreateProfileSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @AppStorage(SettingsKey.defaultTemplate) private var defaultTemplate = ProfileTemplate.inherit.rawValue
    @State private var name = ""
    @State private var template: ProfileTemplate = .inherit
    /// nil until the user picks an icon or colour; until then it follows the name.
    @State private var chosenLook: ProfileAppearance?
    @State private var error: String?
    @State private var working = false

    private var look: ProfileAppearance { chosenLook ?? .automatic(for: name.isEmpty ? "new" : name) }

    var body: some View {
        NameSheet(
            title: "New Profile",
            subtitle: "A shell command with its own Claude, Codex and tool settings.",
            actionTitle: "Create",
            look: look,
            name: $name,
            existing: model.profiles.map(\.name),
            error: error,
            working: working,
            onCancel: { dismiss() },
            onSubmit: submit
        ) {
            SheetSection("Template") {
                HStack(spacing: 8) {
                    ForEach(ProfileTemplate.allCases) { option in
                        TemplateCard(template: option, selected: template == option) { template = option }
                    }
                }
                // Equal-height cards. Fine in a sheet; never use this inside a List's safeAreaInset
                // (that blanked the whole window on macOS 27).
                .fixedSize(horizontal: false, vertical: true)
            }
            SheetSection("Icon") {
                IconPicker(look: Binding(get: { look }, set: { chosenLook = $0 }))
            }
        }
        .onAppear { template = ProfileTemplate(rawValue: defaultTemplate) ?? .inherit }
    }

    private func submit() {
        working = true
        error = nil
        Task {
            do {
                try await model.create(name: name, template: template, appearance: chosenLook)
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
            working = false
        }
    }
}

struct RenameProfileSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let profile: Profile
    @State private var name = ""
    @State private var error: String?
    @State private var working = false

    var body: some View {
        NameSheet(
            title: "Rename “\(profile.name)”",
            subtitle: "The icon and colour move with the profile.",
            actionTitle: "Rename",
            look: model.appearance(for: profile.name),
            name: $name,
            existing: model.profiles.map(\.name).filter { $0 != profile.name },
            error: error,
            working: working,
            onCancel: { dismiss() },
            onSubmit: submit
        ) {
            Text("Moves ~/.config/\(profile.name) and ~/.local/share/\(profile.name), and updates the paths inside the profile's config files. Close any terminal still using this profile first.")
                .font(.system(size: 12))
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { name = profile.name }
    }

    private func submit() {
        guard name != profile.name else { dismiss(); return }
        working = true
        error = nil
        Task {
            do {
                try await model.rename(profile.name, to: name)
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
            working = false
        }
    }
}

struct ChangeIconSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let profile: Profile
    @State private var look = ProfileAppearance.automatic(for: "")

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SheetHeader(title: "Change Icon", subtitle: "Shown for “\(profile.name)” in the window and the menu bar.", look: look)
            IconPicker(look: $look)
            HStack {
                Button("Use Automatic") { look = .automatic(for: profile.name) }
                    .buttonStyle(FlatButtonStyle(kind: .fill, height: 30, fullWidth: false))
                    .disabled(look == .automatic(for: profile.name))
                    .help("Go back to the icon and colour picked from the name")
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(FlatButtonStyle(kind: .fill, height: 30, fullWidth: false))
                Button("Save") {
                    model.setAppearance(look, for: profile.name)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(FlatButtonStyle(kind: .accent, height: 30, fullWidth: false))
            }
        }
        .padding(22)
        .frame(width: 460)
        .background(Palette.bar)
        .foregroundStyle(Palette.text)
        .onAppear { look = model.appearance(for: profile.name) }
    }
}

// MARK: Pieces

/// Curated SF Symbols and colours (design: 8×3 symbol grid, one row of swatches).
struct IconPicker: View {
    @Binding var look: ProfileAppearance

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(42), spacing: 8), count: 8), spacing: 8) {
                ForEach(ProfileAppearance.symbols, id: \.self) { symbol in
                    let on = look.symbol == symbol
                    Button { look.symbol = symbol } label: {
                        Image(systemName: symbol)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(on ? .white : Palette.text)
                            .frame(width: 42, height: 36)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(on ? look.swiftUIColor : Palette.fill)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(symbol)
                    .accessibilityLabel("Icon \(symbol.replacingOccurrences(of: ".", with: " "))")
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            HStack(spacing: 8) {
                ForEach(ProfileAppearance.colors, id: \.self) { color in
                    let on = look.color == color
                    Button { look.color = color } label: {
                        Circle()
                            .fill(ProfileAppearance.color(for: color))
                            .frame(width: 24, height: 24)
                            .overlay(Circle().strokeBorder(.white.opacity(on ? 0.9 : 0), lineWidth: 2).padding(2))
                            .overlay(Circle().strokeBorder(on ? Palette.accent : .clear, lineWidth: 2).padding(-3))
                            .padding(3)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help(ProfileAppearance.colorName(color))
                    .accessibilityLabel("Colour \(ProfileAppearance.colorName(color))")
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
    }
}

private struct TemplateCard: View {
    let template: ProfileTemplate
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                        .foregroundStyle(selected ? Palette.accent : Palette.secondary)
                        .accessibilityHidden(true)
                    Text(template.title).font(.system(size: 13, weight: .semibold))
                }
                Text(template.summary)
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.fill.opacity(selected ? 1 : 0.5)))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(selected ? Palette.accent : .clear, lineWidth: 2)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(template.title). \(template.summary)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct SheetHeader: View {
    let title: String
    let subtitle: String
    let look: ProfileAppearance

    var body: some View {
        HStack(spacing: 14) {
            ProfileIconView(appearance: look, size: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 17, weight: .bold)).accessibilityAddTraits(.isHeader)
                Text(subtitle).font(.system(size: 12)).foregroundStyle(Palette.secondary)
            }
        }
    }
}

private struct SheetSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.secondary)
            content
        }
    }
}

/// Shared layout for the create and rename sheets: a validated name field plus extras.
private struct NameSheet<Extra: View>: View {
    let title: String
    let subtitle: String
    let actionTitle: String
    let look: ProfileAppearance
    @Binding var name: String
    let existing: [String]
    let error: String?
    let working: Bool
    let onCancel: () -> Void
    let onSubmit: () -> Void
    @ViewBuilder let extra: Extra
    @FocusState private var nameFocused: Bool

    private var problem: String? {
        if let p = NameValidator.syntaxProblem(name) { return name.isEmpty ? nil : p }
        if existing.contains(name) { return "A profile named “\(name)” already exists." }
        return nil
    }

    private var canSubmit: Bool { !working && !name.isEmpty && problem == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SheetHeader(title: title, subtitle: subtitle, look: look)
            SheetSection("Name") {
                HStack(spacing: 6) {
                    Text("$").font(.system(size: 13, design: .monospaced)).foregroundStyle(Palette.secondary)
                    TextField("Name", text: $name, prompt: Text("e.g. work").foregroundStyle(Palette.secondary))
                        .textFieldStyle(.plain)
                        .font(.system(size: 13, design: .monospaced))
                        .focused($nameFocused)
                        .onSubmit { if canSubmit { onSubmit() } }
                        .accessibilityLabel("Profile name")
                }
                .padding(.horizontal, 10)
                .frame(height: 32)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.fill))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(problem != nil ? Palette.dangerText : (nameFocused ? Palette.accent : .clear), lineWidth: 1.5)
                )
                if let message = problem ?? error {
                    Label(message, systemImage: "exclamationmark.circle")
                        .foregroundStyle(Palette.dangerText)
                        .font(.system(size: 12))
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Lowercase letters, digits, “-” and “_”; starts with a letter; up to 31 characters. Becomes a shell command.")
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            extra
            HStack {
                if working { ProgressView().controlSize(.small).accessibilityLabel("Working") }
                Spacer()
                Button("Cancel", role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(FlatButtonStyle(kind: .fill, height: 30, fullWidth: false))
                Button(actionTitle, action: onSubmit)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(FlatButtonStyle(kind: .accent, height: 30, fullWidth: false))
                    .disabled(!canSubmit)
            }
        }
        .padding(22)
        .frame(width: 460)
        .background(Palette.bar)
        .foregroundStyle(Palette.text)
        .onAppear { nameFocused = true }
    }
}
