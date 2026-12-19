import SwiftUI
import TerminaCore

enum Layout {
    static let expandedWidth: CGFloat = 284
    static let collapsedWidth: CGFloat = 56
    /// The widest a session window gets on the shared spot.
    static let stageWidth: CGFloat = 750
}

/// TerminaPro's own colours. The violet-to-pink pair is the brand; it is kept clear of the
/// green, blue and orange that mean something about a session.
enum Brand {
    static let violet = Color(red: 0.49, green: 0.36, blue: 1.0)
    static let pink = Color(red: 0.93, green: 0.29, blue: 0.60)
    static let gradient = LinearGradient(colors: [violet, pink], startPoint: .topLeading, endPoint: .bottomTrailing)
    static let ink = Color(red: 0.055, green: 0.06, blue: 0.10)
    static let hairline = Color.white.opacity(0.09)
}

extension Activity {
    var color: Color {
        switch self {
        case .working: return Color(red: 0.30, green: 0.85, blue: 0.47)
        case .yourTurn: return Color(red: 0.36, green: 0.62, blue: 1.0)
        case .shellBusy: return .teal
        case .shellIdle: return Color.white.opacity(0.32)
        }
    }

    var label: String {
        switch self {
        case .working: return "Working"
        case .yourTurn: return "Your turn"
        case .shellBusy: return "Running"
        case .shellIdle: return "Shell"
        }
    }
}

extension Health {
    var color: Color {
        switch self {
        case .ok: return .clear
        case .stale: return .yellow
        case .closeOut: return .orange
        case .overdue: return Color(red: 1.0, green: 0.35, blue: 0.3)
        }
    }
}

struct VisualEffect: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

struct SidebarActions {
    var chooseFolder: () -> Void
    var customSession: () -> Void
    var openSettings: () -> Void
    var openAutomationSettings: () -> Void
    var showReport: (PastSession) -> Void
}

/// The logo: a prompt on the brand gradient.
struct BrandMark: View {
    var size: CGFloat = 30

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
            .fill(Brand.gradient)
            .frame(width: size, height: size)
            .overlay(
                Text("❯_")
                    .font(.system(size: size * 0.46, weight: .heavy, design: .monospaced))
                    .foregroundStyle(.white)
                    .offset(y: -size * 0.02)
            )
            .shadow(color: Brand.violet.opacity(0.45), radius: 6, y: 2)
    }
}

