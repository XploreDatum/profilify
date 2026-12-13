import AppKit
import ProfilesCore
import SwiftUI

// MARK: Appearance mode

/// The app-wide light/dark choice from Settings. Applied through `NSApp.appearance`,
/// which every window follows (main window, sheets, Settings, the menu bar popover),
/// and which the dynamic palette colours below resolve against.
enum AppearanceMode: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }

    static var stored: AppearanceMode {
        AppearanceMode(rawValue: UserDefaults.standard.string(forKey: SettingsKey.appearance) ?? "") ?? .system
    }

    @MainActor static func applyStored() {
        let target = stored.nsAppearance
        if NSApp.appearance?.name != target?.name { NSApp.appearance = target }
    }
}

// MARK: Palette

extension Color {
    /// A colour that follows the effective appearance of whatever draws it.
    init(light: UInt32, dark: UInt32) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return NSColor(hex: isDark ? dark : light)
        })
    }

    init(hex: UInt32) { self.init(nsColor: NSColor(hex: hex)) }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}

/// Semantic colours. Dark values are mockup B; light values are the matching light
/// palette. Text pairs are at least 4.5:1 against the surfaces they sit on.
enum Palette {
    static let window = Color(light: 0xF5F5F7, dark: 0x161618)
    static let bar = Color(light: 0xFFFFFF, dark: 0x1C1C1E)
    static let tile = Color(light: 0xFFFFFF, dark: 0x232326)
    static let tileBorder = Color(light: 0xE5E5EA, dark: 0x232326)
    static let fill = Color(light: 0xE9E9EE, dark: 0x2C2C2E)
    static let fillHover = Color(light: 0xDEDEE4, dark: 0x3A3A3C)
    static let segmentOn = Color(light: 0xFFFFFF, dark: 0x48484A)
    static let separator = Color(light: 0xE5E5EA, dark: 0x2C2C2E)
    static let outline = Color(light: 0xC7C7CC, dark: 0x48484A)
    static let dashed = Color(light: 0xC7C7CC, dark: 0x3A3A3C)
    static let text = Color(light: 0x1D1D1F, dark: 0xF5F5F7)
    static let secondary = Color(light: 0x636366, dark: 0xAEAEB2)
    /// Selection borders, focus rings and accent text.
    static let accent = Color(light: 0x0A64D8, dark: 0x0A84FF)
    /// Fills behind white text (buttons, highlighted rows): #0A64D8 gives 5.5:1 with
    /// white, where mockup B's #0A84FF gives only 3.6:1.
    static let accentFill = Color(hex: 0x0A64D8)
    static let primaryFill = Color(light: 0x1D1D1F, dark: 0xF5F5F7)
    static let primaryText = Color(light: 0xFFFFFF, dark: 0x161618)
    static let green = Color(light: 0x1F9D3A, dark: 0x32D74B)
    static let greenText = Color(light: 0x17732F, dark: 0x7EE29A)
    static let greenChip = Color(light: 0xE3F5E8, dark: 0x1E3B26)
    static let warning = Color(light: 0x9A6700, dark: 0xFFD60A)
    static let dangerFill = Color(light: 0xFDE8E7, dark: 0x3A1D1C)
    static let dangerText = Color(light: 0xB42318, dark: 0xFF8A80)
}

extension ProfileAppearance {
    var swiftUIColor: Color { Self.color(for: color) }

    static func color(for id: String) -> Color {
        switch id {
        case "purple": return Color(hex: 0x7B4FE0)
        case "blue": return Color(hex: 0x0A6FE0)
        case "orange": return Color(hex: 0xE8890C)
        case "green": return Color(hex: 0x2E9D4F)
        case "red": return Color(hex: 0xE0453A)
        case "pink": return Color(hex: 0xD6409F)
        case "teal": return Color(hex: 0x12A594)
        case "indigo": return Color(hex: 0x5B5BD6)
        case "brown": return Color(hex: 0xA0704A)
        default: return Color(hex: 0x6E6E73)
        }
    }

    static func colorName(_ id: String) -> String { id.prefix(1).uppercased() + id.dropFirst() }
}

// MARK: Shared pieces

/// The rounded-square coloured icon used on tiles, the inspector and popover rows.
struct ProfileIconView: View {
    let appearance: ProfileAppearance
    var size: CGFloat = 52

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
            .fill(appearance.swiftUIColor)
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: appearance.symbol)
                    .font(.system(size: size * 0.46, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .accessibilityHidden(true)
    }
}

/// Small capsule used for Claude / Codex / size.
struct Chip: View {
    let text: String
    var positive = false

    var body: some View {
        Text(text)
            .font(.system(size: 12))
            .padding(.horizontal, 9)
            .padding(.vertical, 3)
            .background(Capsule().fill(positive ? Palette.greenChip : Palette.fill))
            .foregroundStyle(positive ? Palette.greenText : Palette.secondary)
    }
}

/// Flat button style with a hover state, used across the redesigned UI.
struct FlatButtonStyle: ButtonStyle {
    enum Kind { case primary, outline, fill, accent, danger }
    var kind: Kind = .fill
    var height: CGFloat = 34
    var radius: CGFloat = 8
    var fullWidth = true

    func makeBody(configuration: Configuration) -> some View {
        FlatButtonBody(configuration: configuration, kind: kind, height: height, radius: radius, fullWidth: fullWidth)
    }
}

private struct FlatButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let kind: FlatButtonStyle.Kind
    let height: CGFloat
    let radius: CGFloat
    let fullWidth: Bool
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        configuration.label
            .font(.system(size: 13, weight: kind == .fill || kind == .danger ? .regular : .semibold))
            .lineLimit(1)
            .padding(.horizontal, 12)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .frame(height: height)
            .foregroundStyle(foreground)
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(background))
            .overlay {
                if kind == .outline {
                    RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Palette.outline, lineWidth: 1)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
            .onHover { hovering = $0 }
    }

    private var foreground: Color {
        switch kind {
        case .primary: return Palette.primaryText
        case .accent: return .white
        case .danger: return Palette.dangerText
        case .outline, .fill: return Palette.text
        }
    }

    private var background: Color {
        let hot = hovering && isEnabled
        switch kind {
        case .primary: return hot ? Palette.primaryFill.opacity(0.88) : Palette.primaryFill
        case .accent: return hot ? Palette.accentFill.opacity(0.88) : Palette.accentFill
        case .danger: return hot ? Palette.dangerFill.opacity(0.8) : Palette.dangerFill
        case .fill: return hot ? Palette.fillHover : Palette.fill
        case .outline: return hot ? Palette.fill : .clear
        }
    }
}

/// A search field drawn like the mockups (filled rounded rect, magnifier, optional hint).
struct SearchField: View {
    let prompt: String
    @Binding var text: String
    var hint: String?
    var height: CGFloat = 32
    var focus: FocusState<Bool>.Binding

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Palette.secondary)
                .accessibilityHidden(true)
            TextField(prompt, text: $text, prompt: Text(prompt).foregroundStyle(Palette.secondary))
                .textFieldStyle(.plain)
                .foregroundStyle(Palette.text)
                .focused(focus)
                .accessibilityLabel("Search profiles")
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            } else if let hint {
                Text(hint)
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.secondary)
                    .padding(.horizontal, 4)
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Palette.outline, lineWidth: 1))
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: height)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.fill))
    }
}

/// Formats a byte count the way the mockups show it ("1.43 GB").
func formatBytes(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
}
