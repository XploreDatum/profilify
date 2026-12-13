import Foundation
import Testing
@testable import ProfilesCore

@Suite struct ProfileAppearanceTests {
    @Test func automaticIsStableAndCurated() {
        let a = ProfileAppearance.automatic(for: "mantle")
        #expect(a == ProfileAppearance.automatic(for: "mantle"))
        #expect(a.isValid)
        // FNV-1a is fixed, so the value must never change between releases.
        #expect(a == ProfileAppearance(symbol: "gamecontroller", color: "brown"))
        #expect(ProfileAppearance.automatic(for: "").isValid)
    }

    @Test func automaticSpreadsNames() {
        let names = ["work", "sandbox", "mantle", "home", "client-a", "client-b", "x", "test_1"]
        let looks = Set(names.map(ProfileAppearance.automatic(for:)))
        #expect(looks.count >= 6)
    }

    @Test func curatedListsHaveExpectedSizes() {
        #expect(ProfileAppearance.symbols.count == 24)
        #expect(ProfileAppearance.colors.count == 10)
        #expect(Set(ProfileAppearance.symbols).count == 24)
    }

    @Test func setStoresOnlyCustomisations() {
        var table = AppearanceTable()
        table.set(.automatic(for: "work"), for: "work")
        #expect(table.profiles.isEmpty)
        let custom = ProfileAppearance(symbol: "briefcase", color: "blue")
        table.set(custom, for: "work")
        #expect(table.appearance(for: "work") == custom)
        table.set(.automatic(for: "work"), for: "work")
        #expect(table.profiles["work"] == nil)
    }

    @Test func invalidEntriesFallBackToAutomatic() {
        let table = AppearanceTable(profiles: ["work": ProfileAppearance(symbol: "not.a.symbol", color: "blue")])
        #expect(table.appearance(for: "work") == .automatic(for: "work"))
    }

    @Test func renameCarriesCustomLook() {
        let custom = ProfileAppearance(symbol: "flask", color: "orange")
        var table = AppearanceTable(profiles: ["old": custom, "other": ProfileAppearance(symbol: "star", color: "red")])
        table.rename("old", to: "new")
        #expect(table.profiles["old"] == nil)
        #expect(table.appearance(for: "new") == custom)
        #expect(table.profiles["other"] == ProfileAppearance(symbol: "star", color: "red"))
    }

    @Test func renameKeepsAutomaticLookVisible() {
        var table = AppearanceTable()
        let before = table.appearance(for: "old")
        table.rename("old", to: "new")
        #expect(table.appearance(for: "new") == before)
        table.rename("new", to: "new")
        #expect(table.appearance(for: "new") == before)
    }

    @Test func removeDropsEntry() {
        var table = AppearanceTable(profiles: ["gone": ProfileAppearance(symbol: "flask", color: "orange")])
        table.remove("gone")
        #expect(table.profiles.isEmpty)
        #expect(table.appearance(for: "gone") == .automatic(for: "gone"))
    }

    @Test func storeRoundTripsAndHandlesMissingFile() throws {
        let c = try TestHome.make("appearance")
        let store = AppearanceStore(env: c.env())
        #expect(store.file.path.hasSuffix("/home/.config/profilify/appearance.json"))
        #expect(try store.load() == AppearanceTable())
        var table = AppearanceTable()
        table.set(ProfileAppearance(symbol: "cloud", color: "teal"), for: "work")
        try store.save(table)
        #expect(try store.load() == table)
    }

    @Test func storeReportsCorruptFileAndBacksItUp() throws {
        let c = try TestHome.make("appearance-corrupt")
        let store = AppearanceStore(env: c.env())
        try c.write("{not json", ".config/profilify/appearance.json")
        #expect(throws: ProfilesError.self) { try store.load() }
        try store.save(AppearanceTable(), backupCorrupt: true, date: Date(timeIntervalSince1970: 1_800_000_000))
        let backups = try FileManager.default.contentsOfDirectory(atPath: c.home.appendingPathComponent(".config/profilify/backups").path)
        #expect(backups.count == 1)
        #expect(try store.load() == AppearanceTable())
    }
}
