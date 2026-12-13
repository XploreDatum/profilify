import Foundation

/// Runs a local executable synchronously and captures its output.
public enum ProcessRunner {
    public struct Result: Sendable {
        public var status: Int32
        public var stdout: String
        public var timedOut: Bool
    }

    /// Returns nil when the process could not be started.
    public static func run(
        _ executable: String,
        _ arguments: [String],
        environment: [String: String]? = nil,
        timeout: TimeInterval = 30
    ) -> Result? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let environment { process.environment = environment }
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice

        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do { try process.run() } catch { return nil }

        // Drain stdout concurrently so a full pipe can never block the child.
        let collected = OutputBox()
        let reader = DispatchQueue(label: "ProcessRunner.reader")
        let readDone = DispatchSemaphore(value: 0)
        reader.async {
            collected.set(out.fileHandleForReading.readDataToEndOfFile())
            readDone.signal()
        }

        var timedOut = false
        if finished.wait(timeout: .now() + timeout) == .timedOut {
            timedOut = true
            process.terminate()
            if finished.wait(timeout: .now() + 2) == .timedOut {
                kill(process.processIdentifier, SIGKILL)
                finished.wait()
            }
        }
        // Grandchildren may keep the pipe open; don't wait on them forever.
        _ = readDone.wait(timeout: .now() + 2)
        return Result(
            status: process.terminationStatus,
            stdout: String(decoding: collected.get(), as: UTF8.self),
            timedOut: timedOut
        )
    }

    private final class OutputBox: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()
        func set(_ value: Data) { lock.withLock { data = value } }
        func get() -> Data { lock.withLock { data } }
    }
}
