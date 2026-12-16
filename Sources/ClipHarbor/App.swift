import AppKit
import SwiftUI
import Combine
import UserNotifications
import ServiceManagement

@main
@MainActor
enum ClipHarborApp {
    static func main() {
        let app = NSApplication.shared
        let coordinator = AppCoordinator()
        app.delegate = coordinator
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(coordinator) { app.run() }
    }
}

final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class QuickSession: ObservableObject {
    @Published var query = "" { didSet { if query != oldValue { selected = 0; preview = false } } }
    @Published var selected = 0
    @Published var preview = false
    var target: NSRunningApplication?

    func reset(target: NSRunningApplication?) {
        self.target = target
        query = ""
        selected = 0
        preview = false
    }
}

@MainActor
final class AppCoordinator: NSObject, NSApplicationDelegate, NSWindowDelegate, UNUserNotificationCenterDelegate {
    let library = Library()
    lazy var clipboard = ClipboardService(library: library)
    lazy var screenshots = ScreenshotService(library: library)
    lazy var expansion = ExpansionService(library: library)
    lazy var cloud = CloudService(library: library)
    let shortcuts = ShortcutService()
    let quick = QuickSession()
    private let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private var quickPanel: KeyPanel?
    private var shelfPanel: KeyPanel?
    private var libraryWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var toastPanel: NSPanel?
    private var toastTask: Task<Void, Never>?
    private var keyMonitor: Any?
    private var timer: Timer?
    private var subscriptions: Set<AnyCancellable> = []
    private var lastExternalApp: NSRunningApplication?
    private var previousPreferences: Preferences?
    private var activationObserver: NSObjectProtocol?
    private var shelfOpenedByHover = false
    private var lastHoverMouse = CGPoint(x: -10000, y: -10000)
    private var hoverBegan: Date?
    private var enteredHoverShelf = false
    private var hoverOpenedAt = Date.distantPast
    private var nextPrune = Date.distantPast
    private var nextReminderCheck = Date.distantPast
    private var nextCloudCheck = Date.distantPast
    private var isTerminating = false
    @Published var shortcutConflicts: [String] = []
    @Published var requestedClip: UUID?

    func applicationDidFinishLaunching(_ notification: Notification) {
        lastExternalApp = NSWorkspace.shared.frontmostApplication
        status.button?.image = NSImage(systemSymbolName: "square.on.square", accessibilityDescription: "Clip Harbor")
        status.button?.image?.isTemplate = true
        configureMenu()
        if Bundle.main.bundleURL.pathExtension == "app" {
            UNUserNotificationCenter.current().delegate = self
        }
        shortcuts.onAction = { [weak self] in self?.handleShortcut($0) }
        library.$preferences.dropFirst().sink { [weak self] preferences in
            self?.applyPreferences(preferences)
        }.store(in: &subscriptions)
        library.$notice.sink { [weak self] message in
            guard !message.isEmpty else { return }
            self?.showToast(message)
        }.store(in: &subscriptions)
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                MainActor.assumeIsolated {
                    guard let self, let active = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                          active.processIdentifier != self.lastExternalApp?.processIdentifier else { return }
                    self.clipboard.sample(source: self.lastExternalApp)
                    if active.processIdentifier != ProcessInfo.processInfo.processIdentifier { self.lastExternalApp = active }
                    self.library.fireReminders(for: active.bundleIdentifier)
                }
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated { self?.handleKey(event) == true ? nil : event }
        }
        clipboard.start()
        timer = Timer(timeInterval: 0.15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        if let timer { RunLoop.main.add(timer, forMode: .common) }
        applyPreferences(library.preferences)
        if !library.preferences.configured { openSettings(onboarding: true) }
    }

