import Foundation

/// The icon and colour shown for a profile. Both are ids from the curated lists below,
/// so the UI never has to render an arbitrary symbol name or colour from disk.
public struct ProfileAppearance: Codable, Equatable, Hashable, Sendable {
    public var symbol: String
    public var color: String

    public init(symbol: String, color: String) {
        self.symbol = symbol
        self.color = color
    }

    /// SF Symbol names offered in the icon picker (all available on macOS 14).
    public static let symbols: [String] = [
        "terminal", "briefcase", "flask", "house", "hammer", "wrench.and.screwdriver",
        "gamecontroller", "graduationcap", "cpu", "server.rack", "cloud", "leaf",
        "flame", "bolt", "star", "heart", "book", "paintbrush",
        "music.note", "camera", "globe", "lock.shield", "person", "sparkles",
    ]

    /// Colour ids offered in the picker; the UI maps each id to a concrete colour.
    public static let colors: [String] = [
        "purple", "blue", "orange", "green", "red", "pink", "teal", "indigo", "brown", "graphite",
    ]

    /// The automatic appearance for a name. Uses FNV-1a (not `hashValue`, which is
    /// randomised per process) so a profile keeps the same look across launches.
    public static func automatic(for name: String) -> ProfileAppearance {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in name.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        let symbol = symbols[Int(hash % UInt64(symbols.count))]
        let color = colors[Int((hash / UInt64(symbols.count)) % UInt64(colors.count))]
        return ProfileAppearance(symbol: symbol, color: color)
    }

    /// True when both ids are in the curated lists.
    public var isValid: Bool { Self.symbols.contains(symbol) && Self.colors.contains(color) }
}

/// User-chosen appearances keyed by profile name. Profiles without an entry use
/// `ProfileAppearance.automatic(for:)`.
public struct AppearanceTable: Codable, Equatable, Sendable {
    public var version = 1
    public var profiles: [String: ProfileAppearance] = [:]

    public init(profiles: [String: ProfileAppearance] = [:]) {
        self.profiles = profiles
    }

    public func appearance(for name: String) -> ProfileAppearance {
        if let chosen = profiles[name], chosen.isValid { return chosen }
        return .automatic(for: name)
    }

    /// Stores a choice. Choosing the automatic look removes the entry, so the file
    /// only holds real customisations.
    public mutating func set(_ appearance: ProfileAppearance, for name: String) {
        profiles[name] = appearance == .automatic(for: name) ? nil : appearance
    }

    /// Carries a profile's look over to its new name. The new name keeps the old
    /// name's *effective* look, including an automatic one, so nothing visibly changes.
    public mutating func rename(_ old: String, to new: String) {
        guard old != new else { return }
        let look = appearance(for: old)
        profiles[old] = nil
        set(look, for: new)
    }

    public mutating func remove(_ name: String) {
        profiles[name] = nil
    }
}

/// Reads and writes the table at `<home>/.config/profilify/appearance.json`.
public struct AppearanceStore: Sendable {
    public let file: URL

    public init(file: URL) { self.file = file }

    public init(env: ProfilesEnvironment) {
        self.init(file: env.home.appendingPathComponent(".config/profilify/appearance.json"))
    }

    /// The stored table. A missing file is an empty table; an unreadable or corrupt one
    /// throws so the caller can report it instead of silently overwriting it.
    public func load() throws -> AppearanceTable {
        guard FileManager.default.fileExists(atPath: file.path) else { return AppearanceTable() }
        do {
            return try JSONDecoder().decode(AppearanceTable.self, from: Data(contentsOf: file))
        } catch {
            throw ProfilesError.fileOperation("Couldn't read profile icons from \(file.path): \(error.readable)")
        }
    }

    /// Writes atomically. When the current file is corrupt it is backed up first.
    public func save(_ table: AppearanceTable, backupCorrupt: Bool = false, date: Date = Date()) throws {
        let dir = file.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch {
            throw ProfilesError.fileOperation("Couldn't create \(dir.path): \(error.readable)")
        }
        if backupCorrupt {
            try SafeFile.backup(file, into: dir.appendingPathComponent("backups"), prefix: "appearance", date: date)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data: Data
        do { data = try encoder.encode(table) } catch {
            throw ProfilesError.fileOperation("Couldn't encode profile icons: \(error.readable)")
        }
        try SafeFile.write(String(decoding: data, as: UTF8.self) + "\n", to: file)
    }
}
