import Foundation

public enum NameValidator {
    /// zsh reserved words plus builtins that match the name pattern. `whence`
    /// catches these too; the list keeps validation correct if the shell lookup fails.
    static let reserved: Set<String> = [
        "case", "coproc", "do", "done", "elif", "else", "end", "esac", "fi", "for", "foreach",
        "function", "if", "in", "nocorrect", "repeat", "select", "then", "time", "until", "while",
        "builtin", "command", "exec", "noglob", "declare", "export", "float", "integer", "local",
        "readonly", "typeset", "source", "eval", "exit", "return", "cd", "env", "zsh", "sh", "bash",
        "profilify",
    ]

    /// Checks that only need the name itself. Returns an error message, or nil if fine.
    public static func syntaxProblem(_ name: String) -> String? {
        if name.isEmpty { return "Enter a name." }
        if name.range(of: #"^[a-z][a-z0-9_-]{0,30}$"#, options: .regularExpression) == nil {
            if name.count > 31 { return "Use at most 31 characters." }
            if let first = name.first, !(first >= "a" && first <= "z") { return "Start with a lowercase letter (a–z)." }
            return "Use only lowercase letters, digits, “-” and “_”."
        }
        if reserved.contains(name) { return "“\(name)” is a reserved shell word." }
        return nil
    }

    /// Full validation for a new name. Slow (asks the shell), so call off the main thread.
    public static func validate(_ name: String, existing: [String], env: ProfilesEnvironment) throws {
        if let problem = syntaxProblem(name) { throw ProfilesError.invalidName(problem) }
        if existing.contains(name) { throw ProfilesError.nameTaken("A profile named “\(name)” already exists.") }
        let fm = FileManager.default
        for dir in [env.configDir(name), env.dataDir(name)] where fm.fileExists(atPath: dir.path) {
            throw ProfilesError.nameTaken("\(dir.path) already exists. Pick another name.")
        }
        if env.commandExists(name) {
            throw ProfilesError.nameTaken("“\(name)” is already a command in your shell. Pick another name.")
        }
    }
}
