import Foundation
import Testing
@testable import PeeksyCore

@Suite("Antigravity integration")
struct AntigravitySupportTests {
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    private func normalize(_ json: String) throws -> HookEnvelope {
        let raw = try #require(RawPayload(Data(json.utf8)))
        return try #require(AntigravityAdapter.normalize(raw, now: now))
    }

    @Test("Antigravity maps camelCase protojson fields, toolCall args, and workspacePaths fallback")
    func normalizes() throws {
        let e = try normalize("""
            {"conversationId":"conv-123","hookEventName":"PreToolUse",
             "workspacePaths":["/work/alpha","/work/beta"],
             "transcriptPath":"/Users/x/.gemini/antigravity-cli/brain/conv-123/.system_generated/logs/transcript.jsonl",
             "toolCall":{"id":"toolu_01","name":"run_command","args":{"CommandLine":"swift test"}},
             "_meta":{"pid":89180,"tty":"/dev/ttys028","dedicated_process":true}}
            """)
        #expect(e.source == .antigravity)
        #expect(e.sessionID == "conv-123")
        #expect(e.key == "antigravity:conv-123")
        #expect(e.hookEventName == "PreToolUse")
        #expect(e.cwd == "/work/alpha")
        #expect(e.transcriptPath == nil)
        #expect(e.toolName == "run_command")
        #expect(e.toolUseID == "toolu_01")
        #expect(e.toolSummary == "run_command: swift test")
        #expect(e.pid == 89180)
        #expect(e.tty == "ttys028")
        #expect(e.dedicatedProcess == true)
    }

    @Test("Explicit cwd takes precedence over workspacePaths")
    func cwdPrecedence() throws {
        let e = try normalize("""
            {"conversationId":"c1","hookEventName":"SessionStart",
             "cwd":"/work/exact","workspacePaths":["/work/fallback"]}
            """)
        #expect(e.cwd == "/work/exact")
    }

    @Test("Missing conversationId is dropped")
    func rejectsMissingID() throws {
        for json in [#"{"hookEventName":"Stop"}"#, #"{"conversationId":"  ","hookEventName":"Stop"}"#] {
            let raw = try #require(RawPayload(Data(json.utf8)))
            #expect(AntigravityAdapter.normalize(raw, now: now) == nil)
        }
    }

    @Test("Stop with USER_CANCELED maps to Interrupt so the session settles to idle")
    func userCanceledStop() throws {
        let e = try normalize("""
            {"conversationId":"c1","hookEventName":"Stop","terminationReason":"USER_CANCELED"}
            """)
        #expect(e.hookEventName == "Interrupt")
        var r = SessionRegistry()
        r.apply(e, now: now)
        #expect(r["c1", source: .antigravity]?.state == .idle)
    }

