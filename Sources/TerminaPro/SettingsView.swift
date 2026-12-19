import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @AppStorage(Prefs.closeOutHours) private var closeOutHours = 12.0
    @AppStorage(Prefs.overdueHours) private var overdueHours = 24.0
    @AppStorage(Prefs.idleHours) private var idleHours = 3.0
    @AppStorage(Prefs.stageLayout) private var stageLayout = true
    @AppStorage(Prefs.stageFill) private var stageFill = false
    @AppStorage(Prefs.alwaysVisible) private var alwaysVisible = false
    @AppStorage(Prefs.minimizeOthers) private var minimizeOthers = true
    @AppStorage(Prefs.keepBusyUp) private var keepBusyUp = true
    @AppStorage(Prefs.fanOut) private var fanOut = true
    @AppStorage(Prefs.sessionCommand) private var sessionCommand = ""
    @AppStorage(Prefs.putAwayPhrase) private var putAwayPhrase = ""
    @AppStorage(Prefs.doneMarker) private var doneMarker = ""
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var updateStatus = Updates.statusLine

    var body: some View {
        Form {
            Section("Close-out reminders") {
                Stepper("Flag a session after \(Int(closeOutHours)) hours running",
                        value: $closeOutHours, in: 1...72, step: 1)
                Stepper("Turn the flag red after \(Int(overdueHours)) hours",
                        value: $overdueHours, in: 1...168, step: 1)
                Stepper("Flag a session that has waited on you \(Int(idleHours)) hours",
                        value: $idleHours, in: 1...48, step: 1)
                TextField("Close-out phrase", text: $putAwayPhrase)
            }
            Section("Shut down") {
                TextField("Close once Claude says", text: $doneMarker)
                Text("Shut down sends the close-out phrase, waits for Claude to finish, then ends the session and closes its window. The window only closes if Claude's closing message contains this text; otherwise it is left open for you. Leave it empty to close after any finished reply. Locked sessions are put away but never closed.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Windows") {
                Toggle("Minimize the other sessions when I pick one (locked ones stay)", isOn: $minimizeOthers)
                Toggle("Leave the ones still working up", isOn: $keepBusyUp)
                    .disabled(!minimizeOthers)
                Toggle("Fan those out beside it, where there is room", isOn: $fanOut)
                    .disabled(!minimizeOthers || !keepBusyUp || !stageLayout)
                Toggle("Move the session I jump to onto one shared spot", isOn: $stageLayout)
                Toggle("Let that spot fill the whole screen", isOn: $stageFill)
                    .disabled(!stageLayout)
                Toggle("Keep the sidebar showing over other apps", isOn: $alwaysVisible)
            }
            Section("New sessions") {
                TextField("Default command", text: $sessionCommand)
                Text("Used by New Session. Custom Session lets you pick the model, effort and more for one launch.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Shortcuts") {
                shortcut("⌃⌥1 … ⌃⌥0", "Jump to session 1 to 10")
                shortcut("⌃⌥↓  ⌃⌥↑", "Next and previous session")
                shortcut("⌃⌥Return", "Session that has waited on you longest")
                shortcut("⌃⌥Space", "Show or hide the sidebar")
            }
            Section("Updates") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Updates.versionLine)
                        Text(updateStatus).font(.caption).foregroundStyle(.secondary)
                            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Button("Check Now") {
                        Updates.checkNow()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { updateStatus = Updates.statusLine }
                    }
                    .disabled(!Updates.isSetUp)
                }
            }
            Section {
                Toggle("Open TerminaPro when I log in", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, on in
                        do {
                            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                        } catch {
                            launchAtLogin = SMAppService.mainApp.status == .enabled
                        }
                    }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 720)
    }

    private func shortcut(_ keys: String, _ what: String) -> some View {
        HStack {
            Text(what)
            Spacer()
            Text(keys).font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary)
        }
    }
}
