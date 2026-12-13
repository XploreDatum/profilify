import Foundation
import Testing
@testable import ProfilesCore

@Suite struct RunningShellsTests {
    @Test func parsesPsEnvironmentOutput() {
        let output = """
          101 -zsh TERM=xterm ZDOTDIR=/Users/u/.config/mantle HOME=/Users/u
          102 claude --flag COLORTERM=truecolor ZDOTDIR=/Users/u/.config/mantle
          103 zsh ZDOTDIR=/Users/u/.config/mantle2 HOME=/Users/u
          104 vim XZDOTDIR=/Users/u/.config/work
          105 zsh ZDOTDIR=/Users/u/.config/work/ HOME=/Users/u
          106 /bin/zsh HOME=/Users/u
          107 zsh[mantle] -i
          108 zsh[mantlex] -i
          109 zsh[idle]x -i
          110 vim zsh[idle]
          111 zsh[work]
        garbage line
        """
        let result = RunningShells.parse(psOutput: output, targets: [
            .init(name: "mantle", configDir: "/Users/u/.config/mantle"),
            .init(name: "work", configDir: "/Users/u/.config/work"),
            .init(name: "idle", configDir: "/Users/u/.config/idle"),
        ])
        #expect(result["mantle"] == [101, 102, 107])
        #expect(result["work"] == [105, 111])
        #expect(result["idle"] == nil)
    }

    /// Proves `ps -E` shows the environment of the user's own (non-system) processes
    /// on this Mac. macOS hides the environment of Apple platform binaries such as
    /// /bin/zsh and /bin/sleep, so the probe is a tiny program compiled here.
    @Test func detectsARealProcessByZdotdir() throws {
        let c = try TestHome.make("ps")
        let source = c.root.appendingPathComponent("probe.c")
        let probe = c.root.appendingPathComponent("probe")
        try Data("#include <unistd.h>\nint main(void){sleep(30);return 0;}\n".utf8).write(to: source)
        let cc = try #require(ProcessRunner.run("/usr/bin/xcrun", ["cc", "-o", probe.path, source.path], timeout: 60))
        try #require(cc.status == 0)

        let dir = c.home.appendingPathComponent(".config/live").path
        let process = Process()
        process.executableURL = probe
        process.arguments = []
        process.environment = ["ZDOTDIR": dir, "HOME": c.home.path]
        try process.run()
        defer { process.terminate() }

        var found: [Int32]?
        for _ in 0..<20 where found == nil {
            found = try RunningShells.snapshot([.init(name: "probe-unused", configDir: dir)])["probe-unused"]
            if found == nil { Thread.sleep(forTimeInterval: 0.1) }
        }
        #expect(found == [process.processIdentifier])
        #expect(try RunningShells.snapshot([.init(name: "probe-unused", configDir: dir + "x")]).isEmpty)
    }

    /// An idle profile shell is found by its `zsh[name]` tag, even though macOS
    /// hides /bin/zsh's environment.
    @Test func detectsATaggedZshShell() throws {
        let c = try TestHome.make("ps-tag")
        let name = "t" + UUID().uuidString.prefix(8).lowercased()
        let dir = c.home.appendingPathComponent(".config/\(name)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        // `; :` stops zsh from exec-ing sleep in place of itself.
        process.arguments = ["-c", #"export ZDOTDIR="$1"; exec -a "zsh[$2]" /bin/zsh -i -c 'sleep 5; :'"#, "zsh", dir.path, name]
        process.environment = ["HOME": c.home.path]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        defer { process.terminate() }

        var found: [Int32]?
        for _ in 0..<30 where found == nil {
            found = try RunningShells.snapshot([.init(name: name, configDir: dir.path)])[name]
            if found == nil { Thread.sleep(forTimeInterval: 0.1) }
        }
        #expect(found == [process.processIdentifier])
        #expect(try RunningShells.snapshot([.init(name: String(name.dropLast()), configDir: "/nowhere")]).isEmpty)
    }
}
