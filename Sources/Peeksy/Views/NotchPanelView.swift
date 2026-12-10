import PeeksyCore
import AppKit
import Combine
import SwiftUI

// MARK: - Metrics

/// Row heights, pinned.
///
/// The window is a STEP FUNCTION around the animation, so the controller has to
/// know the content's height before the content has ever been laid out. Every
/// height below is therefore fixed and applied with an explicit `.frame(height:)`
/// in the view — an estimate that merely approximates the layout would leave the
/// window smaller than what it draws, and "the window is smaller than its
/// content" is the definition of tearing.
enum NotchListMetrics {
    static let headerHeight: CGFloat = 26
    static let rowHeight: CGFloat = 32
    static let rowWithDetailHeight: CGFloat = 47
    static let separatorHeight: CGFloat = 1
    static let emptyStateHeight: CGFloat = 58
    /// The empty state grows when it has to carry the install affordance — one
    /// more line of explanation and a button. Two constants rather than one
    /// generous height, because the extra space is dead the moment the hook IS
    /// installed and this panel hangs over the user's menu bar all day.
    static let emptyStateInstallHeight: CGFloat = 92
    static let tccFooterHeight: CGFloat = 78
    static let horizontalPadding: CGFloat = 10

    static func rowHeight(hasDetail: Bool) -> CGFloat {
        hasDetail ? rowWithDetailHeight : rowHeight
    }

    static func emptyStateHeight(hookInstalled: Bool) -> CGFloat {
        hookInstalled ? emptyStateHeight : emptyStateInstallHeight
    }

    /// Height the expanded list WANTS. `NotchGeometryResolver` caps it at 60% of
    /// the screen; anything beyond that scrolls.
    static func contentHeight(rows: [SliceRow], tccBlocked: Bool, hookInstalled: Bool) -> CGFloat {
        var height = headerHeight
        if rows.isEmpty {
            height += emptyStateHeight(hookInstalled: hookInstalled)
        } else {
            for row in rows { height += rowHeight(hasDetail: row.detail != nil) }
            height += CGFloat(max(0, rows.count - 1)) * separatorHeight
        }
        if tccBlocked { height += tccFooterHeight }
        return height
    }
}

// MARK: - View

/// The expanded list: header, rows, and the Automation footer.
///
/// The row MODEL is `SliceRow`, reused wholesale from M2 — the duplicate-cwd
/// `· ttysNNN` disambiguation, the "no terminal" marker, the bootstrap
/// "waiting…" rule and the symbol table are all rules that were argued about
/// once and must not be re-derived here with subtly different answers.
struct NotchPanelView: View {
    let store: SessionStore
    let width: CGFloat
    /// False when the panel is ordered out — no menu bar, because another app is
    /// full screen, the bar is hidden, or the status item overflowed. The rows
    /// only exist while `listHeight > 0`, so this is the one case where they can
    /// be alive and unwatchable, and an orb spinning into a hidden window is
    /// pure battery.
    let isVisible: Bool
    /// Collapse SYNCHRONOUSLY, then focus. Never the other way round: holding a
    /// panel open across an app activation is a fight with the window server
    /// that we lose.
    let onRowTap: (Session) -> Void
    /// Opens the approval sheet. The panel collapses first — see
    /// `NotchController`.
    let onInstallHook: () -> Void

    /// The orb's box. Two points wider than the 14pt the SF Symbol sat in, which
    /// the 32pt row absorbs — see `NotchListMetrics`, whose heights are pinned
    /// constants precisely so the window can be sized before layout happens.
    private static let orbSide: CGFloat = 16

    @State private var now = Date()
    @State private var hovered: String?
    /// Separate from `hovered`: the row highlight and the Dismiss glyph's own
    /// highlight are different questions, and the glyph sits inside the row.
    @State private var dismissHovered: String?
    @State private var installHovered = false
    /// The header's two faces. See `header` for why this may never cost height.
    @State private var showSettings = false
    @State private var settingsHovered: String?
    /// Cached deliberately. `LoginItem.status` calls into `SMAppService` every
    /// time it is read, and this `body` redraws once a second off `tick`.
    /// Refreshed when the settings face is opened and after every toggle, which
    /// are the only two moments it can have changed under us.
    @State private var loginItem = LoginItem.Status.disabled

