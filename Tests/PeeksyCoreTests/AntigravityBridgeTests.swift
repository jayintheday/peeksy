import Dispatch
import Foundation
import Testing
@testable import PeeksyCore

/// Exercise the shipped Antigravity shell bridge through a real Unix socket.
/// Verifies it ALWAYS prints `{}` on stdout and exits 0 so Antigravity never
/// sees a malformed response or altered tool decision.
@Suite("Antigravity shell bridge")
struct AntigravityBridgeTests {
    private var script: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("hooks/peeksy-antigravity-hook.sh")
    }

    private func run(socket: URL, path: String? = nil, payload: String) throws -> (Int32, String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [script.path]
        var environment = ProcessInfo.processInfo.environment
        environment["PEEKSY_SOCK"] = socket.path
        if let path { environment["PATH"] = path }
        process.environment = environment
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = output
        try process.run()
        input.fileHandleForWriting.write(Data(payload.utf8))
        try input.fileHandleForWriting.close()
        let bytes = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: bytes, as: UTF8.self))
    }

    @Test("Missing socket emits {} and exits 0 without forking external commands")
    func absent() throws {
        let (status, output) = try run(
            socket: URL(fileURLWithPath: "/tmp/peeksy-agy-absent-\(UUID().uuidString)"),
            path: "/nonexistent",
            payload: "{}")
        #expect(status == 0)
        #expect(output == "{}")
    }

    @Test("Dedicated agy CLI and server modes deliver usable metadata and empty JSON decision", arguments: [false, true])
    func delivery(serverMode: Bool) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let ps = dir.appendingPathComponent("ps")
        let fixture = """
        #!/bin/sh
        case "$*" in
            *args=*) echo '/Users/test-user/.local/bin/agy\(serverMode ? " acp" : "")' ;;
            *'-p 7777 '*) echo '1 ttys028 /Users/test-user/.local/bin/agy' ;;
            *) echo '7777 ttys028 /bin/sh' ;;
        esac
        """
        try Data(fixture.utf8).write(to: ps)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: ps.path)

        let box = AntigravityEnvelopeBox()
        let router = EventRouter(deliver: { box.append($0) }, sessionCount: { 0 })
        let socket = URL(fileURLWithPath: "/tmp/peeksy-agy-\(UUID().uuidString).sock")
        let server = UnixSocketServer(path: socket, queue: DispatchQueue(label: "agy-test")) { router.respond(to: $0) }
        try server.start()
        defer { server.stop() }

        let (status, output) = try run(
            socket: socket,
            path: dir.path + ":/usr/bin:/bin",
            payload: #"{"conversationId":"conv-1","hookEventName":"PreToolUse","cwd":"/work/repo","toolCall":{"id":"t1","name":"run_command","args":{"CommandLine":"swift test"}}}"#)
        #expect(status == 0)
        #expect(output == "{}")

        let e = try #require(box.first)
        #expect(e.source == .antigravity)
        #expect(e.sessionID == "conv-1")
        #expect(e.pid == 7777)
        #expect(e.tty == "ttys028")
        #expect(e.dedicatedProcess == !serverMode)
        #expect(e.toolSummary == "run_command: swift test")

        var registry = SessionRegistry()
        registry.apply(e, now: e.receivedAt)
        #expect(registry["conv-1", source: .antigravity]?.state == .working)
    }
}

private final class AntigravityEnvelopeBox: @unchecked Sendable {
    private let lock = NSLock()
    private var envelopes: [HookEnvelope] = []
    func append(_ e: HookEnvelope) { lock.lock(); defer { lock.unlock() }; envelopes.append(e) }
    var first: HookEnvelope? { lock.lock(); defer { lock.unlock() }; return envelopes.first }
}
