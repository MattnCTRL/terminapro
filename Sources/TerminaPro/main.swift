import AppKit
import Carbon.HIToolbox
import Combine
import ServiceManagement
import SwiftUI
import TerminaCore

/// A borderless panel that takes clicks without pulling focus away from Terminal.
final class SidebarPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let store = Store()
    private var panel: SidebarPanel!
    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?
    private var customWindow: NSWindow?
    private var reportWindow: NSWindow?
    private let hotKeys = HotKeys()
    private var cancellables: Set<AnyCancellable> = []
    private var hiddenByUser = false
    /// The display the Dock was last seen on.
    private var dockHome: CGRect?
    private var watchdog: Timer?
    private var strandedChecks = 0

    /// Clicking the Dock icon brings the sidebar back and puts Terminal in front.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        hiddenByUser = false
        if TerminalBridge.isTerminalRunning,
           let terminal = NSRunningApplication.runningApplications(withBundleIdentifier: TerminalBridge.terminalBundleID).first {
            terminal.activate()
        } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: TerminalBridge.terminalBundleID) {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
        updateVisibility()
        return false
    }

    private func buildMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu()
        appItem.submenu = appMenu
        add(appMenu, "Settings…", #selector(openSettings), key: ",")
        appMenu.addItem(.separator())
        add(appMenu, "Hide TerminaPro", #selector(hideApp), key: "h")
        appMenu.addItem(.separator())
        add(appMenu, "Quit TerminaPro", #selector(quit), key: "q")

        let sessionItem = NSMenuItem()
        main.addItem(sessionItem)
        let sessionMenu = NSMenu(title: "Session")
        sessionItem.submenu = sessionMenu
        add(sessionMenu, "New Session…", #selector(newSession), key: "n")
        add(sessionMenu, "Custom Session…", #selector(customSession), key: "N")
        add(sessionMenu, "Reopen Last Closed Session", #selector(reopenLast), key: "T")
        sessionMenu.addItem(.separator())
        add(sessionMenu, "Shut Down All Unlocked Sessions", #selector(shutDownAll), key: "")
        sessionMenu.addItem(.separator())
        add(sessionMenu, "Show or Hide Sidebar", #selector(toggleSidebar), key: "")
        add(sessionMenu, "Tidy Windows", #selector(tidy), key: "")

        // Without an Edit menu, copy and paste do not work in the launcher's text fields.
        let editItem = NSMenuItem()
        main.addItem(editItem)
        let editMenu = NSMenu(title: "Edit")
        editItem.submenu = editMenu
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        NSApp.mainMenu = main
    }

    @objc private func hideApp() { NSApp.hide(nil) }

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMainMenu()
        store.stageProvider = { [weak self] in self?.stageFrame() }
        store.edgeProvider = { [weak self] in self?.usableFrame.map { Int($0.maxX) } }
        buildPanel()
        buildStatusItem()
        registerHotKeys()

        store.$collapsed.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in
            self?.layoutPanel(animated: true)
        }.store(in: &cancellables)
        store.objectWillChange.receive(on: RunLoop.main).sink { [weak self] _ in
            DispatchQueue.main.async { self?.updateStatusItem() }
        }.store(in: &cancellables)

        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(updateVisibility),
                           name: NSWorkspace.didActivateApplicationNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(updateVisibility),
                                               name: UserDefaults.didChangeNotification, object: nil)

        center.addObserver(self, selector: #selector(updateVisibility),
                           name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(toggleLauncher), name: AppDelegate.launcherRequested, object: nil)
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(rebuildPanel), name: AppDelegate.rebuildRequested, object: nil)
        let t = Timer(timeInterval: 3, repeats: true) { [weak self] _ in
            self?.rescueStrandedPanel()
            self?.followRoom()
        }
        RunLoop.main.add(t, forMode: .common)
        watchdog = t

        store.start()
        updateVisibility()
    }

    // MARK: Sidebar panel

    private var sidebarWidth: CGFloat {
        store.collapsed ? Layout.collapsedWidth : Layout.expandedWidth
    }

    private var screen: NSScreen? { NSScreen.screens.first }

    private func buildPanel() {
        panel = SidebarPanel(contentRect: .zero,
                             styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
                             backing: .buffered, defer: false)
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.hasShadow = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let actions = SidebarActions(chooseFolder: { [weak self] in self?.newSession() },
                                     customSession: { [weak self] in self?.customSession() },
                                     openSettings: { [weak self] in self?.openSettings() },
                                     openAutomationSettings: {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
                NSWorkspace.shared.open(url)
            }
        }, showReport: { [weak self] in self?.showReport($0) })
        let host = NSHostingView(rootView: SidebarView(store: store, actions: actions))
        // Without this the hosting view grows the window to fit every row, pushing the
        // footer off the bottom of the screen. The window's size is ours to set.
        host.sizingOptions = []
        host.translatesAutoresizingMaskIntoConstraints = false
        let container = NSView()
        container.addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            host.topAnchor.constraint(equalTo: container.topAnchor),
            host.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        panel.contentView = container
        layoutPanel(animated: false)
    }

    /// The part of the screen the sidebar and the session windows share: clear of the menu
    /// bar, the Dock, and any bar another app keeps under the menu bar.
    private var usableFrame: NSRect? {
        let screens = NSScreen.screens
        guard let screen else { return nil }
        let windows = ListedWindow.onScreen()
        let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first
        // The Dock has no window while a full-screen app hides it; it is then where it last was.
        dockHome = dock.flatMap {
            DockSpace.home(windows: windows, dockPID: Int($0.processIdentifier), displays: screens.map(\.frame))
        } ?? dockHome
        var usable = DockSpace.visible(0, of: screens.map { .init(frame: $0.frame, visible: $0.visibleFrame) }, home: dockHome)
        let full = screen.frame
        usable.size.height -= TopBar.depth(
            screen: CGRect(x: full.minX, y: 0, width: full.width, height: full.height),
            menuBarBottom: full.maxY - usable.maxY,
            windows: windows,
            excluding: Int(ProcessInfo.processInfo.processIdentifier))
        return usable
    }

    private var panelFrame: NSRect? {
        usableFrame.map { NSRect(x: $0.minX, y: $0.minY, width: sidebarWidth, height: $0.height) }
    }

    private func layoutPanel(animated: Bool) {
        guard let frame = panelFrame else { return }
        panel.setFrame(frame, display: true, animate: animated)
    }

    /// Nothing announces the Dock changing displays, or another app's bar coming or going, so
    /// the sidebar checks, and the session windows move with it.
    private func followRoom() {
        guard shouldShowPanel, screenIsInUse, let frame = panelFrame else { return }
        if frame != panel.frame { panel.setFrame(frame, display: true) }
        store.refit()
    }

    /// A screen was added, removed or rearranged. The window server can leave the old
    /// panel stranded on a screen that no longer exists, so a fresh one is made.
    @objc private func screensChanged() {
        layoutPanel(animated: false)
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(rebuildPanel), object: nil)
        perform(#selector(rebuildPanel), with: nil, afterDelay: 1)
    }

    @objc private func rebuildPanel() {
        Self.log("rebuilding the sidebar window; screens: \(NSScreen.screens.map { "\($0.localizedName) \($0.frame)" })")
        let old = panel
        buildPanel()
        old?.orderOut(nil)
        old?.close()
        updateVisibility()
    }

    private var shouldShowPanel: Bool {
        let front = NSWorkspace.shared.frontmostApplication
        let relevant = front?.bundleIdentifier == TerminalBridge.terminalBundleID
            || front?.processIdentifier == ProcessInfo.processInfo.processIdentifier
        return !hiddenByUser && (UserDefaults.standard.bool(forKey: Prefs.alwaysVisible) || relevant)
    }

    /// The sidebar shows while Terminal is in front (or always, if set), unless hidden by hand.
    @objc private func updateVisibility() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { self.updateVisibility() }
            return
        }
        if shouldShowPanel {
            followRoom()
            panel.orderFrontRegardless()
        } else {
            panel.orderOut(nil)
        }
    }

    /// False while the screen is locked, the display sleeps, or another user has the Mac.
    private var screenIsInUse: Bool {
        guard CGDisplayIsAsleep(CGMainDisplayID()) == 0,
              let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        if session["CGSSessionScreenIsLocked"] as? Bool == true { return false }
        return session[kCGSessionOnConsoleKey as String] as? Bool ?? true
    }

    /// True when the window server is really drawing the panel, whatever AppKit believes.
    private var panelIsOnScreen: Bool {
        let number = panel.windowNumber
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.contains { ($0[kCGWindowNumber as String] as? Int) == number }
    }

    /// The sidebar should be showing but is not on any screen. This happened on 2026-11-22
    /// after a second screen was opened: the app ran on, and its window never came back.
    /// Show it again; if that does not take, make a new window; if that does not either,
    /// start the app afresh, which is known to work.
    private func rescueStrandedPanel() {
        // Nothing is on screen while the Mac is locked, asleep or switched to another
        // user, and that is not a fault.
        guard shouldShowPanel, !NSApp.isHidden, screenIsInUse else {
            strandedChecks = 0
            return
        }
        if panelIsOnScreen {
            strandedChecks = 0
            return
        }
        strandedChecks += 1
        switch strandedChecks {
        case 1:
            layoutPanel(animated: false)
            panel.orderFrontRegardless()
        case 3, 5:
            rebuildPanel()
        case 8:
            // At most one restart in ten minutes, counted across restarts.
            let last = UserDefaults.standard.double(forKey: "lastSelfRestart")
            let now = Date().timeIntervalSince1970
            guard now - last > 600 else { return }
            UserDefaults.standard.set(now, forKey: "lastSelfRestart")
            Self.log("the sidebar window will not come back; restarting TerminaPro")
            let relaunch = Process()
            relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
            relaunch.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", Bundle.main.bundlePath]
            try? relaunch.run()
            NSApp.terminate(nil)
        default:
            break
        }
    }

    /// A line in ~/Library/Logs/TerminaPro/app.log, for things that go wrong out of sight.
    static func log(_ message: String) {
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/TerminaPro/app.log")
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(message)\n"
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(line.utf8))
        } else {
            try? Data(line.utf8).write(to: url)
        }
    }

    @objc private func toggleSidebar() {
        hiddenByUser.toggle()
        updateVisibility()
    }

    /// The one spot session windows share: beside the sidebar, full height, and no wider
    /// than `Layout.stageWidth` unless the settings let it fill the screen.
    private func stageFrame() -> StageFrame? {
        guard let screen, let visible = usableFrame else { return nil }
        let full = screen.frame
        let gap: CGFloat = 8
        let left = visible.minX + sidebarWidth + gap
        var width = visible.maxX - left - gap
        if !UserDefaults.standard.bool(forKey: Prefs.stageFill) { width = min(width, Layout.stageWidth) }
        return StageFrame(left: Int(left), top: Int(full.maxY - visible.maxY + gap),
                          right: Int(left + width), bottom: Int(full.maxY - visible.minY - gap))
    }

    // MARK: Menu bar

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        updateStatusItem()
    }

    private func updateStatusItem() {
        guard let button = statusItem.button else { return }
        button.image = NSImage(systemSymbolName: "rectangle.stack.fill", accessibilityDescription: "TerminaPro")
        button.imagePosition = .imageLeading
        let attention = store.attentionCount
        let text = attention > 0 ? " \(store.sessions.count) · \(attention)!" : " \(store.sessions.count)"
        button.attributedTitle = NSAttributedString(string: text, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
            .foregroundColor: attention > 0 ? NSColor.systemOrange : NSColor.labelColor,
        ])
        button.toolTip = attention > 0
            ? "\(store.sessions.count) sessions, \(attention) to put away"
            : "\(store.sessions.count) sessions"
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for session in store.sessions {
            let health = store.health(session)
            var title = "\(session.slot)  \(session.project)"
            if !session.title.isEmpty { title += " — \(session.title)" }
            if let up = session.uptime() { title += "  (\(Format.duration(up)))" }
            if health.needsAttention { title += "  ⚠︎" }
            let item = NSMenuItem(title: title, action: #selector(menuJump(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = session.tty
            item.state = session.isFront ? .on : .off
            menu.addItem(item)
        }
        if !store.sessions.isEmpty { menu.addItem(.separator()) }
        add(menu, hiddenByUser ? "Show Sidebar" : "Hide Sidebar", #selector(toggleSidebar))
        add(menu, "Tidy Windows", #selector(tidy))
        add(menu, "New Session…", #selector(newSession))
        add(menu, "Custom Session…", #selector(customSession))
        let closed = store.closedSessions.filter { !store.isMissing($0) }
        if !closed.isEmpty {
            let reopen = NSMenuItem(title: "Reopen", action: nil, keyEquivalent: "")
            let submenu = NSMenu()
            for past in closed.prefix(15) {
                let item = NSMenuItem(title: "\(past.menuTitle)  (\(past.closedAgo(now: Date())))",
                                      action: #selector(menuReopen(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = past.id
                submenu.addItem(item)
            }
            reopen.submenu = submenu
            menu.addItem(reopen)
        }
        let candidates = store.shutDownCandidates.count
        if candidates > 0 {
            add(menu, "Shut Down All \(candidates) Unlocked Sessions", #selector(shutDownAll))
        }
        add(menu, "Settings…", #selector(openSettings))
        add(menu, "Check for Updates", #selector(checkForUpdates))
        let version = NSMenuItem(title: Updates.versionLine, action: nil, keyEquivalent: "")
        version.isEnabled = false
        menu.addItem(version)
        menu.addItem(.separator())
        add(menu, "Quit TerminaPro", #selector(quit))
    }

    private func add(_ menu: NSMenu, _ title: String, _ action: Selector, key: String = "") {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        menu.addItem(item)
    }

    @objc private func menuJump(_ sender: NSMenuItem) {
        guard let tty = sender.representedObject as? String,
              let session = store.sessions.first(where: { $0.tty == tty }) else { return }
        store.jump(session)
    }

    @objc private func menuReopen(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let past = store.history.sessions.first(where: { $0.id == id }) else { return }
        store.reopen(past)
    }

    @objc private func reopenLast() {
        if let past = store.closedSessions.first(where: { !store.isMissing($0) }) { store.reopen(past) }
    }

    @objc private func shutDownAll() { store.shutDownAll() }

    private func showReport(_ past: PastSession) {
        reportWindow?.close()
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "Close-out Report"
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ReportView(past: past, reopen: { [weak self, weak window] in
            window?.close()
            self?.store.reopen(past)
        }, close: { [weak window] in window?.close() }))
        window.setContentSize(NSSize(width: 620, height: 560))
        window.center()
        reportWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func tidy() { store.tidy() }
    @objc private func checkForUpdates() { Updates.checkNow() }
    @objc private func quit() { NSApp.terminate(nil) }

    // MARK: Actions

    @objc private func newSession() {
        NSApp.activate(ignoringOtherApps: true)
        let open = NSOpenPanel()
        open.canChooseDirectories = true
        open.canChooseFiles = false
        open.allowsMultipleSelection = false
        open.prompt = "Start Session"
        open.message = "Choose the project folder for the new session"
        open.begin { [weak self] response in
            guard response == .OK, let url = open.url else { return }
            self?.store.newSession(in: url)
        }
    }

    static let launcherRequested = Notification.Name("com.nublear.terminapro.launcher")
    static let rebuildRequested = Notification.Name("com.nublear.terminapro.rebuildSidebar")

    /// `TerminaPro --launcher` from a shell: opens the Custom Session window, or closes it if open.
    @objc private func toggleLauncher() {
        if let window = customWindow, window.isVisible { window.close() } else { customSession() }
    }

    @objc private func customSession() {
        customWindow?.close()
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable],
                              backing: .buffered, defer: false)
        window.title = "New Session"
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: NewSessionView(store: store) { [weak window] in
            window?.close()
        })
        window.setContentSize(NSSize(width: 500, height: 720))
        window.center()
        customWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func openSettings() {
        if settingsWindow == nil {
            let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable],
                                  backing: .buffered, defer: false)
            window.title = "TerminaPro Settings"
            window.contentView = NSHostingView(rootView: SettingsView())
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 480, height: 720))
            window.center()
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    private func registerHotKeys() {
        for (index, key) in HotKeys.digitKeys.enumerated() {
            hotKeys.register(key: key) { [weak self] in self?.store.jump(slot: index + 1) }
        }
        hotKeys.register(key: kVK_DownArrow) { [weak self] in self?.store.step(1) }
        hotKeys.register(key: kVK_UpArrow) { [weak self] in self?.store.step(-1) }
        hotKeys.register(key: kVK_Return) { [weak self] in self?.store.jumpToLongestWaiting() }
        hotKeys.register(key: kVK_Space) { [weak self] in self?.toggleSidebar() }
    }
}

// `TerminaPro --dump` prints what a scan finds, as JSON, and exits. Useful for scripts.
if CommandLine.arguments.contains("--dump") {
    Prefs.registerDefaults()
    switch Store().scanOnce() {
    case .success(let sessions):
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        print(String(data: (try? encoder.encode(sessions)) ?? Data(), encoding: .utf8) ?? "[]")
        exit(0)
    case .failure(let error):
        FileHandle.standardError.write(Data("scan failed: \(error)\n".utf8))
        exit(1)
    }
}

// Scripting and checking: `--jump <slot>`, `--lock <slot>`, `--unlock <slot>`. These run the
// same code a click in the sidebar does, and the running app picks up lock changes.
for (flag, action) in [("--jump", "jump"), ("--lock", "lock"), ("--unlock", "unlock")] {
    guard let i = CommandLine.arguments.firstIndex(of: flag) else { continue }
    guard CommandLine.arguments.count > i + 1, let slot = Int(CommandLine.arguments[i + 1]) else {
        FileHandle.standardError.write(Data("usage: TerminaPro \(flag) <session number>\n".utf8))
        exit(2)
    }
    Prefs.registerDefaults()
    let store = Store()
    do {
        try store.runFromCommandLine(action: action, slot: slot)
        exit(0)
    } catch {
        FileHandle.standardError.write(Data("\(action) failed: \(error)\n".utf8))
        exit(1)
    }
}

// `--shutdown <slot>` and `--cancel-shutdown <slot>` ask the running sidebar to do what
// the row's button does. `--shutdown-all` is the footer's power menu.
for flag in ["--shutdown", "--cancel-shutdown"] {
    guard let i = CommandLine.arguments.firstIndex(of: flag) else { continue }
    guard CommandLine.arguments.count > i + 1, let slot = Int(CommandLine.arguments[i + 1]) else {
        FileHandle.standardError.write(Data("usage: TerminaPro \(flag) <session number>\n".utf8))
        exit(2)
    }
    Prefs.registerDefaults()
    do {
        let tty = try Store().tty(forSlot: slot)
        DistributedNotificationCenter.default().postNotificationName(
            Store.commandRequested, object: "\(flag.dropFirst(2)):\(tty)", deliverImmediately: true)
        exit(0)
    } catch {
        FileHandle.standardError.write(Data("\(flag.dropFirst(2)) failed: \(error)\n".utf8))
        exit(1)
    }
}
// `--pin <folder>` and `--unpin <folder>` do what the pin in the sidebar does.
for action in ["pin", "unpin"] {
    guard let i = CommandLine.arguments.firstIndex(of: "--" + action) else { continue }
    guard CommandLine.arguments.count > i + 1 else {
        FileHandle.standardError.write(Data("usage: TerminaPro --\(action) <folder>\n".utf8))
        exit(2)
    }
    let folder = URL(fileURLWithPath: CommandLine.arguments[i + 1]).standardizedFileURL.path
    DistributedNotificationCenter.default().postNotificationName(
        Store.commandRequested, object: "\(action):\(folder)", deliverImmediately: true)
    exit(0)
}
// `--style <session number> <name>` sets the look of that session's project. "default" clears it.
if let i = CommandLine.arguments.firstIndex(of: "--style") {
    guard CommandLine.arguments.count > i + 2, let slot = Int(CommandLine.arguments[i + 1]) else {
        let names = TerminalStyle.builtIn.map(\.name).joined(separator: ", ")
        FileHandle.standardError.write(Data("usage: TerminaPro --style <session number> <name>\nnames: \(names), default, or a Terminal profile\n".utf8))
        exit(2)
    }
    Prefs.registerDefaults()
    do {
        let tty = try Store().tty(forSlot: slot)
        DistributedNotificationCenter.default().postNotificationName(
            Store.commandRequested, object: "style:\(tty):\(CommandLine.arguments[i + 2])", deliverImmediately: true)
        exit(0)
    } catch {
        FileHandle.standardError.write(Data("style failed: \(error)\n".utf8))
        exit(1)
    }
}
if CommandLine.arguments.contains("--shutdown-all") {
    DistributedNotificationCenter.default().postNotificationName(
        Store.commandRequested, object: "shutdown-all:", deliverImmediately: true)
    exit(0)
}
// `--history` prints the remembered sessions and folders. `--reopen <session id>` reopens one;
// the start of the id is enough.
if CommandLine.arguments.contains("--history") {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    encoder.dateEncodingStrategy = .iso8601
    print(String(data: (try? encoder.encode(HistoryFile.load())) ?? Data(), encoding: .utf8) ?? "{}")
    exit(0)
}
if let i = CommandLine.arguments.firstIndex(of: "--reopen") {
    guard CommandLine.arguments.count > i + 1 else {
        FileHandle.standardError.write(Data("usage: TerminaPro --reopen <session id>\n".utf8))
        exit(2)
    }
    DistributedNotificationCenter.default().postNotificationName(
        Store.commandRequested, object: "reopen:\(CommandLine.arguments[i + 1])", deliverImmediately: true)
    exit(0)
}

// `--new <folder> [command]` starts a session the way the New Session button does.
if let i = CommandLine.arguments.firstIndex(of: "--new") {
    guard CommandLine.arguments.count > i + 1 else {
        FileHandle.standardError.write(Data("usage: TerminaPro --new <folder> [command]\n".utf8))
        exit(2)
    }
    Prefs.registerDefaults()
    let store = Store()
    let command = CommandLine.arguments.count > i + 2 ? CommandLine.arguments[i + 2] : store.defaultCommand
    do {
        try store.newSessionFromCommandLine(directory: CommandLine.arguments[i + 1], command: command)
        exit(0)
    } catch {
        FileHandle.standardError.write(Data("new session failed: \(error)\n".utf8))
        exit(1)
    }
}

// `--login-item on|off|status`: open TerminaPro when you log in.
if let i = CommandLine.arguments.firstIndex(of: "--login-item") {
    let want = CommandLine.arguments.count > i + 1 ? CommandLine.arguments[i + 1] : "status"
    do {
        if want == "on" { try SMAppService.mainApp.register() }
        if want == "off" { try SMAppService.mainApp.unregister() }
    } catch {
        FileHandle.standardError.write(Data("login item: \(error.localizedDescription)\n".utf8))
        exit(1)
    }
    print(SMAppService.mainApp.status == .enabled ? "on" : "off")
    exit(0)
}
// `--rebuild-sidebar`: throw the sidebar window away and make a new one, if it has gone missing.
if CommandLine.arguments.contains("--rebuild-sidebar") {
    DistributedNotificationCenter.default().postNotificationName(AppDelegate.rebuildRequested, object: nil,
                                                                 deliverImmediately: true)
    exit(0)
}
// `--draw-styles <folder>` writes the artwork of every built-in style there, to look at.
if let i = CommandLine.arguments.firstIndex(of: "--draw-styles") {
    guard CommandLine.arguments.count > i + 1 else {
        FileHandle.standardError.write(Data("usage: TerminaPro --draw-styles <folder>\n".utf8))
        exit(2)
    }
    let folder = URL(fileURLWithPath: CommandLine.arguments[i + 1])
    do {
        for style in TerminalStyle.builtIn {
            try StyleArt.write(style, to: folder.appendingPathComponent(style.id + ".png"))
        }
        exit(0)
    } catch {
        FileHandle.standardError.write(Data("drawing failed: \(error.localizedDescription)\n".utf8))
        exit(1)
    }
}
if CommandLine.arguments.contains("--launcher") {
    DistributedNotificationCenter.default().postNotificationName(AppDelegate.launcherRequested, object: nil,
                                                                 deliverImmediately: true)
    exit(0)
}
// Anything else that looks like a flag is a mistake, not a reason to open a second sidebar.
if let stray = CommandLine.arguments.dropFirst().first(where: { $0.hasPrefix("--") }) {
    FileHandle.standardError.write(Data("unknown option \(stray)\n".utf8))
    exit(2)
}
// One sidebar at a time.
let mine = ProcessInfo.processInfo.processIdentifier
if let bundleID = Bundle.main.bundleIdentifier,
   NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).contains(where: { $0.processIdentifier != mine }) {
    exit(0)
}

Prefs.registerDefaults()
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
