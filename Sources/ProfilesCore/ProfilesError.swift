import Foundation

public enum ProfilesError: LocalizedError, Equatable {
    case invalidName(String)
    case nameTaken(String)
    case profileNotFound(String)
    case profileRunning(String)
    case configFolderMissing(String)
    case blockMalformed(String)
    case fileOperation(String)
    case rolledBack(operation: String, cause: String)
    case rollbackFailed(operation: String, cause: String, rollbackProblems: [String])

    public var errorDescription: String? {
        switch self {
        case .invalidName(let reason): return reason
        case .nameTaken(let reason): return reason
        case .profileNotFound(let name): return "There is no profile named “\(name)” in the Profilify block of ~/.zshrc."
        case .profileRunning(let name): return "A shell for “\(name)” is still running. Close it first, then try again."
        case .configFolderMissing(let path): return "The profile's folder is missing: \(path)"
        case .blockMalformed(let reason): return "The Profilify block in ~/.zshrc can't be read: \(reason) Fix ~/.zshrc by hand, then refresh."
        case .fileOperation(let reason): return reason
        case .rolledBack(let operation, let cause):
            return "\(operation) failed, and every change was undone.\n\n\(cause)"
        case .rollbackFailed(let operation, let cause, let problems):
            return "\(operation) failed, and some changes could not be undone. Check these by hand:\n• "
                + problems.joined(separator: "\n• ") + "\n\nOriginal error: \(cause)"
        }
    }
}

extension Error {
    /// A readable message for any error, including Cocoa file errors.
    var readable: String {
        let ns = self as NSError
        if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError, ns.domain == NSCocoaErrorDomain {
            return "\(ns.localizedDescription) (\(underlying.localizedDescription))"
        }
        return localizedDescription
    }
}