    @Test("Lifecycle transitions cover SessionStart, PreInvocation, PreToolUse, ask_question, PostToolUse, PostInvocation, Stop")
    func lifecycle() throws {
        var r = SessionRegistry()
        let start = try normalize(#"{"conversationId":"c1","hookEventName":"SessionStart","cwd":"/work/repo"}"#)
        r.apply(start, now: now)
        #expect(r["c1", source: .antigravity]?.state == .idle)

        let preInv = try normalize(#"{"conversationId":"c1","hookEventName":"PreInvocation"}"#)
        r.apply(preInv, now: now)
        #expect(r["c1", source: .antigravity]?.state == .working)

        let ask = try normalize("""
            {"conversationId":"c1","hookEventName":"PreToolUse",
             "toolCall":{"id":"q1","name":"ask_question",
                         "args":{"questions":[{"question":"Which database should we use?"}]}}}
            """)
        r.apply(ask, now: now)
        #expect(r["c1", source: .antigravity]?.state == .needsAttention)
        #expect(r["c1", source: .antigravity]?.pendingPermission?.summary == "Which database should we use?")

        let postAsk = try normalize("""
            {"conversationId":"c1","hookEventName":"PostToolUse",
             "toolCall":{"id":"q1","name":"ask_question","args":{}}}
            """)
        r.apply(postAsk, now: now)
        #expect(r["c1", source: .antigravity]?.state == .working)
        #expect(r["c1", source: .antigravity]?.pendingPermission == nil)

        let stop = try normalize("""
            {"conversationId":"c1","hookEventName":"Stop","terminationReason":"NO_TOOL_CALL","fullyIdle":true}
            """)
        r.apply(stop, now: now)
        #expect(r["c1", source: .antigravity]?.state == .done)
    }

    @Test("Dedicated agy terminal sessions survive reap; shared/IDE sessions age out via orphanTTL")
    func liveness() throws {
        var r = SessionRegistry(isPidAlive: { _ in true })
        let shared = try normalize(#"{"conversationId":"ide","hookEventName":"Stop","_meta":{"pid":201,"tty":"?","dedicated_process":false}}"#)
        let terminal = try normalize(#"{"conversationId":"cli","hookEventName":"Stop","_meta":{"pid":202,"tty":"ttys010","dedicated_process":true}}"#)
        r.apply(shared, now: now)
        r.apply(terminal, now: now)
        r.agentPidScan = AgentPidScan(pids: [201, 202], at: now.addingTimeInterval(600))
        let reaped = r.reap(now: now.addingTimeInterval(600))
        #expect(reaped.removed == ["antigravity:ide"])
        #expect(r["cli", source: .antigravity] != nil)
    }

    @Test("Rows badge Antigravity sessions and coexist cleanly with Claude Code and Codex")
    func labels() {
        let a = Session(id: "s1", source: .claudeCode, cwd: "/work/repo", updatedAt: now, createdAt: now)
        let b = Session(id: "s1", source: .antigravity, cwd: "/work/repo", updatedAt: now, createdAt: now)
        let rows = SessionRowTextBuilder.build(sessions: [a, b], taskTitle: { _ in nil }, ownerName: { _ in nil })
        #expect(rows[0].title.contains("Claude Code"))
        #expect(rows[1].title.contains("Antigravity"))
    }

    @Test("Router accepts /v1/event/antigravity and stays fail-open")
    func router() {
        let router = EventRouter(deliver: { _ in }, sessionCount: { 0 })
        #expect(AgentRegistry.adapter(forPathComponent: "antigravity")?.source == .antigravity)
        #expect(AgentRegistry.adapter(forProcessName: "agy")?.source == .antigravity)
        for body in ["{", "{}", #"{"conversationId":"c1","hookEventName":"Stop"}"#] {
            let response = router.respond(to: HTTPParse.Request(method: "POST", path: "/v1/event/antigravity", body: Data(body.utf8)))
            #expect(String(decoding: response, as: UTF8.self).hasPrefix("HTTP/1.1 204"))
        }
    }

    @Test("Process discovery excludes non-interactive agy server subcommands")
    func processDiscovery() {
        let listing = """
        10 0 ttys001 /Users/test-user/.local/bin/agy
        11 0 ttys002 /Users/test-user/.local/bin/agy
        12 0 ttys003 /Users/test-user/.local/bin/agy
        13 0 ?? /Applications/Antigravity.app/Contents/MacOS/Antigravity
        """
        let found = ProcessScan.parsePS(listing, names: AntigravityAdapter.processNames)
        #expect(found.map(\.pid) == [10, 11, 12])

        let dedicated = ProcessScan.dedicatedAntigravityPids("""
        10 /Users/test-user/.local/bin/agy
        11 /Users/test-user/.local/bin/agy acp
        12 /Users/test-user/.local/bin/agy remote-control start
        14 /Users/test-user/.local/bin/agy mic-serve
        15 /Users/test-user/.local/bin/agy --continue
        """)
        #expect(dedicated == [10, 15])
    }
}

@Suite("Antigravity hook installation")
struct AntigravityInstallTests {
    @Test("Antigravity writes to ~/.gemini/config/hooks.json with named hook format")
    func paths() {
        let home = URL(fileURLWithPath: "/Users/Test User")
        let config = AgentHookConfiguration.antigravity
        #expect(config.settingsURL(home: home, environment: [:]).path == "/Users/Test User/.gemini/config/hooks.json")
        #expect(config.scriptURL(home: home).lastPathComponent == "peeksy-antigravity-hook.sh")
        #expect(config.format == .namedHookMap(name: "peeksy"))
        #expect(config.trustRecordURL(home: home, environment: [:]) == nil)
    }

    @Test("Antigravity install and uninstall preserve foreign named hooks and mix flat + grouped events correctly")
    func roundTrip() throws {
        let config = AgentHookConfiguration.antigravity
        let original: [String: Any] = [
            "lint-checker": [
                "PostToolUse": [
                    ["matcher": "run_command", "hooks": [["type": "command", "command": "./lint.sh"]]]
                ]
            ]
        ]
        let command = "'/Users/Test User/.peeksy/peeksy-antigravity-hook.sh'"
        let plan = try SettingsMerge.install(
            into: original, command: command, events: config.events, source: .antigravity, format: config.format)
        #expect(plan.events(.added).count == 5)
        #expect(SettingsAudit.preservation(
            before: original, after: plan.merged, command: command, source: .antigravity, format: config.format).isClean)
        #expect(try SettingsMerge.install(
            into: plan.merged, command: command, events: config.events, source: .antigravity, format: config.format).isNoOp)

        let peeksy = try #require(plan.merged["peeksy"] as? [String: Any])
        // PreToolUse must NOT be registered — Antigravity denies tool calls when an observer returns {}.
        #expect(peeksy["PreToolUse"] == nil)

        // Flat lifecycle events have handler objects directly (no nested `hooks` wrapper).
        let sessionStart = try #require(peeksy["SessionStart"] as? [[String: Any]])
        #expect(sessionStart.count == 1)
        #expect(sessionStart[0]["command"] as? String == command)
        #expect(sessionStart[0]["hooks"] == nil)
        #expect(sessionStart[0]["matcher"] == nil)

        // Tool events are grouped with `matcher: "*"` and `hooks: [...]`.
        let postTool = try #require(peeksy["PostToolUse"] as? [[String: Any]])
        #expect(postTool.count == 1)
        #expect(postTool[0]["matcher"] as? String == "*")
        let inner = try #require(postTool[0]["hooks"] as? [[String: Any]])
        #expect(inner[0]["command"] as? String == command)

        let removed = try SettingsMerge.uninstall(
            from: plan.merged, command: command, events: config.events, source: .antigravity, format: config.format)
        #expect(SettingsAudit.canonical(removed.merged) == SettingsAudit.canonical(original))
    }

    @Test("HookInstaller previews, backs up, installs, probes, and uninstalls Antigravity hooks.json on disk")
    func fileInstall() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("hooks.json")
        try Data(#"{"other-hook":{"Stop":[{"type":"command","command":"./stop.sh"}]}}"#.utf8).write(to: url)

        let installer = AgentHookConfiguration.antigravity.installer(
            settings: url, command: "/tmp/peeksy-antigravity-hook.sh")
        let preview = try installer.preview()
        #expect(!preview.isNoOp)
        #expect(preview.audit.isClean)
        let backup = try #require(try installer.apply(preview))
        #expect(try String(contentsOf: backup, encoding: .utf8).contains("other-hook"))
        #expect(installer.isInstalled())

        try installer.apply(try installer.preview(.uninstall))
        #expect(!installer.isInstalled())
        let final = try #require(try SettingsIO.read(url))
        #expect(final["peeksy"] == nil)
        #expect(final["other-hook"] != nil)
    }
}
