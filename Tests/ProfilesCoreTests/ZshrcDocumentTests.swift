import Foundation
import Testing
@testable import ProfilesCore

@Suite struct ZshrcDocumentTests {
    let block = """
    export A=1
    # >>> Profilify (managed by Profilify.app — edit via the app) >>>
    mantle() { env ZDOTDIR="$HOME/.config/mantle" /bin/zsh -i "$@"; }
    work() { env ZDOTDIR="$HOME/.config/work" /bin/zsh -i "$@"; }
    # <<< Profilify <<<
    export B=2

    """

    @Test func parsesManagedBlock() throws {
        let doc = try ZshrcDocument(text: block)
        #expect(doc.hasBlock)
        #expect(doc.profileNames == ["mantle", "work"])
        #expect(doc.unmanaged.isEmpty)
        #expect(doc.text == block)
    }

    @Test func addRemoveRenameOnlyTouchTheBlock() throws {
        var doc = try ZshrcDocument(text: block)
        try doc.addProfile("play")
        try doc.renameProfile("work", to: "job")
        try doc.removeProfile("mantle")
        #expect(doc.profileNames == ["job", "play"])
        #expect(doc.text == """
        export A=1
        # >>> Profilify (managed by Profilify.app — edit via the app) >>>
        job() { ( export ZDOTDIR="$HOME/.config/job"; exec -a "zsh[job]" /bin/zsh -i "$@" ) }
        play() { ( export ZDOTDIR="$HOME/.config/play"; exec -a "zsh[play]" /bin/zsh -i "$@" ) }
        # <<< Profilify <<<
        export B=2

        """)
    }

    @Test func keepsUnknownLinesInsideTheBlock() throws {
        let text = block.replacingOccurrences(of: "work() {", with: "# a note\nwork() {")
        var doc = try ZshrcDocument(text: text)
        try doc.removeProfile("work")
        #expect(doc.text.contains("# a note\n# <<< Profilify <<<"))
    }

    @Test func appendsBlockWhenMissing() throws {
        var doc = try ZshrcDocument(text: "export A=1\n")
        try doc.addProfile("work")
        #expect(doc.text == """
        export A=1

        # >>> Profilify (managed by Profilify.app — edit via the app) >>>
        work() { ( export ZDOTDIR="$HOME/.config/work"; exec -a "zsh[work]" /bin/zsh -i "$@" ) }
        # <<< Profilify <<<

        """)
        var empty = try ZshrcDocument(text: "")
        try empty.addProfile("work")
        #expect(empty.text.hasPrefix("# >>> Profilify"))
        #expect(empty.text.hasSuffix("# <<< Profilify <<<\n"))
        var noNewline = try ZshrcDocument(text: "export A=1")
        try noNewline.addProfile("work")
        #expect(noNewline.text.hasPrefix("export A=1\n\n# >>> Profilify"))
        #expect(noNewline.text.hasSuffix("<<<\n"))
    }

    @Test(arguments: [
        "# >>> Profilify (managed by Profilify.app — edit via the app) >>>\nx\n",
        "# <<< Profilify <<<\n",
        "# <<< Profilify <<<\n# >>> Profilify (managed by Profilify.app — edit via the app) >>>\n",
        "# >>> Profilify (managed by Profilify.app — edit via the app) >>>\n# <<< Profilify <<<\n# >>> Profilify x\n# <<< Profilify <<<\n",
    ])
    func rejectsMalformedBlocks(text: String) {
        #expect(throws: ProfilesError.self) { try ZshrcDocument(text: text) }
    }

    @Test func adoptsDuplicatedMantleDefinitions() throws {
        var doc = try ZshrcDocument(text: duplicatedMantleZshrc)
        #expect(!doc.hasBlock)
        #expect(doc.unmanaged.count == 2)
        #expect(doc.adoptableNames == ["mantle"])
        try doc.adoptUnmanaged()
        #expect(doc.profileNames == ["mantle"])
        #expect(doc.unmanaged.isEmpty)
        // Block sits where the first definition was; every other line is untouched.
        #expect(doc.text == """
        # pnpm
        export PNPM_HOME='/Users/example/Library/pnpm'
        # pnpm end

        # >>> Profilify (managed by Profilify.app — edit via the app) >>>
        mantle() { ( export ZDOTDIR="$HOME/.config/mantle"; exec -a "zsh[mantle]" /bin/zsh -i "$@" ) }
        # <<< Profilify <<<


        # 0.security CLI
        export PATH='/Users/example/.0/bin':"$PATH"

        """)
    }

    @Test func adoptsIntoExistingBlock() throws {
        let text = block + """
        play() {
          env ZDOTDIR="$HOME/.config/play" /bin/zsh -i
        }
        solo() { env ZDOTDIR="$HOME/.config/solo" /bin/zsh -i; }
        mantle() {
          env ZDOTDIR="$HOME/.config/mantle" /bin/zsh -i
        }
        export C=3

        """
        var doc = try ZshrcDocument(text: text)
        #expect(doc.adoptableNames == ["play", "solo", "mantle"])
        try doc.adoptUnmanaged()
        #expect(doc.profileNames == ["mantle", "work", "play", "solo"])
        #expect(doc.text.hasSuffix("# <<< Profilify <<<\nexport B=2\nexport C=3\n"))
    }

    @Test func parsesTaggedFormAndUpgradesOldFormOnNextWrite() throws {
        // `block` uses the old managed form; it is read as-is and left alone until a write.
        var doc = try ZshrcDocument(text: block)
        #expect(doc.text == block)
        try doc.addProfile("new")
        #expect(doc.profileNames == ["mantle", "work", "new"])
        #expect(!doc.text.contains("env ZDOTDIR"))
        #expect(doc.text.contains(ZshrcDocument.functionLine("mantle")))
        #expect(doc.text.contains(#"work() { ( export ZDOTDIR="$HOME/.config/work"; exec -a "zsh[work]" /bin/zsh -i "$@" ) }"#))
        // The tagged form round-trips unchanged.
        let again = try ZshrcDocument(text: doc.text)
        #expect(again.profileNames == ["mantle", "work", "new"])
        #expect(again.text == doc.text)
    }

    @Test func rejectsMismatchedTaggedLines() throws {
        let text = """
        # >>> Profilify (managed by Profilify.app — edit via the app) >>>
        a() { ( export ZDOTDIR="$HOME/.config/a"; exec -a "zsh[b]" /bin/zsh -i "$@" ) }
        # <<< Profilify <<<

        """
        #expect(try ZshrcDocument(text: text).profileNames.isEmpty)
    }

    @Test func ignoresLookalikes() throws {
        let text = """
        other() {
          env ZDOTDIR="$HOME/.config/mantle" /bin/zsh -i
        }
        mantle() {
          echo hi
          env ZDOTDIR="$HOME/.config/mantle" /bin/zsh -i
        }
        x() { env FOO=1 /bin/zsh -i; }

        """
        let doc = try ZshrcDocument(text: text)
        #expect(doc.unmanaged.isEmpty)
    }
}