    /// Read the same way `PillView` reads it. Not `@Environment` and not
    /// observed: a computed read during `body`, which means toggling Reduce
    /// Motion mid-session takes effect on the next redraw rather than instantly.
    /// Matching the pill's existing behaviour beats being subtly different.
    private var reduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
    /// ONE timer for the whole list. Sixty rows with a timer each is sixty
    /// run-loop sources to redraw text that changes once a second.
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if rows.isEmpty {
                emptyState
            } else {
                list
            }
            footer
        }
        .frame(width: width, alignment: .topLeading)
        .foregroundStyle(.white)
        .onReceive(tick) { now = $0 }
    }

    private var rows: [SliceRow] {
        // Reading these generations registers the dependencies that make a
        // late-resolved app name ("Claude", for the desktop app's embedded
        // agent) or a late-resolved task title repaint its row.
        _ = store.ownerNameGeneration
        _ = store.taskTitleGeneration
        return SliceRow.build(
            from: store.rows,
            ownerName: store.ownerName(forPid:),
            taskTitle: store.taskTitle(forSessionID:))
    }

    // MARK: Header

    /// Lives BELOW the band, not inside it.
    ///
    /// The band's notch x-range is inert in every phase, so any control placed
    /// there would be invisible and unclickable. Putting the header in the list
    /// container sidesteps the constraint entirely and gives it the panel's full
    /// width instead of the ~140 pt left over to the right of the pill.
    ///
    /// It also carries the app's only two controls that are not a session, and
    /// it carries them by SWAPPING its own text rather than by growing: the
    /// header already reserves `headerHeight` and already ends in a `Spacer`, so
    /// a second face here is free.
    ///
    /// Free is the whole reason it is here. `NotchListMetrics.contentHeight` is
    /// computed from STORE state before the view is ever laid out — that is what
    /// makes the window a step function around the animation — so a disclosure
    /// driven by view `@State` cannot be seen by it. A settings panel that added
    /// rows would leave the window smaller than the content it draws, which is
    /// the definition of tearing. Zero-height sidesteps the constraint instead
    /// of fighting it.
    private var header: some View {
        HStack(spacing: 6) {
            if showSettings {
                settingsFace
            } else {
                Text(headerText)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.6))
            }
            Spacer(minLength: 0)
            gearToggle
        }
        .padding(.horizontal, NotchListMetrics.horizontalPadding)
        .frame(height: NotchListMetrics.headerHeight, alignment: .leading)
    }

    private var gearToggle: some View {
        Image(systemName: showSettings ? "xmark" : "gearshape")
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(.white.opacity(settingsHovered == "gear" ? 0.85 : 0.45))
            // A 26pt-tall strip of the header, not a 10pt glyph: this is a
            // pointer target on a panel that hangs beside a physical notch.
            .frame(width: 20, height: NotchListMetrics.headerHeight)
            .contentShape(Rectangle())
            .onHover { settingsHovered = $0 ? "gear" : (settingsHovered == "gear" ? nil : settingsHovered) }
            .onTapGesture {
                if !showSettings { loginItem = LoginItem.status }
                showSettings.toggle()
            }
    }

    /// The header's second face: start with the machine, and stop.
    private var settingsFace: some View {
        HStack(spacing: 10) {
            settingsControl(
                id: "login",
                text: loginItemText,
                emphasised: loginItem == .enabled
            ) {
                loginItem = LoginItem.setEnabled(loginItem != .enabled)
            }
            settingsControl(id: "hooks", text: "Agent hooks…", emphasised: false) { onInstallHook() }
            settingsControl(id: "quit", text: "Quit", emphasised: false) {
                // No teardown to do here first. `applicationWillTerminate` stops
                // the notch, the reaper and the server — and the server unlinks
                // the socket, which is what lets the hook go back to its
                // zero-fork fast path on the very next event.
                NSApp.terminate(nil)
            }
        }
    }

    /// `requiresApproval` earns its own label. The registration DID land — the
    /// user has "Allow in the background" off — so "Launch at login" with no
    /// tick would be a lie, and re-registering would do nothing.
    private var loginItemText: String {
        switch loginItem {
        case .enabled: return "✓ Launch at login"
        case .requiresApproval: return "Allow in Settings"
        case .disabled, .unknown: return "Launch at login"
        }
    }

    private func settingsControl(
        id: String, text: String, emphasised: Bool, action: @escaping () -> Void
    ) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(
                .white.opacity(settingsHovered == id ? 0.95 : (emphasised ? 0.75 : 0.55)))
            .frame(height: NotchListMetrics.headerHeight)
            .contentShape(Rectangle())
            .onHover { settingsHovered = $0 ? id : (settingsHovered == id ? nil : settingsHovered) }
            .onTapGesture(perform: action)
    }

    private var headerText: String {
        let aggregate = store.aggregate
        guard aggregate.count > 0 else { return "No agent sessions" }
        var text = aggregate.count == 1 ? "1 session" : "\(aggregate.count) sessions"
        if aggregate.attentionCount > 0 { text += " · \(aggregate.attentionCount) needs you" }
        return text
    }

    // MARK: Rows

    private var list: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    rowButton(row)
                    if index < rows.count - 1 {
                        Rectangle()
                            .fill(Color.white.opacity(0.08))
                            .frame(height: NotchListMetrics.separatorHeight)
                    }
                }
            }
        }
        .scrollIndicators(.never)
    }

    private func rowButton(_ row: SliceRow) -> some View {
        rowBody(row)
            .frame(height: NotchListMetrics.rowHeight(hasDetail: row.detail != nil))
            .background(hovered == row.id ? Color.white.opacity(0.08) : Color.clear)
            .contentShape(Rectangle())
            // `.onHover` is for the row highlight and NOTHING else. It is never
            // allowed to drive panel state: SwiftUI hover is a visual-state
            // signal and the panel machine runs on logical state.
            .onHover { hovered = $0 ? row.id : (hovered == row.id ? nil : hovered) }
            .onTapGesture { onRowTap(row.session) }
    }

    /// Dismiss, in the space the elapsed time already occupies.
    ///
    /// NOT a context menu, and that is not a style choice. A menu is its own
    /// window: while `.peeking` the pointer moving into it leaves the panel's
    /// hover zones and `HoverEngineCore` collapses the panel out from under it,
    /// and while `.pinned` the menu takes key away, which `DismissMonitor`
    /// reads as `didResignKey` and dismisses on. A control that lives inside the
    /// row keeps the pointer inside the panel and is invisible to both machines.
    /// (`SliceListView` is a plain window with neither, so it keeps its menu.)
    ///
    /// Overlaid rather than swapped so the row does not re-lay-out under the
    /// pointer, and it costs no height at all — it goes where height is already
    /// reserved, which is the only way a new panel control is allowed to exist.
    private func dismissButton(_ row: SliceRow) -> some View {
        Button {
            store.dismiss(row.session)
        } label: {
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(dismissHovered == row.id ? 0.9 : 0.5))
                // Bigger than the glyph so it is hittable, small enough that it
                // cannot swallow a click meant for the row itself.
                .frame(width: 16, height: 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { dismissHovered = $0 ? row.id : (dismissHovered == row.id ? nil : dismissHovered) }
        .help("Dismiss this row")
    }

    private func rowBody(_ row: SliceRow) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 6) {
                // THE THREE GATES, the same three the pill takes: this row is
                // actually working, the panel is on screen, and Reduce Motion is
                // off. A settled row shows the orb's rest frame — a picture, not
                // an absence.
                SessionOrb(
                    tint: row.tint,
                    spinning: row.session.state == .working
                        && row.session.origin != .bootstrap
                        && isVisible
                        && !reduceMotion,
                    // `globe`, not `orbits`. At row scale orbits resolves to
                    // three rings carrying 39 dots and reads as noise; globe is
                    // a lat/long field of 54 and still reads as a sphere. The
                    // upstream names are verbs — this is not the app claiming
                    // the session is "searching".
                    mode: .globe,
                    side: Self.orbSide
                )
                Text(row.label)
                    .font(.system(size: 12))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if !row.hasTerminal {
                    Text("no terminal")
                        .font(.system(size: 9))
                        .foregroundStyle(.white.opacity(0.4))
                }
                Spacer(minLength: 6)
                Text(row.stateText)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.55))
                Text(elapsedText(now.timeIntervalSince(row.session.updatedAt)))
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.4))
                    // The age is the least useful thing on a row you are already
                    // pointing at, so it lends its space to Dismiss and keeps
                    // its width — hiding it rather than removing it is what
                    // stops the row shifting under the pointer.
                    .opacity(hovered == row.id ? 0 : 1)
                    .overlay { if hovered == row.id { dismissButton(row) } }
            }
            if let detail = row.detail {
                Text(detail)
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.45))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.leading, 20)
            }
        }
        .padding(.horizontal, NotchListMetrics.horizontalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Empty & footer

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Nothing running.")
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.7))
            if !store.hookInstalled {
                Text("Your agents are not reporting to Peeksy yet.")
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.45))
                    .lineLimit(1)
                installButton
            }
        }
        .padding(.horizontal, NotchListMetrics.horizontalPadding)
        .frame(
            height: NotchListMetrics.emptyStateHeight(hookInstalled: store.hookInstalled),
            alignment: .topLeading)
    }

    /// A tap target, not an `NSButton`.
    ///
    /// The panel is a `.nonactivatingPanel` behind an interactive mask, and the
    /// rows in this list already prove that `.onTapGesture` works there. A real
    /// `Button` would depend on AppKit control tracking inside a window that is
    /// usually not key, which is a different and less well-tested path.
    private var installButton: some View {
        Text("Install the hook…")
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color.white.opacity(installHovered ? 0.22 : 0.14)))
            .contentShape(Capsule())
            .onHover { installHovered = $0 }
            .onTapGesture { onInstallHook() }
            .padding(.top, 2)
    }

    @ViewBuilder
    private var footer: some View {
        if store.tccBlocked {
            VStack(alignment: .leading, spacing: 6) {
                Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)
                Text(Tcc.remedy)
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.6))
                    .fixedSize(horizontal: false, vertical: true)
                Button("Open Automation settings") {
                    guard let url = URL(string: automationSettingsURL) else { return }
                    NSWorkspace.shared.open(url)
                }
                .controlSize(.small)
                .buttonStyle(.bordered)
            }
            .padding(.horizontal, NotchListMetrics.horizontalPadding)
            .frame(height: NotchListMetrics.tccFooterHeight, alignment: .topLeading)
        }
    }
}

private let automationSettingsURL =
    "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation"