struct SidebarView: View {
    @ObservedObject var store: Store
    var actions: SidebarActions

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Brand.gradient).frame(height: 1.5).opacity(0.85)
            content
            noticeBanner
            Rectangle().fill(Brand.hairline).frame(height: 1)
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            ZStack {
                VisualEffect()
                Brand.ink.opacity(0.80)
            }
        )
        .overlay(alignment: .trailing) { Rectangle().fill(Brand.hairline).frame(width: 1) }
        .environment(\.colorScheme, .dark)
    }

    // MARK: Header

    private var header: some View {
        Group {
            if store.collapsed {
                Button { store.collapsed = false } label: { BrandMark(size: 30) }
                    .buttonStyle(.plain)
                    .help("Expand TerminaPro")
                    .frame(maxWidth: .infinity)
                    .frame(height: 58)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        BrandMark(size: 32)
                        VStack(alignment: .leading, spacing: 0) {
                            HStack(spacing: 0) {
                                Text("Termina").foregroundStyle(.white)
                                Text("Pro").foregroundStyle(Brand.gradient)
                            }
                            .font(.system(size: 17, weight: .bold, design: .rounded))
                            Text("SESSION CONTROL")
                                .font(.system(size: 8.5, weight: .semibold))
                                .tracking(1.6)
                                .foregroundStyle(.white.opacity(0.42))
                        }
                        Spacer(minLength: 0)
                        Button { store.collapsed = true } label: {
                            Image(systemName: "sidebar.leading")
                                .font(.system(size: 13))
                                .frame(width: 26, height: 24)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.white.opacity(0.5))
                        .help("Collapse to a narrow rail")
                    }
                    // Full labels when they fit; otherwise the same chips with shorter words.
                    ViewThatFits(in: .horizontal) {
                        chips(short: false)
                        chips(short: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 12)
                .padding(.top, 13)
                .padding(.bottom, 11)
            }
        }
    }

    private func chips(short: Bool) -> some View {
        HStack(spacing: 4) {
            CountChip(count: store.sessions.count, label: "open", color: .white.opacity(0.7))
            if store.workingCount > 0 {
                CountChip(count: store.workingCount, label: short ? "busy" : "working", color: Activity.working.color)
            }
            if store.waitingCount > 0 {
                CountChip(count: store.waitingCount, label: short ? "yours" : "your turn", color: Activity.yourTurn.color)
            }
            if store.attentionCount > 0 {
                CountChip(count: store.attentionCount, label: short ? "due" : "overdue", color: .orange)
            }
        }
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        if store.needsPermission {
            notice("Permission needed",
                   "TerminaPro needs your OK to see and switch Terminal windows. If macOS is showing a prompt, click Allow. Otherwise open System Settings and turn on Terminal under TerminaPro.",
                   button: ("Open Settings", actions.openAutomationSettings))
        } else if !store.hasScanned {
            notice("Looking for sessions…", nil, button: nil)
        } else if store.sessions.isEmpty && (store.collapsed || (store.closedSessions.isEmpty && store.waitingPins.isEmpty)) {
            notice("No Terminal sessions", "Start one with New Session below.", button: nil)
        } else {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: store.collapsed ? 6 : 5) {
                    if store.sessions.isEmpty {
                        Text("No Terminal sessions open.")
                            .font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 4).padding(.bottom, 4)
                    }
                    ForEach(store.sessions) { session in
                        if store.collapsed {
                            RailRow(session: session, health: store.health(session), store: store)
                        } else {
                            SessionRow(session: session, health: store.health(session), store: store)
                        }
                    }
                    if !store.collapsed {
                        pinnedSection
                        closedSection
                    }
                }
                .padding(.horizontal, store.collapsed ? 8 : 8)
                .padding(.vertical, 9)
            }
            .frame(maxHeight: .infinity)
        }
    }

    /// Projects the person keeps coming back to. The heading stays when there is nothing under
    /// it, and says why.
    @ViewBuilder private var pinnedSection: some View {
        let waiting = store.waitingPins
        HStack(spacing: 5) {
            Image(systemName: "pin.fill").font(.system(size: 8, weight: .bold))
            Text("PINNED").font(.system(size: 8.5, weight: .semibold)).tracking(1.4)
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white.opacity(0.42))
        .padding(.horizontal, 4)
        .padding(.top, 12).padding(.bottom, 3)
        ForEach(waiting, id: \.path) { pin in
            PinnedRow(pin: pin, latest: store.history.latest(in: pin.path), store: store)
        }
        if waiting.isEmpty {
            HStack(spacing: 7) {
                Image(systemName: "pin").font(.system(size: 10, weight: .semibold))
                Text(pinnedHint).font(.system(size: 10.5))
                Spacer(minLength: 0)
            }
            .foregroundStyle(.white.opacity(0.45))
            .padding(.horizontal, 9)
            .frame(height: 30)
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.white.opacity(0.13), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
        }
    }

    private var pinnedHint: String {
        switch store.history.pins.count {
        case 0: return "Pin a project to keep it here"
        case 1: return "Your pinned project is open above"
        default: return "Your pinned projects are open above"
        }
    }

    /// Sessions that have been closed, each one click from being open again.
    @ViewBuilder private var closedSection: some View {
        let closed = store.recentlyClosed
        if !closed.isEmpty {
            Button { store.showClosed.toggle() } label: {
                HStack(spacing: 5) {
                    Text("RECENTLY CLOSED")
                        .font(.system(size: 8.5, weight: .semibold)).tracking(1.4)
                    Text("\(closed.count)")
                        .font(.system(size: 9.5, weight: .bold, design: .rounded)).monospacedDigit()
                    Spacer(minLength: 0)
                    Image(systemName: store.showClosed ? "chevron.down" : "chevron.right")
                        .font(.system(size: 8, weight: .bold))
                }
                .foregroundStyle(.white.opacity(0.42))
                .padding(.horizontal, 4)
                .padding(.top, 12).padding(.bottom, 3)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(store.showClosed ? "Hide the closed sessions" : "Show the closed sessions")

            if store.showClosed {
                let together = store.interruptedSessions
                if !together.isEmpty {
                    Button { store.reopenInterrupted() } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.counterclockwise").font(.system(size: 10, weight: .bold))
                            Text("Reopen all \(together.count) that closed together")
                                .font(.system(size: 11, weight: .semibold))
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9).frame(height: 26)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Brand.violet.opacity(0.55)))
                    }
                    .buttonStyle(.plain)
                    .help("These went down at the same moment, as they do when Terminal quits or the Mac restarts. Brings each one back in its folder.")
                }
                ForEach(closed.prefix(8)) { past in
                    ClosedRow(past: past, store: store, showReport: actions.showReport)
                }
                if closed.count > 8 {
                    Text("\(closed.count - 8) more under the arrow beside New Session")
                        .font(.system(size: 10)).foregroundStyle(.white.opacity(0.35))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4).padding(.top, 2)
                }
            }
        }
    }

    @ViewBuilder private var noticeBanner: some View {
        if let text = store.notice, !store.collapsed {
            HStack(alignment: .top, spacing: 6) {
                Text(text).font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button { store.notice = nil } label: {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                }
                .buttonStyle(.plain).foregroundStyle(.white.opacity(0.6))
                .help("Dismiss")
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(Color.orange.opacity(0.22))
        }
    }

    private func notice(_ title: String, _ detail: String?, button: (String, () -> Void)?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if !store.collapsed {
                Text(title).font(.system(size: 12, weight: .semibold))
                if let detail {
                    Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let button {
                    Button(button.0, action: button.1).controlSize(.small)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: Footer

    private var footer: some View {
        Group {
            if store.collapsed {
                VStack(spacing: 8) {
                    Button(action: actions.chooseFolder) {
                        Image(systemName: "plus")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 32, height: 30)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Brand.gradient))
                    }
                    .buttonStyle(.plain)
                    .help("New session: \(store.defaultCommand)")
                    iconButton("gearshape", "Settings", action: actions.openSettings)
                }
            } else {
                HStack(spacing: 6) {
                    newSessionButton
                    iconButton("arrow.turn.down.right",
                               "Jump to the session that has waited on you longest (⌃⌥Return)") {
                        store.jumpToLongestWaiting()
                    }
                    shutDownMenu
                    iconButton("gearshape", "Settings", action: actions.openSettings)
                }
            }
        }
        .padding(.horizontal, store.collapsed ? 0 : 10)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(Color.black.opacity(0.22))
    }

    /// Shutting everything down takes a second click, because it reaches every session.
    private var shutDownMenu: some View {
        let count = store.shutDownCandidates.count
        let pending = store.shutdowns.values.filter { !$0.ending }.count
        return Menu {
            Button(count == 0 ? "Nothing to Shut Down" : "Shut Down All \(count) Unlocked Sessions") {
                store.shutDownAll()
            }
            .disabled(count == 0)
            if pending > 0 {
                Button("Cancel \(pending) Shutdown\(pending == 1 ? "" : "s") in Progress") { store.cancelAllShutdowns() }
            }
        } label: {
            Image(systemName: "power")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.8))
                .frame(width: 32, height: 30)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(width: 32, height: 30)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.08)))
        .help("Shut down every session that is not locked: each is put away, then its window closes")
    }

    /// One pill, two halves: the left starts a session with the usual command, the right
    /// opens the list of folders and the custom launcher.
    private var newSessionButton: some View {
        HStack(spacing: 0) {
            Button(action: actions.chooseFolder) {
                HStack(spacing: 6) {
                    Image(systemName: "plus").font(.system(size: 11, weight: .heavy))
                    Text("New Session").font(.system(size: 12, weight: .semibold))
                    Spacer(minLength: 0)
                }
                .padding(.leading, 11)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Pick a folder and start: \(store.defaultCommand)")

            Rectangle().fill(Color.white.opacity(0.28)).frame(width: 1, height: 16)

            Menu {
                let closed = store.closedSessions.filter { !store.isMissing($0) }
                if !closed.isEmpty {
                    Section("Reopen") {
                        ForEach(closed.prefix(15)) { past in
                            Button(past.menuTitle) { store.reopen(past) }
                        }
                    }
                }
                let folders = store.suggestedFolders
                if !folders.isEmpty {
                    Section("Start fresh in") {
                        ForEach(folders, id: \.self) { path in
                            Button((path as NSString).lastPathComponent) {
                                store.newSession(in: URL(fileURLWithPath: path))
                            }
                        }
                    }
                }
                Button("Choose Folder…", action: actions.chooseFolder)
                Divider()
                Button("Custom Session…  (model, effort, more)", action: actions.customSession)
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .heavy))
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 30)
            .help("Reopen a closed session, start in a recent folder, or set up a custom session")
        }
        .foregroundStyle(.white)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Brand.gradient))
    }

    private func iconButton(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.8))
                .frame(width: 32, height: 30)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.08)))
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

