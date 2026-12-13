import Foundation

public enum ProfileTemplate: String, CaseIterable, Identifiable, Sendable {
    case inherit
    case clean

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .inherit: return "Inherit main shell"
        case .clean: return "Clean"
        }
    }

    public var summary: String {
        switch self {
        case .inherit: return "Loads your ~/.zshrc first, then isolates npm, Claude, Codex, XDG and history."
        case .clean: return "Plain zsh with only the isolation settings and a [name] prompt."
        }
    }
}

/// What the detail pane shows as the profile's type.
public enum TemplateKind: Equatable, Sendable {
    case template(ProfileTemplate)
    case custom

    public var title: String {
        switch self {
        case .template(let t): return t.title
        case .custom: return "Custom"
        }
    }
}

public enum TemplateFiles {
    public static func header(_ name: String, _ template: ProfileTemplate) -> String {
        "# Profile: \(name) (template: \(template.rawValue)) — managed by Profilify.app"
    }

    /// Reads the template back from a generated file's first line.
    public static func kind(fromFileText text: String) -> TemplateKind {
        let first = text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        for template in ProfileTemplate.allCases where first.hasPrefix("# Profile: ")
            && first.contains("(template: \(template.rawValue))") {
            return .template(template)
        }
        return .custom
    }

    static func isolationExports(_ name: String) -> String {
        """
        export ZDOTDIR="$HOME/.config/\(name)"
        export NPM_CONFIG_PREFIX="$HOME/.local/share/\(name)/npm"
        export CLAUDE_CONFIG_DIR="$HOME/.config/\(name)/claude"
        export CODEX_HOME="$HOME/.config/\(name)/codex"
        export XDG_CONFIG_HOME="$HOME/.config/\(name)/xdg"
        export PATH="$NPM_CONFIG_PREFIX/bin:$HOME/.local/share/\(name)/bin:$PATH"
        export HISTFILE="$ZDOTDIR/.zsh_history"
        """
    }

    public static func zshenv(_ name: String, _ template: ProfileTemplate) -> String {
        switch template {
        case .inherit:
            return """
            \(header(name, template))
            # zsh skips ~/.zshenv when ZDOTDIR is set, so load it here first.
            if [[ -r "$HOME/.zshenv" ]]; then
              source "$HOME/.zshenv"
            fi

            \(isolationExports(name))

            """
        case .clean:
            return """
            \(header(name, template))
            \(isolationExports(name))

            """
        }
    }

    public static func zshrc(_ name: String, _ template: ProfileTemplate) -> String {
        switch template {
        case .inherit:
            return """
            \(header(name, template))
            # Load the main shell configuration first.
            if [[ -r "$HOME/.zshrc" ]]; then
              source "$HOME/.zshrc"
            fi

            # Re-apply the isolation so it wins over anything the main config set.
            \(isolationExports(name))
            typeset -U path PATH

            """
        case .clean:
            return """
            \(header(name, template))
            \(isolationExports(name))
            typeset -U path PATH

            PROMPT='[\(name)] %~ %# '

            """
        }
    }
}

/// The command terminals run to open a profile, tagged like the managed function.
public enum LaunchCommand {
    /// The argv[0] a profile shell runs under, e.g. `zsh[work]`.
    public static func shellTag(_ name: String) -> String { "zsh[\(name)]" }

    /// A shell command line: `export ZDOTDIR='<dir>'; exec -a 'zsh[name]' /bin/zsh -i`.
    public static func shellLine(name: String, configDir: URL) -> String {
        "export ZDOTDIR=\(shellQuote(configDir.path)); exec -a \(shellQuote(shellTag(name))) /bin/zsh -i"
    }

    public static func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