    func applicationWillTerminate(_ notification: Notification) {
        isTerminating = true
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver) }
        timer?.invalidate()
        shortcuts.stop()
        _ = expansion.configure(active: false)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if library.preferences.configured { openLibrary() } else { openSettings(onboarding: true) }
        return false
    }

    private func applyPreferences(_ preferences: Preferences) {
        if let previousPreferences, previousPreferences.paused != preferences.paused
            || previousPreferences.automatic != preferences.automatic
            || previousPreferences.configured != preferences.configured {
            clipboard.resetBaseline()
            screenshots.resetBaseline()
        }
        previousPreferences = preferences
        shortcutConflicts = shortcuts.register(preferences.configured ? preferences.hotkeys : [:])
        if !preferences.shelfEnabled { closeShelf() }
        if !preferences.shelfOnHover && shelfOpenedByHover { closeShelf() }
        let expansionEnabled = preferences.configured && preferences.shortcutExpansion && !preferences.paused
        if !expansion.configure(active: expansionEnabled) {
            library.notice = "Enable Accessibility and Input Monitoring, then toggle snippet expansion again."
        }
        status.button?.image = NSImage(systemSymbolName: preferences.paused ? "pause.circle" : "square.on.square",
                                       accessibilityDescription: preferences.paused ? "Clip Harbor, paused" : "Clip Harbor")
        status.button?.image?.isTemplate = true
        configureMenu(preferences)
        if !preferences.cloudSync { cloud.stop() }
        nextCloudCheck = .distantPast
        nextPrune = .distantPast
    }

    private func configureMenu(_ preferences: Preferences? = nil) {
        let prefs = preferences ?? library.preferences
        let menu = NSMenu()
        func add(_ title: String, _ selector: Selector, enabled: Bool = true, key: String = "") {
            let item = NSMenuItem(title: title, action: selector, keyEquivalent: key)
            item.target = self
            item.isEnabled = enabled
            menu.addItem(item)
        }
        menu.autoenablesItems = false
        add("Quick Paste", #selector(menuQuick), enabled: prefs.configured)
        add("Toggle Top Shelf", #selector(menuShelf), enabled: prefs.configured && prefs.shelfEnabled)
        add("Open Library", #selector(menuLibrary), enabled: prefs.configured)
        add("Open Last Reminder", #selector(menuReminder), enabled: library.defaults.string(forKey: "lastReminder") != nil)
        menu.addItem(.separator())
        add("Capture Clipboard", #selector(menuCapture), enabled: prefs.configured && !prefs.paused)
        add(prefs.paused ? "Resume Capture" : "Pause Capture", #selector(menuPause), enabled: prefs.configured)
        add("Settings…", #selector(menuSettings), key: ",")
        menu.addItem(.separator())
        add("Quit Clip Harbor", #selector(menuQuit), key: "q")
        status.menu = menu
    }

    @objc private func menuQuick() { toggleQuick() }
    @objc private func menuShelf() { toggleShelf() }
    @objc private func menuLibrary() { openLibrary() }
    @objc private func menuSettings() { openSettings(onboarding: !library.preferences.configured) }
    @objc private func menuCapture() { clipboard.manualCapture() }
    @objc private func menuPause() { library.preferences.paused.toggle() }
    @objc private func menuQuit() { NSApp.terminate(nil) }
    @objc private func menuReminder() {
        if let id = library.defaults.string(forKey: "lastReminder").flatMap(UUID.init(uuidString:)) {
            openLibrary(selecting: id)
        }
    }

    private func currentTarget() -> NSRunningApplication? {
        if let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            lastExternalApp = app
            return app
        }
        return lastExternalApp
    }

    private func handleShortcut(_ action: String) {
        switch action {
        case "quick": toggleQuick()
        case "capture": clipboard.manualCapture()
        case "shelf": toggleShelf()
        default:
            guard let digit = action.last?.wholeNumberValue else { return }
            let index = digit == 0 ? 9 : digit - 1
            guard library.clips.indices.contains(index) else { return }
            let target = quickPanel?.isVisible == true ? quick.target : currentTarget()
            dismissQuick()
            closeShelf()
            clipboard.paste(library.clips[index], to: target)
        }
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        if let shelfPanel, shelfPanel.isVisible, event.window == shelfPanel, event.keyCode == 53 {
            closeShelf()
            return true
        }
        guard event.window == quickPanel, quickPanel?.isVisible == true else { return false }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let results = quickResults
        switch event.keyCode {
        case 53: dismissQuick(restoreFocus: true)
        case 125 where flags.isEmpty: quick.selected = min(max(0, results.count - 1), quick.selected + 1)
        case 126 where flags.isEmpty: quick.selected = max(0, quick.selected - 1)
        case 36, 76:
            if let clip = selectedQuickClip {
                if flags.contains(.command) { copyFromQuick(clip, plain: flags.contains(.shift)) }
                else { pasteFromQuick(clip, plain: flags.contains(.shift)) }
            }
        case 35 where flags.contains(.command): quick.preview.toggle()
        default: return false
        }
        return true
    }

    var quickResults: [Clip] {
        Array(library.results(query: quick.query, kind: nil, source: nil, collection: nil, pinned: false).prefix(150))
    }

    var selectedQuickClip: Clip? {
        let matches = quickResults
        guard !matches.isEmpty else { return nil }
        return matches[min(quick.selected, matches.count - 1)]
    }

    func toggleQuick() {
        guard library.preferences.configured else { openSettings(onboarding: true); return }
        if quickPanel?.isVisible == true { dismissQuick(restoreFocus: true); return }
        closeShelf()
        quick.reset(target: currentTarget())
        let screen = pointerScreen
        let panel = quickPanel ?? makePanel(size: NSSize(width: 570, height: 442), nonActivating: false)
        panel.contentView = NSHostingView(rootView: QuickView(app: self, library: library, session: quick))
        panel.title = "Quick Paste"
        quickPanel = panel
        if let frame = screen?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: frame.midX - panel.frame.width / 2, y: frame.maxY - panel.frame.height - 50))
        }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    private func dismissQuick(restoreFocus: Bool = false) {
        guard quickPanel?.isVisible == true else { return }
        quickPanel?.orderOut(nil)
        if restoreFocus { quick.target?.activate(options: []) }
    }

    func pasteFromQuick(_ clip: Clip, plain: Bool = false) {
        let destination = quick.target
        dismissQuick()
        clipboard.paste(clip, to: destination, plain: plain)
    }

    func copyFromQuick(_ clip: Clip, plain: Bool = false) {
        if clipboard.copy(clip, plain: plain) != nil { dismissQuick(restoreFocus: true) }
    }

    private var pointerScreen: NSScreen? {
        NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
    }

    private func makePanel(size: NSSize, nonActivating: Bool) -> KeyPanel {
        var style: NSWindow.StyleMask = [.borderless]
        if nonActivating { style.insert(.nonactivatingPanel) }
        let panel = KeyPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: style, backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.delegate = self
        return panel
    }

    func toggleShelf() {
        if shelfPanel?.isVisible == true { closeShelf(); return }
        showShelf(on: pointerScreen, hover: false)
    }

    private func showShelf(on screen: NSScreen?, hover: Bool) {
        guard library.preferences.configured, library.preferences.shelfEnabled, let screen else { return }
        if quickPanel?.isVisible == true {
            if hover { return }
            dismissQuick(restoreFocus: true)
        }
        let width = min(760, screen.visibleFrame.width - 18)
        let height: CGFloat = 238
        let screenFrame = screen.visibleFrame
        let offset = CGFloat(library.preferences.shelfPosition) * (screenFrame.width - width - 16)
        let frame = NSRect(x: screenFrame.minX + 8 + offset, y: screenFrame.maxY - height - 6, width: width, height: height)
        let panel = shelfPanel ?? makePanel(size: frame.size, nonActivating: true)
        panel.title = "Top Shelf"
        panel.contentView = NSHostingView(rootView: ShelfView(app: self, library: library))
        panel.setFrame(frame, display: true)
        shelfPanel = panel
        shelfOpenedByHover = hover
        enteredHoverShelf = false
        hoverOpenedAt = .now
        if hover { panel.orderFrontRegardless() } else { panel.makeKeyAndOrderFront(nil) }
    }

    func closeShelf() {
        shelfPanel?.orderOut(nil)
        shelfOpenedByHover = false
        hoverBegan = nil
    }

    func useFromShelf(_ clip: Clip, paste: Bool) {
        if paste {
            let target = currentTarget()
            closeShelf()
            clipboard.paste(clip, to: target)
        } else if clipboard.copy(clip) != nil {
            library.notice = "Clip copied."
        }
    }

    private func tick() {
        guard !isTerminating else { return }
        let now = Date()
        screenshots.scan()
        if now >= nextReminderCheck {
            nextReminderCheck = now.addingTimeInterval(10)
            library.fireReminders(dates: true)
            configureMenu()
        }
        if now >= nextPrune {
            nextPrune = now.addingTimeInterval(3600)
            library.prune()
        }
        if library.preferences.cloudSync, now >= nextCloudCheck {
            nextCloudCheck = now.addingTimeInterval(120)
            cloud.run()
        }
        hoverTick(at: now)
    }

    private func hoverTick(at now: Date) {
        guard library.preferences.configured, library.preferences.shelfEnabled, library.preferences.shelfOnHover else { return }
        let pointer = NSEvent.mouseLocation
        guard let screen = pointerScreen else { return }
        let frame = screen.frame
        let unavailableTop = frame.maxY - screen.visibleFrame.maxY
        let center = frame.minX + frame.width * CGFloat(0.12 + 0.76 * library.preferences.shelfPosition)
        let nearEdge = abs(pointer.x - center) <= 75 && pointer.y >= frame.maxY - max(5, min(12, unavailableTop))
        if shelfOpenedByHover, let panel = shelfPanel, panel.isVisible {
            let inside = panel.frame.insetBy(dx: -14, dy: -12).contains(pointer)
            if inside { enteredHoverShelf = true }
            if !inside && !nearEdge && (enteredHoverShelf || now.timeIntervalSince(hoverOpenedAt) > 1.0) { closeShelf() }
        } else if shelfPanel?.isVisible != true, nearEdge {
            if hoverBegan == nil || abs(pointer.x - lastHoverMouse.x) > 12 { hoverBegan = now }
            if let began = hoverBegan, now.timeIntervalSince(began) > 0.45 { showShelf(on: screen, hover: true) }
        } else {
            hoverBegan = nil
        }
        lastHoverMouse = pointer
    }

    func openLibrary(selecting id: UUID? = nil) {
        dismissQuick()
        closeShelf()
        if libraryWindow == nil {
            libraryWindow = makeWindow("Clip Harbor", width: 1050, height: 680)
            libraryWindow?.contentView = NSHostingView(rootView: LibraryView(app: self, library: library))
            libraryWindow?.minSize = NSSize(width: 870, height: 510)
        }
        requestedClip = id
        NSApp.activate(ignoringOtherApps: true)
        libraryWindow?.makeKeyAndOrderFront(nil)
    }

    func openSettings(onboarding: Bool = false) {
        dismissQuick()
        closeShelf()
        if settingsWindow == nil {
            settingsWindow = makeWindow("Clip Harbor Settings", width: 630, height: 560)
            settingsWindow?.minSize = NSSize(width: 590, height: 490)
        }
        settingsWindow?.contentView = NSHostingView(rootView: SettingsView(app: self, library: library, onboarding: onboarding))
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    func finishOnboarding(automatic: Bool) {
        library.preferences.automatic = automatic
        library.preferences.configured = true
        settingsWindow?.close()
        openLibrary()
    }

    func showWriting(_ clip: Clip) {
        guard let text = library.payload(for: clip)?.texts.joined(separator: "\n"), !text.isEmpty else {
            library.notice = "This clip has no editable text."
            return
        }
        let window = makeWindow("Writing Tools", width: 640, height: 440)
        window.contentView = NSHostingView(rootView: WritingView(library: library, clip: clip, initial: text, close: { [weak window] in window?.close() }))
        window.isReleasedWhenClosed = false
        writingWindows.append(window)
        window.delegate = self
        window.makeKeyAndOrderFront(nil)
    }
    private var writingWindows: [NSWindow] = []

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        writingWindows.removeAll { $0 === window }
    }

    func windowDidResignKey(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === quickPanel, !NSApp.isActive {
            dismissQuick()
        }
    }

    private func makeWindow(_ title: String, width: CGFloat, height: CGFloat) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = title
        window.isReleasedWhenClosed = false
        window.center()
        return window
    }

    private func showToast(_ message: String) {
        toastTask?.cancel()
        let panel = toastPanel ?? makePanel(size: NSSize(width: 365, height: 74), nonActivating: true)
        panel.ignoresMouseEvents = true
        panel.contentView = NSHostingView(rootView:
            Text(message).font(.callout.weight(.medium)).multilineTextAlignment(.center)
                .padding(14).frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16)))
        if let frame = pointerScreen?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: frame.maxX - panel.frame.width - 18, y: frame.minY + 18))
        }
        toastPanel = panel
        panel.orderFrontRegardless()
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            if !Task.isCancelled { panel.orderOut(nil) }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let id = UUID(uuidString: response.notification.request.identifier)
        Task { @MainActor in self.openLibrary(selecting: id) }
        completionHandler()
    }
}

extension AppCoordinator: ObservableObject {}
