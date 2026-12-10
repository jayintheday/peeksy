# Peeksy

**Mission control for your AI agents.**

Peeksy is a background macOS app that sits a small pill next to your MacBook's
notch. Its colour reflects the most urgent state across your **Claude Code,
Codex, and Antigravity** sessions. Hover to see the list; click a row to return
to its terminal tab or owning application.

<img src="assets/screenshot.png" alt="Peeksy expanded beside the notch, showing one working session" width="100%">

When you run several agents at once, it is easy to lose track of which one
finished, which is still thinking, and which has been waiting on a permission.
Peeksy keeps that visible without another window to watch.

## Requirements

- macOS 14 or later
- [Claude Code](https://claude.com/claude-code) (verified on 2.1.337),
  [Codex CLI](https://developers.openai.com/codex/cli) with lifecycle hooks
  (verified on 0.172.0 / app-server-daemon 0.174.0), and/or
  [Antigravity CLI (`agy`)](https://antigravity.google) (verified on 1.5.25)
- A Swift toolchain (Xcode or the Command Line Tools). You build it yourself;
  see [Installing](#installing).

Designed for Macs with a notch. There is a fallback for displays without one
(the pill sits at the right of an ordinary menu-bar band), but that path is
untested, as is multi-display. See [Known gaps](#known-gaps).

## Installing

Releases contain source code; build the app locally using the commands below.
The resulting app is ad-hoc signed. Rebuilding can require granting Automation
permission again; see [Signing](#signing).

See [what changed in v0.2.0](CHANGELOG.md).

```sh
git clone https://github.com/jayintheday/peeksy.git
cd peeksy
./scripts/build_app.sh --install      # → ~/Applications/Peeksy.app
open ~/Applications/Peeksy.app
```

The pill should appear next to the notch. Then do these two things once:

1. **Register your agent hooks.** Hover the pill, open the gear menu, and
   choose **Agent hooks…**. Select **Claude Code**, **Codex**, or **Antigravity**,
   review the diff, and install. Repeat for each agent you use. For Codex, then
   **open `/hooks` in Codex and review and trust the Peeksy hooks**.
   Alternatively, use the command line:

   ```sh
   scripts/install_hook.sh --agent claude-code
   scripts/install_hook.sh --agent codex        # then trust via Codex /hooks
   scripts/install_hook.sh --agent antigravity  # writes ~/.gemini/config/hooks.json
   ```

2. **Grant Automation.** Click any session row. macOS will ask for permission
   to control Terminal. That is what raises the right tab. Nothing else is
   requested.

New sessions appear as soon as the agent fires its next hook event. Sessions
already running when you launched are found by a `ps`/`lsof` scan and shown as
`waiting…` until a hook event confirms what they are doing.

### Codex

Open the gear menu → **Agent hooks…**, select **Codex**, and install the
previewed hook configuration. Existing Claude registrations are independent.
Then open **`/hooks` in Codex and review and trust the Peeksy hooks**. A
registered hook is not necessarily trusted or enabled; Peeksy does not change
Codex's trust records or override administrator policy.

The CLI equivalent, using the bundle built from this checkout:

```sh
./scripts/build_app.sh
dist/Peeksy.app/Contents/MacOS/Peeksy --install-hook --agent codex
```

To preview or uninstall:

```sh
dist/Peeksy.app/Contents/MacOS/Peeksy --install-hook --agent codex --dry-run
dist/Peeksy.app/Contents/MacOS/Peeksy --print-hook-json --agent codex
dist/Peeksy.app/Contents/MacOS/Peeksy --uninstall-hook --agent codex
```

**If a Codex session does not appear**, run
`dist/Peeksy.app/Contents/MacOS/Peeksy --doctor` and read the `trust:` line
under *Codex processes*. Then, in order:

1. **Trust the hooks.** Codex skips a registered hook until you trust it in
   `/hooks`, and reports that nowhere Peeksy can see — a session running
   untrusted hooks looks exactly like no session. The doctor reads Codex's own
   record (`[hooks.state]` in `$CODEX_HOME/config.toml`) and says which of the
   eight are trusted, disabled, or waiting for review.
2. **Restart any Codex that was already open when you installed.** Codex reads
   `hooks.json` at startup; a session older than the registration never had the
   hook and never will.
3. **Send a prompt.** A session you trusted mid-run reports from its next
   `UserPromptSubmit`; its `SessionStart` already fired untrusted, so an empty
   prompt box is not a broken hook.

Trust is recorded against the hook definition (the `hooks.json` entry), not
the script body. Upgrading Peeksy in place keeps it; changing the entry — a
different path or timeout — puts it back up for review.

Without `--agent`, installer commands retain their Claude Code behavior.
Codex configuration goes in `$CODEX_HOME/hooks.json`, defaulting to
`~/.codex/hooks.json`; the script lives at `~/.peeksy/peeksy-codex-hook.sh`.
If you use a custom `CODEX_HOME`, launch Peeksy with the same environment.
`--settings PATH` overrides the destination for an individual CLI operation.
Existing inline TOML hooks are left untouched; Codex loads both sources.

Working, permission-needed, done, interruption, and session-end events feed the
same notch list. Terminal.app rows retain exact tab focusing. Other hosts use
application activation. Codex rows use project and tool information; Peeksy
does not read Codex transcripts for titles.

An ordinary local terminal session can be discovered at launch before its
first hook. Shared app servers and remote UI clients are not seeded as if each
were one conversation. Hook-reported sessions with shared or unverified
process ownership use the existing inactivity timeout for cleanup.

Limitations: IDE/desktop hooks and exact conversation navigation have not been
verified live. Remote/cloud sessions are not a supported discovery target.
Hosted tool activity and Claude-style idle notifications are not fully covered
by Codex hooks. Permission completion is correlated by tool-call ID when
available, otherwise by full tool description; identical concurrent calls without
IDs cannot be distinguished perfectly. A `Stop` hook from another tool can
continue a turn, so completion remains an observed lifecycle signal rather
than a guarantee that the agent will never continue.

The integration is tested with native-format fixtures, real local socket
traffic, and the shipped bridge script. Local use of the Codex integration was
confirmed by the maintainer on macOS; this does not establish coverage for
every host or lifecycle scenario. Automated installer tests use temporary
configuration files. Before claiming support for another host,
verify permission approval/rejection, interruption, resume, normal exit, crash
cleanup, and click-to-focus with a trusted live session in that host.

Reference: [Codex hooks](https://learn.chatgpt.com/docs/hooks).

### Antigravity (`agy`)

Open the gear menu → **Agent hooks…**, select **Antigravity**, and install the
previewed hook configuration. Or from the command line:

```sh
./scripts/build_app.sh
dist/Peeksy.app/Contents/MacOS/Peeksy --install-hook --agent antigravity
```

To preview, print just Peeksy's block, or uninstall:

```sh
dist/Peeksy.app/Contents/MacOS/Peeksy --install-hook --agent antigravity --dry-run
dist/Peeksy.app/Contents/MacOS/Peeksy --print-hook-json --agent antigravity
dist/Peeksy.app/Contents/MacOS/Peeksy --uninstall-hook --agent antigravity
```

Antigravity uses named top-level hooks in `~/.gemini/config/hooks.json`; Peeksy
writes only its own `"peeksy"` block (leaving any other named hooks untouched)
and installs its script to `~/.peeksy/peeksy-antigravity-hook.sh`. Restart any
existing `agy` sessions to pick up the hook.

`SessionStart`, `PreInvocation`, `PostInvocation`, `PostToolUse`, and `Stop`
drive the notch states, and `USER_CANCELED` stops settle back to **idle**.
`PreToolUse` is deliberately omitted because Antigravity treats an empty `{}`
response on `PreToolUse` as a tool-call denial (and returning `"allow"` would
bypass user permission prompts). The hook always prints `{}` and exits 0.
Local terminal `agy` processes are discovered at launch and on the 15 s sweep
(excluding server subcommands like `acp`, `remote-control`, and `mic-serve`).

### Launch at login, and quitting

Peeksy has no Dock icon and no menu-bar menu. Launch-at-login, agent-hook setup,
and quitting are available through the gear icon at the right of the panel header:

- **Launch at login** is off by default. Turn it on and macOS starts Peeksy for
  you. It also appears in System Settings → General → Login Items; turning it
  off there wins.
- **Quit** stops the app. The socket is unlinked on the way out, so the hook
  drops back to its fast path and Claude Code behaves as if Peeksy had never
  been installed.

To start again: `open ~/Applications/Peeksy.app`, or turn on launch at login.

## Privacy

Everything is local. There is no network code and no telemetry.

| It reads | Why |
|---|---|
| Claude Code, Codex, and Antigravity hook payloads | over a Unix domain socket (`0600`, in a `0700` directory), not a TCP port |
| `~/.claude/projects/…/*.jsonl` | just enough of the tail to read the session's own task title (`ai-title` and `custom-title`) |
| `ps` / `lsof` | to find sessions that were already running at launch |
| Terminal, via AppleScript | only to raise the tab you clicked |

It stores its socket and optional diagnostic captures in
`~/Library/Application Support/Peeksy`, and its installed scripts in `~/.peeksy`.
Only an explicit installation writes hook configuration to
`~/.claude/settings.json`, `$CODEX_HOME/hooks.json` (default `~/.codex/hooks.json`),
or `~/.gemini/config/hooks.json`. Those files often carry
other tools' hooks, so the installer is append-only, backed up, atomic, and
preview-gated. It never rewrites what it did not add.

**The hook fails open.** It always exits 0, never prints to stdout, and its
first operation checks for the socket. When Peeksy is not running it costs zero
forks. Codex sends are synchronous with a 250 ms curl deadline to preserve
turn boundaries; its configured hook timeout is three seconds.

## Session states

| State | Colour | Means |
|---|---|---|
| **needs attention** | red | a permission prompt or an idle prompt is waiting on you |
| **stale** | orange | was working, then went quiet for 10 minutes |
| **working** | green | mid-turn: running a tool, or thinking |
| **done** | cyan | the turn finished |
| **idle** | grey | started, nothing yet |
| *unknown* | dim grey | found by the launch scan; no hook has confirmed it |

The pill shows one colour for possibly many sessions: the most urgent one
present. `stale` outranks `working`, because a session quiet for ten minutes is
likelier to want you than one mid-turn. When anything needs attention the whole
pill gets a red outline, so a small dot next to the notch is harder to miss.

Almost nothing moves. The pill's dot breathes only while something is genuinely
working, and a row's orb spins under the same rule. Both stop when the panel is
off screen or Reduce Motion is on.

## Troubleshooting

```sh
scripts/doctor.sh          # sessions, socket, hook registration, TCC state
```

**Clicking a row does nothing.** Automation permission. This bites after a
rebuild: an ad-hoc signature changes on every build, so macOS silently denies
Apple events with `-1743` and shows no prompt.

```sh
tccutil reset AppleEvents com.vijaypatel.peeksy
```

Then click a row once to get a fresh prompt.

**No sessions ever appear.** Check the hook is registered and the app is
running. `scripts/doctor.sh` answers both. The hook is silent on every failure,
so it will never tell you itself.

**You would rather edit `settings.json` by hand.**
`Peeksy --print-hook-json` prints just Peeksy's block. Merge its nine entries
into your `hooks` object. It never reads your settings file, so it still works
when that file is missing or half-broken, and it is safe to paste into a bug
report.

**You want to see what an install would change.**
`scripts/install_hook.sh --dry-run` shows a unified diff against your real file.

## Uninstalling

```sh
scripts/install_hook.sh --uninstall-hook
scripts/install_hook.sh --uninstall-hook --agent codex
scripts/install_hook.sh --uninstall-hook --agent antigravity
rm -rf ~/Applications/Peeksy.app
rm -rf ~/Library/Application\ Support/Peeksy
```

If you turned on launch at login, quit the app before deleting it, or remove it
from System Settings → General → Login Items.

## How it works

```text
Claude Code → peeksy-hook.sh             → /v1/event/claude-code → ClaudeCodeAdapter  ┐
Codex       → peeksy-codex-hook.sh       → /v1/event/codex       → CodexAdapter       ├─→ SessionRegistry
Antigravity → peeksy-antigravity-hook.sh → /v1/event/antigravity → AntigravityAdapter ┘         │
                               (private Unix socket + EventRouter)                     SessionStore → pill
```

The codebase is split hard at AppKit:

- **`Sources/PeeksyCore`** — Foundation only. The state machine, the wire
  format, the geometry maths, the hover state machine, the settings merge, the
  orb. All pure value types, all tested.
- **`Sources/Peeksy`** — AppKit and SwiftUI. Thin shells over the above.

Tests only depend on Core, which is why logic that could be wrong lives there.
Adding an agent runtime requires an `AgentAdapter`, an `AgentSource` case,
and discovery/installation wiring. Registry storage and UI/cache identities
use `Session.key` (`source:session-id`); `Session.id` remains the native ID.
Apply/reap results report qualified keys; lookups and removal accept a native
ID plus source. A mock adapter in the test suite speaks a completely
different wire format in 25 lines.

```sh
swift build && swift test
python3 scripts/test_codex_install.py
```

The app icon is generated, not committed: `assets/AppIcon.png` is the 1024×1024
source and `build_app.sh` turns it into `AppIcon.icns` whenever it is newer. To
use your own, replace the PNG. It must be 1024×1024 and already the rounded-rect
shape with transparent corners, because macOS does not mask an `.icns`.

Useful flags on the built binary:

```sh
Peeksy --doctor        # diagnostics
Peeksy --geometry      # notch rects, and the layout invariant
Peeksy --menubar       # who else is in the menu bar, and whether we fit
Peeksy --login-item    # launch-at-login status (read-only)
Peeksy --slice         # plain-window UI, for when the notch is in the way
Peeksy --orb-lab       # the orb tuning harness
```

## Known gaps

Honest ones, all reproducible:

- **Multi-display and non-notched displays are untested.**
- **Full-screen apps and auto-hiding menu bars are unverified** since the app
  stopped using a status item as its anchor.
- **Cursor and VS Code are not user-confirmed.** Zed's integrated terminal is.
  Zed's agent panel is not.
- **Claude Desktop cannot be supported.** Its agent runs with a per-conversation
  config root that has no `settings.json`, so no hook can ever fire.
- `CGWindowList` reports the panel at ~0.903 scale for the first 10–30 seconds
  after launch and then corrects itself. Pre-existing, not caused by any current
  code. It only matters because window metadata is this repo's substitute for a
  screenshot.

## Signing

The app is **ad-hoc signed** (`codesign --sign -`). That is correct for a build
you made on your own machine, and wrong for anything you download:

- Gatekeeper blocks an ad-hoc signed app that arrives from the internet.
- The signature's `cdhash` changes on **every build**, and TCC keys Automation
  permission to the `cdhash`, so a distributed update would silently break
  click-to-focus with no prompt and no error.

Proper Developer ID signing plus notarisation would fix both. It is not done
yet because it costs $99/year and nobody has asked. The Mac App Store is out of
reach for this app either way: AppleScript-driven terminal focus and process
scanning are disqualifying.

## Contributing

Issues and PRs welcome. Two things to know:

1. **Put logic in `PeeksyCore` as pure value types.** The test target only
   depends on Core.
2. **Never run `screencapture`.** Verify window geometry with
   `CGWindowListCopyWindowInfo` metadata instead. `--geometry` and `--menubar`
   print everything you need.

## Licence

MIT. See [LICENSE](LICENSE).

This project ports and adapts code from two others, both MIT, both credited
file-by-file in [NOTICE](NOTICE):

- [open-focus](https://github.com/fillsoko/open-focus) — notch geometry, the
  panel configuration, the app-bundle build script
- [thinking-orbs](https://github.com/Jakubantalik/thinking-orbs) — the session
  row orbs, ported from TypeScript/canvas to Swift/SwiftUI `Canvas`