struct CountChip: View {
    let count: Int
    let label: String
    let color: Color

    var body: some View {
        HStack(spacing: 3) {
            Text("\(count)").font(.system(size: 10.5, weight: .bold, design: .rounded)).monospacedDigit()
            Text(label).font(.system(size: 10, weight: .medium))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 5.5)
        .padding(.vertical, 2.5)
        .background(Capsule().fill(color.opacity(0.13)))
        .fixedSize()
    }
}

/// The numbered badge that leads every row. Its colour is the session's state.
struct SlotBadge: View {
    let session: Session
    let health: Health
    var locked = false

    var body: some View {
        Text("\(session.slot)")
            .font(.system(size: 12, weight: .bold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(session.activity == .shellIdle ? Color.white.opacity(0.8) : .black)
            .frame(width: 25, height: 25)
            .background(RoundedRectangle(cornerRadius: 7.5, style: .continuous).fill(session.activity.color))
            .overlay(alignment: .topTrailing) {
                if health.needsAttention {
                    Circle().fill(health.color)
                        .frame(width: 8, height: 8)
                        .overlay(Circle().stroke(Brand.ink, lineWidth: 1.5))
                        .offset(x: 3, y: -3)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if locked {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 7, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(2)
                        .background(Circle().fill(Brand.violet))
                        .offset(x: 4, y: 4)
                }
            }
    }
}

struct SessionRow: View {
    let session: Session
    let health: Health
    @ObservedObject var store: Store

    private var locked: Bool { store.isLocked(session) }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            SlotBadge(session: session, health: health)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(session.project)
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                    if session.miniaturized {
                        Image(systemName: "minus.rectangle")
                            .font(.system(size: 9))
                            .foregroundStyle(.white.opacity(0.35))
                            .help("Minimized")
                    }
                    if let folder = session.cwd {
                        StyleButton(folder: folder, project: session.project, store: store)
                        PinToggle(folder: folder, project: session.project, store: store, height: 15)
                    }
                    Spacer(minLength: 2)
                    if let up = session.uptime(now: store.now) {
                        Text(Format.duration(up))
                            .font(.system(size: 10.5, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(health == .closeOut || health == .overdue ? health.color : .white.opacity(0.5))
                    }
                }
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(stateLine)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(stateColor)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    lockButton
                    actionButton
                }
                .frame(height: 20)
                .padding(.top, 1)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(session.isFront ? Color.white.opacity(0.11) : Color.white.opacity(0.035))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(session.isFront ? AnyShapeStyle(Brand.gradient) : AnyShapeStyle(Color.clear), lineWidth: 1.2)
        )
        .onRowClick { store.jump(session) }
        .help(tooltip)
        .contextMenu { SessionMenu(session: session, store: store) }
    }

    private var lockButton: some View {
        RowToggle(isOn: locked, on: "lock.fill", off: "lock.open", fill: AnyShapeStyle(Brand.gradient),
                  label: (locked ? "Unlock " : "Lock ") + session.project) { store.toggleLock(session) }
        .help(locked ? "Locked open: this window stays up when you pick another session. Click to unlock."
                     : "Lock open: keep this window up when you pick another session")
    }

    @ViewBuilder private var actionButton: some View {
        if let shutdown = store.shutdowns[session.tty] {
            if shutdown.ending {
                Text("Closing…").font(.system(size: 10)).foregroundStyle(.white.opacity(0.5))
            } else if shutdown.problem != nil {
                pill("Close now", fill: Color.orange.opacity(0.92), text: .black,
                     help: "Close this session anyway, without waiting any longer") { store.closeNow(session) }
            } else {
                pill("Cancel", fill: Color.white.opacity(0.09), text: .white.opacity(0.75),
                     help: "Stop the shutdown. The window stays open.") { store.cancelShutdown(session) }
            }
        } else if let sent = store.putAwaySent[session.tty] {
            Text("Sent \(Format.duration(store.now.timeIntervalSince(sent))) ago")
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.5))
        } else if let action = session.closeAction(health: health, locked: locked) {
            let urgent = health.needsAttention
            let fill = urgent ? health.color.opacity(0.92) : Color.white.opacity(0.09)
            let text = urgent ? Color.black : Color.white.opacity(0.75)
            switch action {
            case .shutDown:
                pill("Shut down", fill: fill, text: text,
                     help: "Put things away, then end the session and close its window") { store.shutDown(session) }
            case .putAway:
                pill("Put away", fill: fill, text: text,
                     help: "Locked, so the window stays: type the close-out phrase and bring it forward") {
                    store.putAway(session)
                }
            case .close:
                pill("Close", fill: fill, text: text, help: "Close this window") { store.close(session) }
            }
        }
    }

    private func pill(_ title: String, fill: Color, text: Color, help: String,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(text)
                .padding(.horizontal, 8)
                .frame(height: 20)
                .background(Capsule().fill(fill))
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private var subtitle: String {
        if !session.title.isEmpty { return session.title }
        if session.kind == .shell { return "Shell" }
        return session.hasHistory ? "No task named yet" : "New, nothing asked yet"
    }

    private var stateLine: String {
        if let shutdown = store.shutdowns[session.tty] {
            if shutdown.problem != nil { return "Left open, needs you" }
            return shutdown.ending ? "Closing" : "Shutting down…"
        }
        if let idle = session.idleTime(now: store.now), idle >= 60 {
            return "Your turn · \(Format.duration(idle))"
        }
        return session.activity.label
    }

    private var stateColor: Color {
        guard let shutdown = store.shutdowns[session.tty] else { return session.activity.color }
        return shutdown.problem != nil ? .orange : Brand.pink
    }

    private var tooltip: String {
        var lines: [String] = []
        if let shutdown = store.shutdowns[session.tty] {
            lines.append(shutdown.problem ?? "Shutting down: the window closes once Claude has put things away.")
        }
        if let advice = Format.advice(health, session: session, now: store.now) { lines.append(advice) }
        if let cwd = session.cwd { lines.append(cwd) }
        if let started = session.startedAt {
            lines.append("Started " + started.formatted(date: .abbreviated, time: .shortened))
        }
        if session.slot <= 10 { lines.append("Jump: ⌃⌥\(session.slot % 10)") }
        return lines.joined(separator: "\n")
    }
}

