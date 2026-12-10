import Foundation

/// Maps a Google Antigravity (`agy` CLI / Antigravity app) lifecycle hook
/// payload onto a `HookEnvelope`.
///
/// Antigravity emits camelCase protojson payloads (`conversationId`,
/// `hookEventName`, `workspacePaths`, `toolCall: { id, name, args }`,
/// `terminationReason`, etc.). `hooks/peeksy-antigravity-hook.sh` injects
/// `_meta` with `pid`, `tty`, and `dedicated_process`.
public enum AntigravityAdapter: AgentAdapter {
    public static let source = AgentSource.antigravity
    public static let processNames: Set<String> = ["agy"]

    /// Tools whose `PreToolUse` means the agent is paused waiting on a human.
    public static let attentionTools: Set<String> = ["ask_question", "notify_user"]

    public static func normalize(_ raw: RawPayload, now: Date) -> HookEnvelope? {
        guard let sessionID = nonEmpty(raw.string("conversationId"))
            ?? nonEmpty(raw.string("session_id"))
        else { return nil }

        let rawEvent = nonEmpty(raw.string("hookEventName"))
            ?? nonEmpty(raw.string("hook_event_name"))
            ?? ""

        // Map user-cancelled Stop onto Interrupt so the session settles to
        // `.idle` rather than `.done`, matching Codex's Interrupt semantics.
        let hookEventName: String
        if rawEvent == "Stop", nonEmpty(raw.string("terminationReason")) == "USER_CANCELED" {
            hookEventName = "Interrupt"
        } else {
            hookEventName = rawEvent
        }

        let cwd = nonEmpty(raw.string("cwd")) ?? firstWorkspacePath(in: raw)

        let toolCall = raw.object("toolCall")
        let toolName = nonEmpty(RawPayload.asString(toolCall?["name"]))
            ?? nonEmpty(raw.string("tool_name"))
        let toolUseID = nonEmpty(RawPayload.asString(toolCall?["id"]))
            ?? nonEmpty(raw.string("tool_use_id"))
        let toolArgs = (toolCall?["args"] as? [String: Any]) ?? raw.object("tool_input")

        var toolSummary: String?
        var toolDetail: String?
        if let toolName {
            if attentionTools.contains(toolName), let prompt = questionPrompt(from: toolArgs) {
                let text = ToolSummary.collapse(prompt)
                toolSummary = ToolSummary.truncate(text, to: ToolSummary.maxColumns)
                toolDetail = text
            } else {
                let described = ToolSummary.describe(toolName: toolName, input: toolArgs)
                toolSummary = described.summary
                toolDetail = described.detail
            }
        }

        return HookEnvelope(
            source: source,
            sessionID: sessionID,
            hookEventName: hookEventName,
            cwd: cwd,
            // Antigravity transcripts use a step-log schema rather than Claude's
            // `ai-title` records; never feed them to Claude's title reader.
            transcriptPath: nil,
            notificationType: nil,
            toolName: toolName,
            toolSummary: toolSummary,
            toolDetail: toolDetail,
            permissionRequestID: toolUseID,
            pid: pid(from: raw.path("_meta", "pid")),
            tty: bareTTY(RawPayload.asString(raw.path("_meta", "tty"))),
            receivedAt: now,
            turnID: nil,
            toolUseID: toolUseID,
            dedicatedProcess: raw.path("_meta", "dedicated_process") as? Bool
        )
    }

    // MARK: - Local helpers

    private static func nonEmpty(_ s: String?) -> String? {
        guard let trimmed = s?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty
        else { return nil }
        return trimmed
    }

    private static func firstWorkspacePath(in raw: RawPayload) -> String? {
        guard let paths = raw.path("workspacePaths") as? [Any] else { return nil }
        for entry in paths {
            if let path = nonEmpty(RawPayload.asString(entry)) { return path }
        }
        return nil
    }

    /// Extract a human-readable prompt when `ask_question` or `notify_user` runs.
    private static func questionPrompt(from args: [String: Any]?) -> String? {
        guard let args else { return nil }
        if let message = nonEmpty(RawPayload.asString(args["Message"]))
            ?? nonEmpty(RawPayload.asString(args["message"])) {
            return message
        }
        if let questions = args["questions"] as? [Any],
           let first = questions.first as? [String: Any],
           let text = nonEmpty(RawPayload.asString(first["question"])) {
            return text
        }
        return nil
    }

    private static func pid(from any: Any?) -> Int32? {
        guard let value = RawPayload.asInt(any), value > 0, value <= Int(Int32.max) else { return nil }
        return Int32(value)
    }

    private static func bareTTY(_ raw: String?) -> String? {
        guard var t = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        if t.hasPrefix("/dev/") { t = String(t.dropFirst("/dev/".count)) }
        switch t {
        case "", "??", "?", "-": return nil
        default: return t
        }
    }
}
