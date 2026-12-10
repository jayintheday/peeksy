import Foundation

/// The supported install targets. Mock adapters are never installation targets.
public enum AgentHookConfiguration: String, CaseIterable, Sendable, Identifiable {
    case claudeCode = "claude-code"
    case codex
    case antigravity

    public var id: String { rawValue }

    public var source: AgentSource {
        switch self {
        case .claudeCode: return .claudeCode
        case .codex: return .codex
        case .antigravity: return .antigravity
        }
    }

    public var name: String { source.displayName }

    public var scriptName: String {
        switch self {
        case .claudeCode: return HookSpec.scriptName
        case .codex: return "peeksy-codex-hook.sh"
        case .antigravity: return "peeksy-antigravity-hook.sh"
        }
    }

    public var format: HookConfigFormat {
        switch self {
        case .claudeCode, .codex: return .hooksObject
        case .antigravity: return .namedHookMap(name: "peeksy")
        }
    }

    public var events: [HookEventSpec] {
        switch self {
        case .claudeCode:
            return HookSpec.events
        case .codex:
            return ["SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse",
                    "PermissionRequest", "Stop", "Interrupt", "SessionEnd"].map {
                HookEventSpec(event: $0, matcher: nil, timeout: 3)
            }
        case .antigravity:
            // Deliberately omits `PreToolUse`: Antigravity requires an explicit
            // allow/deny/ask decision on `PreToolUse` and denies tool calls when
            // an observer returns `{}` (while returning `"allow"` would bypass
            // user permission prompts). The five non-gating events below cover
            // session start, model invocations, tool completions, and stop.
            return [
                HookEventSpec(event: "SessionStart", matcher: nil, timeout: 3, isGrouped: false),
                HookEventSpec(event: "PreInvocation", matcher: nil, timeout: 3, isGrouped: false),
                HookEventSpec(event: "PostInvocation", matcher: nil, timeout: 3, isGrouped: false),
                HookEventSpec(event: "PostToolUse", matcher: "*", timeout: 3, isGrouped: true),
                HookEventSpec(event: "Stop", matcher: nil, timeout: 3, isGrouped: false),
            ]
        }
    }

    public var instructions: String {
        switch self {
        case .claudeCode:
            return "New Claude Code sessions pick this up automatically. Restart existing sessions, or use /hooks to reload."
        case .codex:
            return "Codex skips registered hooks until you trust them: open /hooks in Codex and trust the Peeksy hooks. A session trusted mid-run reports from its next prompt; sessions started before this install need restarting. `--doctor` shows what Codex has recorded."
        case .antigravity:
            return "Antigravity loads ~/.gemini/config/hooks.json automatically on new sessions. Restart existing agy sessions to pick up the hook."
        }
    }

    public func scriptURL(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent(".peeksy").appendingPathComponent(scriptName)
    }

    public func settingsURL(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL {
        switch self {
        case .claudeCode:
            return SupportPaths.claudeSettings(home: home)
        case .codex:
            return codexHome(home: home, environment: environment).appendingPathComponent("hooks.json")
        case .antigravity:
            return home
                .appendingPathComponent(".gemini", isDirectory: true)
                .appendingPathComponent("config", isDirectory: true)
                .appendingPathComponent("hooks.json", isDirectory: false)
        }
    }

    /// `$CODEX_HOME/config.toml` — where Codex keeps its hook trust records.
    /// Read by `--doctor` through `CodexHookTrust`; never written. `nil` for
    /// any agent but Codex.
    public func trustRecordURL(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL? {
        guard self == .codex else { return nil }
        return codexHome(home: home, environment: environment).appendingPathComponent("config.toml")
    }

    private func codexHome(home: URL, environment: [String: String]) -> URL {
        if let path = environment["CODEX_HOME"], !path.isEmpty {
            return URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        }
        return home.appendingPathComponent(".codex")
    }

    public func installer(settings: URL? = nil, command: String? = nil) -> HookInstaller {
        HookInstaller(
            settingsURL: settings ?? settingsURL(),
            command: command ?? HookSpec.shellQuoted(scriptURL().path),
            source: source,
            events: events,
            format: format
        )
    }
}
