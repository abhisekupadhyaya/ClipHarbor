import AppKit
import Carbon
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @ObservedObject var app: AppCoordinator
    @ObservedObject var library: Library
    let onboarding: Bool
    @State private var automatic = true
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var ignoreInput = ""
    @State private var recording: String?
    @State private var clearMode: Bool?
    @State private var token = ""
    @State private var tokenSaved = false

    var body: some View {
        Group {
            if onboarding {
                VStack(alignment: .leading, spacing: 18) {
                    Image(systemName: "square.on.square").font(.system(size: 35)).foregroundStyle(.teal)
                    Text("Welcome to Clip Harbor").font(.largeTitle.bold())
                    Text("Find an earlier copy and paste it into the app you’re using. Your history is stored on this Mac.")
                        .font(.title3).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Picker("Clipboard Capture", selection: $automatic) {
                        Text("Save eligible items as I copy").tag(true)
                        Text("Save only when I use Capture Clipboard").tag(false)
                    }.pickerStyle(.radioGroup)
                    Text("Pause anytime from the menu bar. Recognizable secrets are skipped by default.")
                        .font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    HStack {
                        Spacer()
                        Button("Continue") { app.finishOnboarding(automatic: automatic) }
                            .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    }
                }.padding(34)
            } else {
                TabView {
                    general.tabItem { Label("General", systemImage: "gearshape") }
                    capture.tabItem { Label("Capture", systemImage: "doc.on.clipboard") }
                    shelf.tabItem { Label("Shelf", systemImage: "rectangle.topthird.inset.filled") }
                    keys.tabItem { Label("Shortcuts", systemImage: "keyboard") }
                    integrations.tabItem { Label("Integrations", systemImage: "cloud") }
                }.padding(12)
            }
        }
    }

    private var general: some View {
        Form {
            Section("App") {
                Toggle("Launch at Login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in
                        let service = SMAppService.mainApp
                        guard enabled != (service.status == .enabled) else { return }
                        do {
                            if enabled { try service.register() } else { try service.unregister() }
                            if service.status == .requiresApproval { library.notice = "Approve Clip Harbor in Login Items." }
                        } catch { library.notice = "The launch-at-login setting could not be changed." }
                        launchAtLogin = service.status == .enabled || service.status == .requiresApproval
                    }
                Button("Enable Direct Paste…") { app.clipboard.requestAccessibility() }
                Text("Allow Clip Harbor in Privacy & Security → Accessibility to paste directly into other apps.")
                    .foregroundStyle(.secondary)
            }
            Section("History") {
                Picker("Keep clips for", selection: $library.preferences.retentionDays) {
                    ForEach([7, 15, 30, 90], id: \.self) { days in Text("\(days) days").tag(days) }
                    Text("Indefinitely").tag(0)
                }
                Toggle("Keep pinned clips and collection items", isOn: $library.preferences.preserveSaved)
                HStack {
                    Button("Clear Unpinned History…") { clearMode = false }
                    Button("Clear All History…", role: .destructive) { clearMode = true }
                }
            }
        }
        .formStyle(.grouped)
        .alert(clearMode == true ? "Clear All History?" : "Clear Unpinned History?",
               isPresented: Binding(get: { clearMode != nil }, set: { if !$0 { clearMode = nil } })) {
            Button("Clear History", role: .destructive) {
                let clearAll = clearMode == true
                library.delete(Set(library.clips.filter { clearAll || !$0.pinned }.map(\.id)))
                clearMode = nil
            }
            Button("Cancel", role: .cancel) { clearMode = nil }
        } message: { Text("Deleted clips are removed from local history. If iCloud sync is enabled, deletion syncs to your other Macs.") }
    }

    private var capture: some View {
        Form {
            Section("Clipboard") {
                Toggle("Capture automatically", isOn: $library.preferences.automatic)
                Toggle("Pause capture", isOn: $library.preferences.paused)
                Toggle("Skip recognizable secrets", isOn: $library.preferences.detectSensitive)
                Text("Detection is best effort. Use Pause or ignore an app when copying confidential information.")
                    .foregroundStyle(.secondary)
                Picker("Size limit", selection: $library.preferences.maxMegabytes) {
                    ForEach([1, 5, 10, 25, 50, 100, 250, 512], id: \.self) { size in Text("\(size) MB").tag(size) }
                }
                Menu("Choose Clip Types") {
                    ForEach(ClipKind.allCases.filter { $0 != .combined }) { type in
                        Toggle(type.rawValue, isOn: Binding(
                            get: { !library.preferences.skippedKinds.contains(type) },
                            set: { enabled in
                                if enabled { library.preferences.skippedKinds.remove(type) }
                                else { library.preferences.skippedKinds.insert(type) }
                            }))
                    }
                }
            }
            Section("Ignored Apps") {
                Button("Choose an App…") { chooseIgnoredApp() }
                HStack {
                    TextField("Bundle ID, e.g. com.example.app", text: $ignoreInput)
                    Button("Add") {
                        let bundleID = ignoreInput.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !bundleID.isEmpty else { return }
                        library.preferences.ignoredApps.insert(bundleID)
                        ignoreInput = ""
                    }.disabled(ignoreInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                ForEach(library.preferences.ignoredApps.sorted(), id: \.self) { id in
                    HStack {
                        Text(id)
                        Spacer()
                        Button("Remove") { library.preferences.ignoredApps.remove(id) }
                    }
                }
            }
            Section("Screenshots") {
                Toggle("Capture new screenshots and index their text", isOn: $library.preferences.screenshots)
                if library.preferences.screenshots {
                    Text(library.preferences.screenshotFolder ?? "Desktop · Standard macOS screenshot filenames")
                        .lineLimit(2).foregroundStyle(.secondary)
                    HStack {
                        Button("Choose Dedicated Folder…") { chooseScreenshotFolder() }
                        if library.preferences.screenshotFolder != nil {
                            Button("Use Desktop") { library.preferences.screenshotFolder = nil }
                        }
                    }
                    Text("A dedicated folder imports new images of supported formats. Existing images stay out of history.")
                        .foregroundStyle(.secondary)
                }
            }
        }.formStyle(.grouped)
    }

    private var shelf: some View {
        Form {
            Section("Top Shelf") {
                Toggle("Enable top shelf", isOn: $library.preferences.shelfEnabled)
                Toggle("Show when the pointer rests at the top edge", isOn: $library.preferences.shelfOnHover)
                    .disabled(!library.preferences.shelfEnabled)
                VStack(alignment: .leading) {
                    Slider(value: $library.preferences.shelfPosition, in: 0...1, step: 0.05) {
                        Text("Horizontal position")
                    }
                    HStack { Text("Left"); Spacer(); Text("Center"); Spacer(); Text("Right") }
                        .font(.caption).foregroundStyle(.secondary)
                }
                .disabled(!library.preferences.shelfEnabled)
                Picker("Clicking a clip", selection: $library.preferences.shelfClick) {
                    ForEach(["Preview", "Copy", "Paste"], id: \.self) { option in Text(option).tag(option) }
                }
                .disabled(!library.preferences.shelfEnabled)
                Text("The shelf opens below the menu bar on the screen under the pointer. Shift it left or right to suit your camera cutout.")
                    .foregroundStyle(.secondary)
                Button("Show Top Shelf") { app.toggleShelf() }.disabled(!library.preferences.shelfEnabled)
            }
        }.formStyle(.grouped)
    }

    private var keys: some View {
        Form {
            Section("Global Shortcuts") {
                HotkeySetting(name: "Quick Paste", action: "quick", library: library, recording: $recording)
                HotkeySetting(name: "Capture Clipboard", action: "capture", library: library, recording: $recording)
                HotkeySetting(name: "Toggle Top Shelf", action: "shelf", library: library, recording: $recording)
                ForEach([1, 2, 3, 4, 5, 6, 7, 8, 9, 0], id: \.self) { digit in
                    HotkeySetting(name: "Recent Clip \(digit == 0 ? 10 : digit)", action: "recent\(digit)",
                                  library: library, recording: $recording)
                }
                Button("Restore Default Shortcuts") { library.preferences.hotkeys = Hotkey.defaults; recording = nil }
                if !app.shortcutConflicts.isEmpty {
                    Text("Unavailable shortcuts: \(app.shortcutConflicts.joined(separator: ", "))")
                        .foregroundStyle(.orange)
                }
            }
            Section("Snippet Expansion") {
                Toggle("Expand saved shortcuts when I press Tab", isOn: $library.preferences.shortcutExpansion)
                Text("Set a shortcut like ;welcome on a clip in the Library. Expansion requires Accessibility and may require Input Monitoring.")
                    .foregroundStyle(.secondary)
                Button("Request Permissions…") {
                    app.clipboard.requestAccessibility()
                    _ = CGRequestListenEventAccess()
                }
            }
        }.formStyle(.grouped)
    }

    private var integrations: some View {
        Form {
            Section("iCloud") {
                Toggle("Sync history between Macs", isOn: $library.preferences.cloudSync)
                    .disabled(CloudService.containerIdentifier == nil)
                if CloudService.containerIdentifier == nil {
                    Text("iCloud needs a build signed with a configured CloudKit container.").foregroundStyle(.secondary)
                } else {
                    Text(library.cloudStatus).foregroundStyle(.secondary)
                    Button("Sync Now") { app.cloud.run() }.disabled(!library.preferences.cloudSync)
                }
            }
            Section("Dropbox") {
                SecureField("Dropbox access token", text: $token)
                HStack {
                    Button("Save Token") {
                        let value = token.trimmingCharacters(in: .whitespacesAndNewlines)
                        if DropboxService.storeToken(value) {
                            token = ""
                            tokenSaved = true
                        } else { library.notice = "The access token could not be saved to Keychain." }
                    }.disabled(token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if tokenSaved {
                        Button("Remove Token") {
                            if DropboxService.removeToken() { tokenSaved = false }
                            else { library.notice = "The access token could not be removed from Keychain." }
                        }
                    }
                }
                Text(tokenSaved ? "Access token saved in Keychain." : "Use a scoped Dropbox app token to create file-sharing links.")
                    .foregroundStyle(.secondary)
            }
            Section("Writing Tools") {
                Text("Choose Writing Tools Editor on a text clip. On supported Macs, select text and use Writing Tools from the system context menu.")
                    .foregroundStyle(.secondary)
            }
        }.formStyle(.grouped).onAppear { tokenSaved = DropboxService.token() != nil }
    }

    private func chooseIgnoredApp() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.applicationBundle]
        picker.allowsMultipleSelection = false
        picker.directoryURL = URL(fileURLWithPath: "/Applications")
        guard picker.runModal() == .OK, let url = picker.url, let bundle = Bundle(url: url)?.bundleIdentifier else { return }
        library.preferences.ignoredApps.insert(bundle)
    }

    private func chooseScreenshotFolder() {
        let picker = NSOpenPanel()
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        guard picker.runModal() == .OK, let url = picker.url else { return }
        library.preferences.screenshotFolder = url.path
    }
}

