import Foundation

/// A parsed ~/.zshrc: the Profilify managed block plus any unmanaged profile
/// functions that could be adopted. All edits keep every other line untouched.
public struct ZshrcDocument: Equatable, Sendable {
    public static let startMarker = "# >>> Profilify (managed by Profilify.app — edit via the app) >>>"
    public static let endMarker = "# <<< Profilify <<<"

    /// An unmanaged `name() { env ZDOTDIR="$HOME/.config/name" /bin/zsh -i }` definition.
    public struct UnmanagedDefinition: Equatable, Sendable {
        public var name: String
        /// Line indexes the definition occupies.
        public var lines: ClosedRange<Int>
    }

    enum BlockLine: Equatable, Sendable {
        case profile(String)
        case other(String)
    }

    private(set) var lines: [String]
    /// Index of the start marker line and of the end marker line, when a block exists.
    private(set) var block: (start: Int, end: Int)?
    private(set) var blockLines: [BlockLine] = []
    public private(set) var unmanaged: [UnmanagedDefinition] = []

    public var hasBlock: Bool { block != nil }

    /// Profile names in the managed block, in order, without duplicates.
    public var profileNames: [String] {
        var seen = Set<String>()
        return blockLines.compactMap {
            if case .profile(let name) = $0, seen.insert(name).inserted { return name }
            return nil
        }
    }

    /// Unmanaged definitions grouped by name (a name may be defined more than once).
    public var adoptableNames: [String] {
        var seen = Set<String>()
        return unmanaged.compactMap { seen.insert($0.name).inserted ? $0.name : nil }
    }

    public init(text: String) throws {
        lines = text.components(separatedBy: "\n")
        try parse()
    }

    public var text: String { lines.joined(separator: "\n") }

    /// The managed form. The subshell keeps the caller's shell untouched; `exec -a`
    /// tags the profile shell as `zsh[name]` so `ps` can see it is running
    /// (macOS hides the environment of /bin/zsh from `ps -E`).
    public static func functionLine(_ name: String) -> String {
        "\(name)() { ( export ZDOTDIR=\"$HOME/.config/\(name)\"; exec -a \"zsh[\(name)]\" /bin/zsh -i \"$@\" ) }"
    }

    // MARK: Parsing

