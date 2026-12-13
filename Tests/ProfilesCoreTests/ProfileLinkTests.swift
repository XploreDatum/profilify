import Foundation
import Testing
@testable import ProfilesCore

@Suite struct ProfileLinkTests {
    let existing = ["work", "my_profile-2"]
    let terminals = ["warp", "iterm", "wezterm", "terminal"]

    private func parse(_ s: String) throws -> ProfileLink {
        try ProfileLink.parse(URL(string: s)!, existing: existing, terminals: terminals)
    }

    @Test func parsesValidLinks() throws {
        #expect(try parse("profilify://open/work") == ProfileLink(name: "work", terminal: nil))
        #expect(try parse("PROFILIFY://OPEN/my_profile-2") == ProfileLink(name: "my_profile-2", terminal: nil))
        #expect(try parse("profilify://open/work?terminal=iterm") == ProfileLink(name: "work", terminal: "iterm"))
        #expect(try parse("profilify://open/work?terminal=Warp") == ProfileLink(name: "work", terminal: "warp"))
    }

    @Test func ignoresUnknownTerminal() throws {
        #expect(try parse("profilify://open/work?terminal=xterm").terminal == nil)
        #expect(try parse("profilify://open/work?terminal=").terminal == nil)
        #expect(try parse("profilify://open/work?other=1").terminal == nil)
    }

    @Test func rejectsUnknownProfile() {
        #expect(throws: ProfileLink.ParseError.unknownProfile("nope")) { try parse("profilify://open/nope") }
    }

    @Test(arguments: ["profilify://open/Work", "profilify://open/1x", "profilify://open/if", "profilify://open/wo%20rk", "profilify://open/..", "profilify://open/.x"])
    func rejectsBadNames(link: String) {
        #expect(throws: ProfileLink.ParseError.self) { try parse(link) }
        if let error = (try? parse(link)) { Issue.record("parsed \(error)") }
    }

    @Test(arguments: [
        "profilify://open/../x", "profilify://open/work/extra", "profilify://open/work/", "profilify://open/",
        "profilify://open", "profilify://run/work", "http://open/work", "profilify://open/%2E%2E%2Fx",
        "profilify://open/work%2Fx", "profilify://user@open/work", "profilify://open:80/work", "profilify://open/work#x",
    ])
    func rejectsMalformedLinks(link: String) {
        guard let url = URL(string: link) else { return }
        #expect(throws: ProfileLink.ParseError.self) { try ProfileLink.parse(url, existing: existing, terminals: terminals) }
    }

    @Test func buildsLink() {
        #expect(ProfileLink.url(for: "work")?.absoluteString == "profilify://open/work")
    }
}