private struct HotkeySetting: View {
    let name: String
    let action: String
    @ObservedObject var library: Library
    @Binding var recording: String?

    var body: some View {
        HStack {
            Text(name)
            Spacer()
            if recording == action {
                KeyRecorder { key in
                    if let key {
                        guard !library.preferences.hotkeys.contains(where: {
                            $0.key != action && $0.value.code == key.code && $0.value.modifiers == key.modifiers
                        }) else {
                            library.notice = "That shortcut is already assigned."
                            return
                        }
                        library.preferences.hotkeys[action] = key
                    }
                    recording = nil
                }.frame(width: 145, height: 24)
            } else {
                Button(library.preferences.hotkeys[action]?.label ?? "Set Shortcut") { recording = action }
                if library.preferences.hotkeys[action] != nil {
                    Button("Disable") { library.preferences.hotkeys.removeValue(forKey: action) }
                }
            }
        }
    }
}

private struct KeyRecorder: NSViewRepresentable {
    let done: (Hotkey?) -> Void

    func makeNSView(context: Context) -> RecorderField {
        let field = RecorderField(labelWithString: "Press shortcut…")
        field.done = done
        field.alignment = .center
        DispatchQueue.main.async { field.window?.makeFirstResponder(field) }
        return field
    }

    func updateNSView(_ nsView: RecorderField, context: Context) { nsView.done = done }
}

