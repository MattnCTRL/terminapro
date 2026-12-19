import SwiftUI
import TerminaCore

/// The custom launcher: pick the folder and how Claude should start, see the exact command, go.
struct NewSessionView: View {
    @ObservedObject var store: Store
    var close: () -> Void

    @State private var folder: String
    @State private var options: LaunchOptions
    @State private var customModel = false
    @State private var style: StyleChoice?

    init(store: Store, close: @escaping () -> Void) {
        self.store = store
        self.close = close
        var saved = LaunchOptions()
        if let data = UserDefaults.standard.data(forKey: Prefs.lastLaunchOptions),
           let decoded = try? JSONDecoder().decode(LaunchOptions.self, from: data) {
            saved = decoded
        }
        _options = State(initialValue: saved)
        _customModel = State(initialValue: !saved.model.isEmpty && !LaunchOptions.models.contains(saved.model))
        let first = store.suggestedFolders.first ?? NSHomeDirectory()
        _folder = State(initialValue: first)
        _style = State(initialValue: store.style(for: first))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                BrandMark(size: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Custom Session").font(.system(size: 15, weight: .bold, design: .rounded))
                    Text("Opens a new Terminal window and starts Claude Code your way.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 6)

            Form {
                Section("Folder") {
                    HStack {
                        Image(systemName: "folder.fill").foregroundStyle(Brand.violet)
                        Text(folder).lineLimit(1).truncationMode(.head)
                            .font(.system(size: 12, design: .monospaced))
                        Spacer()
                        Menu("Change") {
                            ForEach(store.suggestedFolders, id: \.self) { path in
                                Button((path as NSString).lastPathComponent) { folder = path }
                            }
                            Divider()
                            Button("Choose Folder…", action: chooseFolder)
                        }
                        .fixedSize()
                    }
                    Picker("Window style", selection: $style) { StyleOptions(store: store) }
                        .help("Kept for this project: its other sessions change too, and later ones open with it")
                }
                .onChange(of: folder) { _, now in style = store.style(for: now) }
                Section("Claude") {
                    Picker("Model", selection: modelSelection) {
                        Text("Default").tag("")
                        ForEach(LaunchOptions.models, id: \.self) { Text($0.capitalized).tag($0) }
                        Text("Other…").tag("other")
                    }
                    if customModel {
                        TextField("Model id", text: $options.model, prompt: Text("claude-opus-5-5"))
                    }
                    Picker("Effort", selection: $options.effort) {
                        Text("Default").tag("")
                        ForEach(LaunchOptions.efforts, id: \.self) { Text($0).tag($0) }
                    }
                    Picker("Permissions", selection: $options.permission) {
                        ForEach(LaunchOptions.Permission.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    Toggle("Continue the last conversation in this folder", isOn: $options.continueLast)
                }
                Section("Optional") {
                    TextField("Session name", text: $options.name, prompt: Text("Shown in the title bar"))
                    TextField("First message", text: $options.prompt, prompt: Text("Sent as soon as it opens"),
                              axis: .vertical)
                        .lineLimit(1...3)
                    TextField("Extra flags", text: $options.extraFlags, prompt: Text("--verbose"))
                }
                Section("Command") {
                    Text(options.command)
                        .font(.system(size: 11.5, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .formStyle(.grouped)

            HStack {
                Button("Reset to My Usual") {
                    options = LaunchOptions()
                    customModel = false
                }
                Spacer()
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
                Button("Start Session", action: start)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .tint(Brand.violet)
            }
            .padding(.horizontal, 20).padding(.bottom, 16).padding(.top, 4)
        }
        .frame(width: 500, height: 720)
    }

    private var modelSelection: Binding<String> {
        Binding(
            get: { customModel ? "other" : options.model },
            set: { value in
                if value == "other" {
                    customModel = true
                    options.model = ""
                } else {
                    customModel = false
                    options.model = value
                }
            })
    }

    private func chooseFolder() {
        let open = NSOpenPanel()
        open.canChooseDirectories = true
        open.canChooseFiles = false
        open.directoryURL = URL(fileURLWithPath: folder)
        open.prompt = "Choose"
        if open.runModal() == .OK, let url = open.url { folder = url.path }
    }

    private func start() {
        // The first message and the session name belong to this launch only; the rest is remembered.
        var remembered = options
        remembered.prompt = ""
        remembered.name = ""
        if let data = try? JSONEncoder().encode(remembered) {
            UserDefaults.standard.set(data, forKey: Prefs.lastLaunchOptions)
        }
        store.setStyle(style, for: folder)
        store.newSession(in: URL(fileURLWithPath: folder), command: options.command)
        close()
    }
}
