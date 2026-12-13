import Foundation

/// Atomic, permission-preserving file writes.
public enum SafeFile {
    /// Follows a chain of symlinks to the real file (which may not exist yet).
    public static func resolveSymlinks(_ url: URL) -> URL {
        var current = url
        for _ in 0..<32 {
            guard let dest = try? FileManager.default.destinationOfSymbolicLink(atPath: current.path) else { break }
            current = dest.hasPrefix("/")
                ? URL(fileURLWithPath: dest)
                : current.deletingLastPathComponent().appendingPathComponent(dest)
            current = current.standardizedFileURL
        }
        return current
    }

    /// Writes `text` to `url` atomically: a temporary file in the same folder is
    /// renamed over the target. Symlinks are written through, permissions kept.
    public static func write(_ text: String, to url: URL, defaultPermissions: Int = 0o644) throws {
        let target = resolveSymlinks(url)
        let fm = FileManager.default
        let permissions = (try? fm.attributesOfItem(atPath: target.path)[.posixPermissions] as? Int) ?? defaultPermissions
        let temp = target.deletingLastPathComponent()
            .appendingPathComponent(".\(target.lastPathComponent).profilify-\(UUID().uuidString)")
        do {
            try Data(text.utf8).write(to: temp, options: .withoutOverwriting)
            try fm.setAttributes([.posixPermissions: permissions], ofItemAtPath: temp.path)
            guard rename(temp.path, target.path) == 0 else {
                throw ProfilesError.fileOperation("Couldn't replace \(target.path): \(String(cString: strerror(errno))).")
            }
        } catch {
            try? fm.removeItem(at: temp) // only our own temporary file
            if let e = error as? ProfilesError { throw e }
            throw ProfilesError.fileOperation("Couldn't write \(target.path): \(error.readable)")
        }
    }

    /// Copies the current ~/.zshrc (following symlinks) to the backups folder.
    /// Returns nil when there is nothing to back up.
    @discardableResult
    public static func backup(_ url: URL, into dir: URL, prefix: String, date: Date) throws -> URL? {
        let source = resolveSymlinks(url)
        let fm = FileManager.default
        guard fm.fileExists(atPath: source.path) else { return nil }
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyyMMdd-HHmmss"
            let stamp = formatter.string(from: date)
            var dest = dir.appendingPathComponent("\(prefix)-\(stamp).bak")
            var n = 2
            while fm.fileExists(atPath: dest.path) {
                dest = dir.appendingPathComponent("\(prefix)-\(stamp)-\(n).bak")
                n += 1
            }
            try fm.copyItem(at: source, to: dest)
            return dest
        } catch {
            throw ProfilesError.fileOperation("Couldn't back up \(url.path) to \(dir.path): \(error.readable)")
        }
    }
}