private final class RecorderField: NSTextField {
    var done: ((Hotkey?) -> Void)?
    override var acceptsFirstResponder: Bool { true }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { done?(nil); return }
        let flags = event.modifierFlags
        guard !flags.intersection([.command, .control, .option]).isEmpty,
              let characters = event.charactersIgnoringModifiers, !characters.isEmpty,
              !(54...63).contains(event.keyCode) else { NSSound.beep(); return }
        var modifiers: UInt32 = 0
        var label = ""
        if flags.contains(.control) { modifiers |= UInt32(controlKey); label += "⌃" }
        if flags.contains(.option) { modifiers |= UInt32(optionKey); label += "⌥" }
        if flags.contains(.shift) { modifiers |= UInt32(shiftKey); label += "⇧" }
        if flags.contains(.command) { modifiers |= UInt32(cmdKey); label += "⌘" }
        let names: [UInt16: String] = [36: "Return", 48: "Tab", 49: "Space", 51: "Delete",
                                       123: "←", 124: "→", 125: "↓", 126: "↑"]
        label += names[event.keyCode] ?? characters.uppercased()
        done?(Hotkey(code: UInt32(event.keyCode), modifiers: modifiers, label: label))
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self else { return super.performKeyEquivalent(with: event) }
        keyDown(with: event)
        return true
    }
}

struct WritingView: View {
    @ObservedObject var library: Library
    let clip: Clip
    let initial: String
    let close: () -> Void
    @State private var draft = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(clip.title).font(.headline).lineLimit(1)
            Text("Select text and open Writing Tools from the context menu on a supported Mac.")
                .foregroundStyle(.secondary)
            NativeEditor(text: $draft).border(.quaternary)
            HStack {
                Spacer()
                Button("Close", action: close)
                Button("Save as New Clip") {
                    library.saveText(draft, title: "Edited · \(clip.title)")
                    close()
                }.buttonStyle(.borderedProminent).disabled(draft.isEmpty || draft == initial)
            }
        }.padding(16).onAppear { draft = initial }
    }
}

private struct NativeEditor: NSViewRepresentable {
    @Binding var text: String
    func makeCoordinator() -> Bridge { Bridge(text: $text) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        if let field = scroll.documentView as? NSTextView {
            field.isRichText = false
            field.isEditable = true
            field.allowsUndo = true
            field.font = .systemFont(ofSize: 14)
            field.textContainerInset = .init(width: 9, height: 10)
            field.delegate = context.coordinator
            field.string = text
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.text = $text
        if let field = scroll.documentView as? NSTextView, field.string != text { field.string = text }
    }

    final class Bridge: NSObject, NSTextViewDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }
        func textDidChange(_ notification: Notification) {
            if let view = notification.object as? NSTextView { text.wrappedValue = view.string }
        }
    }
}
