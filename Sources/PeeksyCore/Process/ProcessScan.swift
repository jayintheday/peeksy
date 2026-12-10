import Foundation

/// Parsing for the launch-time process scan. Pure — every rule below is decided
/// against fixture text, not against whatever happens to be running.
public enum ProcessScan {

    // MARK: - ps

    /// Parse `ps -Ao pid=,ppid=,tty=,comm=`.
    ///
    /// Two rules, and both matter:
    ///
    ///  * **`basename(comm)`, not a substring of `args`.** `--doctor` used to
    ///    match "claude" anywhere in the command line and listed seventeen
    ///    Claude.app helper processes. `comm` is the executable; its basename is
    ///    the name the agent actually presents.
    ///  * **The tty must be a real `ttysNNN`.** `??` means no controlling
    ///    terminal. Claude.app embeds its own Claude Code, whose executable IS
    ///    named `claude` — seeding it would put a row on screen that no terminal
    ///    can be jumped to, competing with the real hook-driven row that arrives
    ///    a moment later with an app-activation fallback.
    ///
    /// `comm` can contain spaces (`Claude Helper (Renderer)`), so only the first
    /// three fields are split; everything after them is the command.
    ///
    /// `requireTerminal: false` relaxes the second rule ONLY — the basename rule
    /// still holds — and exists for `--doctor`. Seeding must never use it: a row
    /// with no tty and no hook behind it carries no state, which is the whole
    /// reason the rule is there. Diagnosis is the opposite job, and an agent the
    /// scan deliberately ignores is precisely the one you need to see when a row
    /// misbehaves.
    public static func parsePS(
        _ text: String,
        names: Set<String>,
        requireTerminal: Bool = true
    ) -> [DiscoveredProcess] {
        var found: [DiscoveredProcess] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let trimmed = line.drop { $0 == " " }
            let fields = trimmed.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
            guard fields.count == 4 else { continue }

            guard let pid = Int32(fields[0]) else { continue }
            let raw = String(fields[2])
            let tty = isTerminalTTY(raw) ? raw : nil
            guard tty != nil || !requireTerminal else { continue }

            let comm = String(fields[3]).trimmingCharacters(in: .whitespaces)
            guard names.contains(basename(comm)) else { continue }

            found.append(DiscoveredProcess(pid: pid, tty: tty, cwd: nil))
        }
        return found
    }

    /// `ttys003` yes; `??`, `-`, `console`, `ttyp0` no.
    ///
    /// Anchored deliberately: `TerminalFocuser` can only address a Terminal.app
    /// tab through a `ttysNNN`, so anything else is a row that cannot be clicked.
    public static func isTerminalTTY(_ raw: String) -> Bool {
        var name = raw.trimmingCharacters(in: .whitespaces)
        if name.hasPrefix("/dev/") { name = String(name.dropFirst("/dev/".count)) }
        guard name.hasPrefix("ttys") else { return false }
        let digits = name.dropFirst(4)
        return !digits.isEmpty && digits.allSatisfy(\.isNumber)
    }

    /// Last path component. `claude` and
    /// `~/Library/.../claude.app/Contents/MacOS/claude` both yield `claude`.
    static func basename(_ path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return path }
        return String(path[path.index(after: slash)...])
    }

    /// Candidates already identified by executable name. Argument inspection
    /// excludes shared servers, managed daemons, exec servers, and remote UI
    /// clients from terminal bootstrapping.
    /// It is deliberately conservative: a false exclusion waits for hook truth.
    public static func dedicatedCodexPids(_ text: String) -> Set<Int32> {
        Set(text.split(separator: "\n").compactMap { line -> Int32? in
            let fields = line.split(whereSeparator: \.isWhitespace)
            guard let first = fields.first, let pid = Int32(first), fields.count > 1,
                  !fields.dropFirst().contains(where: {
                      $0 == "app-server"
                          || $0 == "app-server-daemon"
                          || $0 == "exec-server"
                          || $0 == "remote-control"
                          || $0 == "--managed-daemon"
                          || $0 == "--remote"
                          || $0.hasPrefix("--remote=")
                  }) else { return nil }
            return pid
        })
    }

    /// Excludes non-interactive Antigravity server/daemon subcommands (`acp`,
    /// `remote-control`, `mic-serve`) from terminal bootstrapping.
    public static func dedicatedAntigravityPids(_ text: String) -> Set<Int32> {
        Set(text.split(separator: "\n").compactMap { line -> Int32? in
            let fields = line.split(whereSeparator: \.isWhitespace)
            guard let first = fields.first, let pid = Int32(first), fields.count > 1,
                  !fields.dropFirst().contains(where: {
                      $0 == "acp" || $0 == "remote-control" || $0 == "mic-serve"
                  }) else { return nil }
            return pid
        })
    }

    // MARK: - lsof

    /// Parse `lsof -a -p <csv> -d cwd -Fpn`.
    ///
    /// The `-F` field format is one field per line, tagged by its first
    /// character: `p` opens a new process record, `n` is the path. Chosen over
    /// the default columnar output because a cwd containing a space is
    /// unparseable there and extremely ordinary on a Mac.
    public static func parseLsofCwd(_ text: String) -> [Int32: String] {
        var result: [Int32: String] = [:]
        var current: Int32?
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            switch line.first {
            case "p":
                current = Int32(line.dropFirst())
            case "n":
                // First `n` per process wins: we asked for `-d cwd`, so there is
                // exactly one, but a warning line must never overwrite a path.
                if let pid = current, result[pid] == nil {
                    let path = String(line.dropFirst())
                    if path.hasPrefix("/") { result[pid] = path }
                }
            default:
                break
            }
        }
        return result
    }

    /// Fold cwds into the processes they belong to.
    public static func merge(
        _ processes: [DiscoveredProcess],
        cwds: [Int32: String]
    ) -> [DiscoveredProcess] {
        processes.map { DiscoveredProcess(pid: $0.pid, tty: $0.tty, cwd: cwds[$0.pid] ?? $0.cwd) }
    }
}