    private static let namePattern = "[a-z][a-z0-9_-]*"
    private static let envPattern =
        #"env\s+ZDOTDIR="\$\{?HOME\}?/\.config/(\#(namePattern))"\s+/bin/zsh\s+-i(?:\s+"\$@")?\s*;?"#
    private static let singleLine = regex(#"^\s*(\#(namePattern))\s*\(\)\s*\{\s*\#(envPattern)\s*\}\s*$"#)
    private static let taggedLine = regex(
        #"^\s*(\#(namePattern))\s*\(\)\s*\{\s*\(\s*export\s+ZDOTDIR="\$\{?HOME\}?/\.config/(\#(namePattern))"\s*;\s*"#
        + #"exec\s+-a\s+"zsh\[(\#(namePattern))\]"\s+/bin/zsh\s+-i(?:\s+"\$@")?\s*;?\s*\)\s*;?\s*\}\s*$"#
    )
    private static let openLine = regex(#"^\s*(\#(namePattern))\s*\(\)\s*\{\s*$"#)
    private static let bodyLine = regex(#"^\s*\#(envPattern)\s*$"#)
    private static let closeLine = regex(#"^\s*\}\s*$"#)

    private static func regex(_ pattern: String) -> NSRegularExpression {
        // The patterns are constants; a failure here is a programming error caught by tests.
        try! NSRegularExpression(pattern: pattern)
    }

    private static func captures(_ re: NSRegularExpression, _ line: String) -> [String]? {
        let range = NSRange(line.startIndex..., in: line)
        guard let match = re.firstMatch(in: line, range: range) else { return nil }
        return (1..<match.numberOfRanges).compactMap { i in
            Range(match.range(at: i), in: line).map { String(line[$0]) }
        }
    }

    /// Returns the profile name if `line` is a single-line profile function.
    /// Accepts the current tagged form and the older `env ZDOTDIR=… /bin/zsh -i` form.
    /// Old lines are rewritten in the tagged form the next time the block is written.
    static func singleLineProfile(_ line: String) -> String? {
        if let c = captures(taggedLine, line), c.count == 3, c[0] == c[1], c[1] == c[2] { return c[0] }
        if let c = captures(singleLine, line), c.count == 2, c[0] == c[1] { return c[0] }
        return nil
    }

    private mutating func parse() throws {
        let starts = lines.indices.filter { lines[$0].trimmingCharacters(in: .whitespaces).hasPrefix("# >>> Profilify") }
        let ends = lines.indices.filter { lines[$0].trimmingCharacters(in: .whitespaces) == Self.endMarker }
        if starts.count > 1 { throw ProfilesError.blockMalformed("it contains \(starts.count) start markers.") }
        if ends.count > 1 { throw ProfilesError.blockMalformed("it contains \(ends.count) end markers.") }
        switch (starts.first, ends.first) {
        case (nil, nil):
            block = nil
        case let (s?, e?) where s < e:
            block = (s, e)
            blockLines = lines[(s + 1)..<e].map { line in
                Self.singleLineProfile(line).map(BlockLine.profile) ?? .other(line)
            }
        case (_?, nil): throw ProfilesError.blockMalformed("the start marker has no matching “\(Self.endMarker)” line.")
        case (nil, _?): throw ProfilesError.blockMalformed("the end marker has no matching start marker.")
        default: throw ProfilesError.blockMalformed("the end marker comes before the start marker.")
        }

        unmanaged = []
        var i = 0
        while i < lines.count {
            if let block, (block.start...block.end).contains(i) { i = block.end + 1; continue }
            if let name = Self.singleLineProfile(lines[i]) {
                unmanaged.append(.init(name: name, lines: i...i))
            } else if i + 2 < lines.count,
                      let open = Self.captures(Self.openLine, lines[i]),
                      let body = Self.captures(Self.bodyLine, lines[i + 1]),
                      Self.captures(Self.closeLine, lines[i + 2]) != nil,
                      open.first == body.first, let name = open.first {
                unmanaged.append(.init(name: name, lines: i...(i + 2)))
                i += 3
                continue
            }
            i += 1
        }
    }

    // MARK: Editing

    /// Moves every unmanaged definition into the managed block. Without a block,
    /// the block is placed where the first definition was.
    public mutating func adoptUnmanaged() throws {
        guard !unmanaged.isEmpty else { return }
        let names = adoptableNames
        let firstLine = unmanaged[0].lines.lowerBound
        let removed = Set(unmanaged.flatMap { Array($0.lines) })
        if var block {
            // Remove definitions (none are inside the block), shifting the block indexes.
            let before = removed.filter { $0 < block.start }.count
            lines = lines.enumerated().filter { !removed.contains($0.offset) }.map(\.element)
            block = (block.start - before, block.end - before)
            self.block = block
            for name in names where !profileNames.contains(name) { blockLines.append(.profile(name)) }
            rewriteBlockLines()
        } else {
            lines = lines.enumerated().filter { !removed.contains($0.offset) }.map(\.element)
            blockLines = names.map(BlockLine.profile)
            insertBlock(at: firstLine)
        }
        try reparse()
    }

    public mutating func addProfile(_ name: String) throws {
        guard !profileNames.contains(name) else { return }
        blockLines.append(.profile(name))
        if block == nil {
            var at = lines.count
            if lines.last == "" { at -= 1 } // keep the trailing newline after the block
            if at > 0, !lines[at - 1].trimmingCharacters(in: .whitespaces).isEmpty {
                lines.insert("", at: at)
                at += 1
            }
            insertBlock(at: at)
            if lines.last != "" { lines.append("") } // end the file with a newline
        } else {
            rewriteBlockLines()
        }
        try reparse()
    }

    public mutating func removeProfile(_ name: String) throws {
        blockLines.removeAll { $0 == .profile(name) }
        rewriteBlockLines()
        try reparse()
    }

    public mutating func renameProfile(_ old: String, to new: String) throws {
        blockLines = blockLines.map { $0 == .profile(old) ? .profile(new) : $0 }
        rewriteBlockLines()
        try reparse()
    }

    private func renderedBlockLines() -> [String] {
        blockLines.map {
            switch $0 {
            case .profile(let name): return Self.functionLine(name)
            case .other(let line): return line
            }
        }
    }

    private mutating func insertBlock(at index: Int) {
        lines.insert(contentsOf: [Self.startMarker] + renderedBlockLines() + [Self.endMarker], at: index)
        block = (index, index + blockLines.count + 1)
    }

    private mutating func rewriteBlockLines() {
        guard let block else { return }
        lines.replaceSubrange((block.start + 1)..<block.end, with: renderedBlockLines())
        self.block = (block.start, block.start + blockLines.count + 1)
    }

    private mutating func reparse() throws {
        self = try ZshrcDocument(text: text)
    }

    public static func == (a: ZshrcDocument, b: ZshrcDocument) -> Bool { a.text == b.text }
}