struct RailRow: View {
    let session: Session
    let health: Health
    @ObservedObject var store: Store

    var body: some View {
        SlotBadge(session: session, health: health, locked: store.isLocked(session))
            .padding(7)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(session.isFront ? Color.white.opacity(0.14) : .clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(session.isFront ? AnyShapeStyle(Brand.gradient) : AnyShapeStyle(Color.clear), lineWidth: 1.2)
            )
            .onRowClick { store.jump(session) }
            .help(([session.project, session.title, session.activity.label]
                    + [Format.advice(health, session: session, now: store.now)].compactMap { $0 })
                .filter { !$0.isEmpty }.joined(separator: "\n"))
            .contextMenu { SessionMenu(session: session, store: store) }
    }
}

struct SessionMenu: View {
    let session: Session
    @ObservedObject var store: Store

    var body: some View {
        let locked = store.isLocked(session)
        let canPutAway = session.kind == .claude && session.hasHistory
        Button("Jump to \(session.project)") { store.jump(session) }
        Button(locked ? "Unlock (minimize when I pick another)" : "Lock Open (never auto-minimize or shut down)") {
            store.toggleLock(session)
        }
        Divider()
        if let shutdown = store.shutdowns[session.tty] {
            if !shutdown.ending {
                Button(shutdown.problem == nil ? "Cancel Shutdown" : "Keep Open") { store.cancelShutdown(session) }
                Button("Close Now, Without Waiting") { store.closeNow(session) }
            }
        } else {
            if !locked {
                Button(canPutAway ? "Shut Down (put away, then close)" : "Shut Down (close the window)") {
                    store.shutDown(session)
                }
            }
            if canPutAway {
                Button("Put Away Only (window stays open)") { store.putAway(session) }
            }
        }
        Divider()
        if let cwd = session.cwd {
            Menu("Window Style") { StyleChoices(folder: cwd, store: store) }
            PinButton(folder: cwd, store: store)
            Button("New Session in This Folder") { store.newSession(in: URL(fileURLWithPath: cwd)) }
            Button("Show Folder in Finder") {
                NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: cwd)
            }
            Button("Copy Folder Path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(cwd, forType: .string)
            }
            Divider()
        }
        Button("Close Window…") { store.close(session) }
    }
}

