import Foundation

/// `profilify://open/<name>[?terminal=<id>]` links that open a profile shell.
public struct ProfileLink: Equatable, Sendable {
    public static let scheme = "profilify"

    public var name: String
    /// A known terminal id from the query, or nil (use the default).
    public var terminal: String?

    public enum ParseError: Error, Equatable, LocalizedError {
        case notAProfileLink(String)
        case badName(String)
        case unknownProfile(String)

        public var errorDescription: String? {
            switch self {
            case .notAProfileLink(let url): return "“\(url)” isn't a Profilify link. Links look like profilify://open/<name>."
            case .badName(let name): return "“\(name)” isn't a valid profile name."
            case .unknownProfile(let name): return "No profile named “\(name)”."
            }
        }
    }

    public static func url(for name: String) -> URL? {
        URL(string: "\(scheme)://open/\(name)")
    }

    /// Parses and validates a link. `existing` are the managed profile names;
    /// `terminals` the terminal ids the app knows (unknown `terminal=` values are ignored).
    public static func parse(_ url: URL, existing: [String], terminals: [String]) throws -> ProfileLink {
        let text = url.absoluteString
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == scheme,
              parts.host?.lowercased() == "open",
              parts.user == nil, parts.password == nil, parts.port == nil, parts.fragment == nil
        else { throw ParseError.notAProfileLink(text) }
        // Exactly one path component: "/<name>". Decoding happens before the checks so
        // "%2F" or "%2E%2E" can't sneak in a path.
        let path = parts.path
        guard path.hasPrefix("/") else { throw ParseError.notAProfileLink(text) }
        let name = String(path.dropFirst())
        guard !name.isEmpty, !name.contains("/") else { throw ParseError.notAProfileLink(text) }
        guard NameValidator.syntaxProblem(name) == nil else { throw ParseError.badName(name) }
        guard existing.contains(name) else { throw ParseError.unknownProfile(name) }
        let requested = parts.queryItems?.last { $0.name == "terminal" }?.value?.lowercased()
        let terminal = requested.flatMap { terminals.contains($0) ? $0 : nil }
        return ProfileLink(name: name, terminal: terminal)
    }
}