extension PastSession {
    /// "TerminaPro — Sidebar shutdown button"
    var menuTitle: String { title.isEmpty ? project : "\(project) — \(title)" }

    func closedAgo(now: Date) -> String {
        let text = Format.duration(now.timeIntervalSince(closedAt ?? now))
        return text == "now" ? "just now" : text + " ago"
    }
}

/// Makes a whole row clickable the way a button is: the click counts if the pointer is still
/// on the row when it is released. A tap gesture drops any click that drifts by 5 points,
/// which hands do. Buttons and menus inside the row keep their own clicks.
private struct RowClick: ViewModifier {
    let action: () -> Void
    @State private var size = CGSize.zero

    func body(content: Content) -> some View {
        content
            .background(GeometryReader { row in
                Color.clear.onAppear { size = row.size }.onChange(of: row.size) { _, new in size = new }
            })
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onEnded { drag in
                if CGRect(origin: .zero, size: size).contains(drag.location) { action() }
            })
    }
}

extension View {
    func onRowClick(_ action: @escaping () -> Void) -> some View { modifier(RowClick(action: action)) }
}

/// A small switch on a row: filled when on, an outline when off.
struct RowToggle: View {
    let isOn: Bool
    let on: String, off: String
    let fill: AnyShapeStyle
    let label: String
    var height: CGFloat = 20
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: isOn ? on : off)
                .font(.system(size: height > 16 ? 10.5 : 9, weight: .semibold))
                .foregroundStyle(.white.opacity(isOn ? 1 : 0.38))
                .frame(width: 22, height: height)
                .background(
                    RoundedRectangle(cornerRadius: height * 0.3, style: .continuous)
                        .fill(isOn ? fill : AnyShapeStyle(Color.white.opacity(0.06)))
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// The pin every row carries. It belongs to the project, so all the rows of one show the same.
struct PinToggle: View {
    let folder: String
    let project: String
    @ObservedObject var store: Store
    var height: CGFloat = 20

    var body: some View {
        let pinned = store.isPinned(folder)
        RowToggle(isOn: pinned, on: "pin.fill", off: "pin", fill: AnyShapeStyle(Brand.violet),
                  label: (pinned ? "Unpin " : "Pin ") + project, height: height) { store.setPinned(!pinned, folder) }
        .help(pinned ? "\(project) is pinned: it stays in the sidebar when it is closed. Click to unpin."
                     : "Pin \(project): keep it in the sidebar when it is closed")
    }
}

/// The menu item that pins a project or lets it go.
struct PinButton: View {
    let folder: String
    @ObservedObject var store: Store

    var body: some View {
        let pinned = store.isPinned(folder)
        Button(pinned ? "Unpin Project" : "Pin Project") { store.setPinned(!pinned, folder) }
    }
}

/// A pinned project with nothing open in it. A click picks it back up.
struct PinnedRow: View {
    let pin: FolderRef
    let latest: PastSession?
    @ObservedObject var store: Store
    @State private var hovering = false

    var body: some View {
        let missing = store.isMissing(pin.path)
        HStack(spacing: 10) {
            Image(systemName: missing ? "questionmark.folder" : (latest == nil ? "plus" : "arrow.counterclockwise"))
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(.white.opacity(missing ? 0.5 : 0.95))
                .frame(width: 25, height: 25)
                .background(
                    RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                        .fill(hovering && !missing ? AnyShapeStyle(Brand.gradient) : AnyShapeStyle(Brand.violet.opacity(0.38)))
                )
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(pin.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    StyleButton(folder: pin.path, project: pin.name, store: store)
                    Spacer(minLength: 2)
                    if let latest, !hovering {
                        Text(latest.closedAgo(now: store.now))
                            .font(.system(size: 10)).monospacedDigit().foregroundStyle(.white.opacity(0.4))
                    }
                }
                Text(subtitle(missing: missing))
                    .font(.system(size: 10.5))
                    .foregroundStyle(missing ? Color.orange.opacity(0.8) : Color.white.opacity(0.5))
                    .lineLimit(1)
            }
            if hovering && !missing {
                rowButton("plus", "Start a fresh session here instead") { store.newSession(in: URL(fileURLWithPath: pin.path)) }
            }
            PinToggle(folder: pin.path, project: pin.name, store: store)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(hovering ? 0.09 : 0.045)))
        .opacity(missing ? 0.6 : 1)
        .onRowClick { if !missing { store.open(pin: pin) } }
        .onHover { hovering = $0 }
        .help((latest == nil ? "Click to start a session here" : "Click to pick the last conversation back up") + "\n" + pin.path)
        .contextMenu {
            if latest != nil { Button("Pick Up the Last Conversation") { store.open(pin: pin) }.disabled(missing) }
            Button("New Session in This Folder") { store.newSession(in: URL(fileURLWithPath: pin.path)) }.disabled(missing)
            Menu("Window Style") { StyleChoices(folder: pin.path, store: store) }
            Divider()
            Button("Show Folder in Finder") { NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: pin.path) }
                .disabled(missing)
            Divider()
            PinButton(folder: pin.path, store: store)
        }
    }

    private func subtitle(missing: Bool) -> String {
        if missing { return "Folder not found" }
        guard let latest else { return "No conversation yet" }
        return latest.title.isEmpty ? "Untitled conversation" : latest.title
    }

    private func rowButton(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white.opacity(0.75))
                .frame(width: 22, height: 22)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.white.opacity(0.09)))
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// One closed session. A click opens it again where it left off.
struct ClosedRow: View {
    let past: PastSession
    @ObservedObject var store: Store
    var showReport: (PastSession) -> Void
    @State private var hovering = false

    var body: some View {
        let missing = store.isMissing(past)
        HStack(spacing: 10) {
            Image(systemName: missing ? "questionmark.folder" : (past.putAway ? "checkmark" : "arrow.counterclockwise"))
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(.white.opacity(hovering && !missing ? 0.95 : 0.5))
                .frame(width: 25, height: 25)
                .background(
                    RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                        .fill(hovering && !missing ? AnyShapeStyle(Brand.gradient) : AnyShapeStyle(Color.white.opacity(0.07)))
                )
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(past.project).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 2)
                    Text(past.closedAgo(now: store.now))
                        .font(.system(size: 10)).monospacedDigit().foregroundStyle(.white.opacity(0.4))
                }
                Text(missing ? "Folder not found" : (past.title.isEmpty ? "Untitled conversation" : past.title))
                    .font(.system(size: 10.5))
                    .foregroundStyle(missing ? Color.orange.opacity(0.8) : Color.white.opacity(0.5))
                    .lineLimit(1)
            }
            if past.report != nil {
                Button { showReport(past) } label: {
                    Image(systemName: "doc.text")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.55))
                        .frame(width: 22, height: 22)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.white.opacity(0.06)))
                }
                .buttonStyle(.plain)
                .help("Read what Claude said when it put this session away")
            }
            if !missing || store.isPinned(past.folder.path) {
                PinToggle(folder: past.folder.path, project: past.project, store: store)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(hovering ? 0.07 : 0.02))
        )
        .opacity(missing ? 0.6 : 0.92)
        .onRowClick { if !missing { store.reopen(past) } }
        .onHover { hovering = $0 }
        .help(tooltip(missing: missing))
        .contextMenu {
            Button("Reopen (pick the conversation back up)") { store.reopen(past) }.disabled(missing)
            Button("New Session in This Folder") {
                store.newSession(in: URL(fileURLWithPath: past.folder.path))
            }
            .disabled(missing)
            PinButton(folder: past.folder.path, store: store)
            if past.report != nil {
                Button("Read the Close-out Report") { showReport(past) }
            }
            Divider()
            Button("Show Folder in Finder") {
                NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: past.folder.path)
            }
            .disabled(missing)
            Button("Copy Folder Path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(past.folder.path, forType: .string)
            }
            Divider()
            Button("Remove from This List") { store.forget(past) }
            Button("Clear the Whole List") { store.forgetAllClosed() }
        }
    }

    private func tooltip(missing: Bool) -> String {
        var lines = [missing ? "Its folder cannot be found. If it comes back, or turns up somewhere else on this disk, this row follows it."
                             : "Click to reopen this conversation in a new window"]
        lines.append(past.folder.path)
        if let closed = past.closedAt {
            lines.append((past.putAway ? "Put away and closed " : "Closed ") + closed.formatted(date: .abbreviated, time: .shortened))
        }
        return lines.joined(separator: "\n")
    }
}

/// The closing message of a session that was shut down.
struct ReportView: View {
    let past: PastSession
    var reopen: () -> Void
    var close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(past.menuTitle).font(.system(size: 14, weight: .bold, design: .rounded)).lineLimit(2)
                Text(past.folder.path).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.head)
            }
            .padding(.horizontal, 18).padding(.top, 16).padding(.bottom, 10)
            Divider()
            ScrollView {
                Text(Self.rendered(past.report ?? ""))
                    .font(.system(size: 12.5))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(18)
            }
            Divider()
            HStack {
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(past.report ?? "", forType: .string)
                }
                Spacer()
                Button("Close", action: close).keyboardShortcut(.cancelAction)
                Button("Reopen Session", action: reopen)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .tint(Brand.violet)
            }
            .padding(.horizontal, 18).padding(.vertical, 12)
        }
        .frame(minWidth: 520, minHeight: 420)
    }

    /// Claude writes Markdown. Bold, code and links are shown as such; line breaks are kept.
    static func rendered(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}
