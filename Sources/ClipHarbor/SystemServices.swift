import AppKit
import Carbon
import Foundation
import ServiceManagement
import UniformTypeIdentifiers

@MainActor
final class ClipboardService {
    let library: Library
    private let board = NSPasteboard.general
    private var change: Int
    private var timer: Timer?
    private var pasteTask: Task<Void, Never>?

    init(library: Library) {
        self.library = library
        change = NSPasteboard.general.changeCount
    }

    func start() {
        timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sample() }
        }
        if let timer { RunLoop.main.add(timer, forMode: .common) }
    }

    func resetBaseline() { change = board.changeCount }

    func sample(source: NSRunningApplication? = nil) {
        let count = board.changeCount
        guard count != change else { return }
        change = count
        guard library.preferences.automatic else { return }
        capture(at: count, source: source)
    }

    func manualCapture() {
        change = board.changeCount
        capture(at: change, source: nil)
    }

    private func capture(at count: Int, source sourceOverride: NSRunningApplication?) {
        let prefs = library.preferences
        let source = sourceOverride ?? NSWorkspace.shared.frontmostApplication
        let bundle = source?.bundleIdentifier
        guard prefs.configured, !prefs.paused, !IsSecureEventInputEnabled(),
              bundle.map({ !prefs.ignoredApps.contains($0) }) ?? true,
              let payload = ClipPayload.read(board, limit: library.captureByteLimit),
              board.changeCount == count else { return }
        let time = Date()
        Task { await library.capture(payload, source: source, at: time) }
    }

    @discardableResult
    func copy(_ clip: Clip, plain: Bool = false) -> Int? {
        guard let payload = library.payload(for: clip) else {
            library.notice = "The clip’s contents could not be loaded."
            return nil
        }
        guard !payload.fileURLs.contains(where: { !FileManager.default.fileExists(atPath: $0.path) }) || plain else {
            library.notice = "An original file has moved or is unavailable."
            return nil
        }
        let joinText = clip.kind == .combined && payload.items.allSatisfy { item in
            let nonText = [NSPasteboard.PasteboardType.fileURL.rawValue, UTType.png.identifier,
                           UTType.tiff.identifier, UTType.jpeg.identifier, UTType.svg.identifier,
                           UTType.pdf.identifier, UTType.heic.identifier, UTType.gif.identifier]
            return payload.plainText(in: item) != nil && !item.contains { nonText.contains($0.type) }
        }
        return write(payload.pasteboardItems(plain: plain || joinText))
    }

    @discardableResult
    func copyText(_ text: String) -> Int? {
        write(ClipPayload.text(text).pasteboardItems(plain: false))
    }

    private func write(_ items: [NSPasteboardItem]) -> Int? {
        guard !items.isEmpty else { library.notice = "This clip has no text to copy."; return nil }
        board.clearContents()
        let written = board.writeObjects(items)
        change = board.changeCount
        guard written else { library.notice = "Could not update the clipboard."; return nil }
        return change
    }

    func paste(_ clip: Clip, to target: NSRunningApplication?, plain: Bool = false) {
        pasteTask?.cancel()
        guard let written = copy(clip, plain: plain) else { return }
        pasteTask = Task {
            guard AXIsProcessTrusted(), let target, !target.isTerminated else {
                library.notice = "Clip copied. Press ⌘V in the destination."
                return
            }
            target.activate(options: [])
            for _ in 0..<12 {
                try? await Task.sleep(nanoseconds: 25_000_000)
                guard !Task.isCancelled else { return }
                guard board.changeCount == written else {
                    library.notice = "The clipboard changed before the clip could be pasted."
                    return
                }
                if NSWorkspace.shared.frontmostApplication?.processIdentifier == target.processIdentifier {
                    guard !IsSecureEventInputEnabled() else { break }
                    postKey(9, flags: .maskCommand)
                    return
                }
            }
            library.notice = "Clip copied. Press ⌘V in the destination."
        }
    }

    func requestAccessibility() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }
}

private let generatedEventTag: Int64 = 0x4348_4152

private func postKey(_ key: CGKeyCode, flags: CGEventFlags = []) {
    for isDown in [true, false] {
        guard let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: isDown) else { continue }
        event.flags = flags
        event.setIntegerValueField(.eventSourceUserData, value: generatedEventTag)
        event.post(tap: .cghidEventTap)
    }
}

@MainActor
final class ShortcutService {
    private var handler: EventHandlerRef?
    private var references: [EventHotKeyRef] = []
    private var actions: [UInt32: String] = [:]
    private var activeKeys: [String: Hotkey]?
    var conflicts: [String] = []
    var onAction: ((String) -> Void)?
    let labels = ["quick": "Quick Paste", "capture": "Capture Clipboard", "shelf": "Toggle Shelf"]

    func register(_ keys: [String: Hotkey]) -> [String] {
        if activeKeys == keys { return conflicts }
        activeKeys = keys
        references.forEach { UnregisterEventHotKey($0) }
        references.removeAll()
        actions.removeAll()
        conflicts.removeAll()
        if handler == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            let context = Unmanaged.passUnretained(self).toOpaque()
            let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
                guard let event, let context else { return OSStatus(eventNotHandledErr) }
                var identifier = EventHotKeyID()
                let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &identifier)
                guard status == noErr, identifier.signature == 0x43484152 else { return OSStatus(eventNotHandledErr) }
                let id = identifier.id
                MainActor.assumeIsolated {
                    let service = Unmanaged<ShortcutService>.fromOpaque(context).takeUnretainedValue()
                    if let action = service.actions[id] { service.onAction?(action) }
                }
                return noErr
            }, 1, &spec, context, &handler)
            if status != noErr {
                activeKeys = nil
                return ["macOS did not register global shortcuts."]
            }
        }
        for (offset, entry) in keys.sorted(by: { $0.key < $1.key }).enumerated() {
            let identifier = EventHotKeyID(signature: 0x43484152, id: UInt32(offset + 1))
            var reference: EventHotKeyRef?
            let status = RegisterEventHotKey(entry.value.code, entry.value.modifiers, identifier,
                                             GetApplicationEventTarget(), 0, &reference)
            if status == noErr, let reference {
                references.append(reference)
                actions[identifier.id] = entry.key
            } else {
                let name = labels[entry.key] ?? "Recent Clip \(entry.key.last.map(String.init) ?? "")"
                conflicts.append("\(name) — \(entry.value.label)")
            }
        }
        return conflicts
    }

    func stop() {
        references.forEach { UnregisterEventHotKey($0) }
        references.removeAll()
        if let handler { RemoveEventHandler(handler) }
        handler = nil
        activeKeys = nil
    }
}

@MainActor
final class ExpansionService {
    private let library: Library
    private var port: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var buffer = ""
    private var process: pid_t?
    private var pending: Task<Void, Never>?

    init(library: Library) { self.library = library }

    func configure(active: Bool) -> Bool {
        if !active {
            if let source = runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
            if let port { CFMachPortInvalidate(port) }
            port = nil
            runLoopSource = nil
            buffer = ""
            pending?.cancel()
            return true
        }
        if port != nil { return true }
        let mask = (CGEventMask(1) << CGEventType.keyDown.rawValue)
            | (CGEventMask(1) << CGEventType.leftMouseDown.rawValue)
            | (CGEventMask(1) << CGEventType.rightMouseDown.rawValue)
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: mask, callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                return MainActor.assumeIsolated {
                    let service = Unmanaged<ExpansionService>.fromOpaque(context).takeUnretainedValue()
                    return service.handle(type, event: event) ? nil : Unmanaged.passUnretained(event)
                }
            }, userInfo: context), let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else { return false }
        port = tap
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    private func handle(_ type: CGEventType, event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            buffer = ""
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
            return false
        }
        guard event.getIntegerValueField(.eventSourceUserData) != generatedEventTag else { return false }
        if type != .keyDown { buffer = ""; return false }
        let target = NSWorkspace.shared.frontmostApplication
        let bundle = target?.bundleIdentifier
        if process != target?.processIdentifier { buffer = ""; process = target?.processIdentifier }
        guard library.preferences.shortcutExpansion, !library.preferences.paused, !IsSecureEventInputEnabled(),
              let bundle, bundle != Bundle.main.bundleIdentifier,
              !library.preferences.ignoredApps.contains(bundle),
              event.flags.intersection([.maskCommand, .maskControl, .maskAlternate]).isEmpty,
              let characters = NSEvent(cgEvent: event)?.characters else { buffer = ""; return false }

        if characters == " " || characters == "\t" || characters == "\r" {
            let trigger = buffer
            buffer = ""
            guard let clip = library.clips.first(where: { $0.shortcut == trigger }),
                  let text = library.payload(for: clip)?.texts.joined(separator: "\n"),
                  !text.isEmpty, text.utf16.count <= 4096,
                  let pid = target?.processIdentifier else { return false }
            // Expand on Tab only. Space and Return retain their normal behavior.
            guard characters == "\t" else { return false }
            pending?.cancel()
            pending = Task {
                guard !Task.isCancelled, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                      !IsSecureEventInputEnabled(), library.preferences.shortcutExpansion,
                      !library.preferences.paused, !library.preferences.ignoredApps.contains(bundle),
                      library.clip(clip.id)?.shortcut == trigger,
                      let output = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true),
                      let up = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false) else { return }
                let units = Array(text.utf16)
                units.withUnsafeBufferPointer {
                    output.keyboardSetUnicodeString(stringLength: $0.count, unicodeString: $0.baseAddress)
                    up.keyboardSetUnicodeString(stringLength: $0.count, unicodeString: $0.baseAddress)
                }
                output.setIntegerValueField(.eventSourceUserData, value: generatedEventTag)
                up.setIntegerValueField(.eventSourceUserData, value: generatedEventTag)
                for _ in trigger { postKey(51) }
                output.post(tap: .cghidEventTap)
                up.post(tap: .cghidEventTap)
            }
            return true
        }
        if characters == ";" { buffer = ";"; return false }
        if !buffer.isEmpty, buffer.count < 31,
           characters.range(of: #"^[a-zA-Z0-9_-]$"#, options: .regularExpression) != nil {
            buffer += characters
        } else {
            buffer = ""
        }
        return false
    }
}

@MainActor
final class ScreenshotService {
    private struct Sample: Equatable {
        let size: Int
        let modified: Date
    }
    private let library: Library
    private var folder: URL?
    private var known: [URL: Sample] = [:]
    private var waiting: [URL: Sample] = [:]
    private var lastScan = Date.distantPast
    private var initializing = true

    init(library: Library) { self.library = library }

    func resetBaseline() {
        waiting.removeAll()
        initializing = true
        lastScan = .distantPast
    }

    func scan() {
        let prefs = library.preferences
        guard prefs.configured, prefs.screenshots else {
            folder = nil
            known.removeAll()
            waiting.removeAll()
            initializing = true
            return
        }
        guard Date().timeIntervalSince(lastScan) >= 1.5 else { return }
        lastScan = Date()
        let chosen = prefs.screenshotFolder
        let defaultFolder = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
        guard let url = chosen.map({ URL(fileURLWithPath: $0, isDirectory: true) }) ?? defaultFolder else { return }
        if folder != url {
            folder = url
            initializing = true
            waiting.removeAll()
        }
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey, .isSymbolicLinkKey]
        guard let files = try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: Array(keys),
                                                                       options: [.skipsHiddenFiles]) else { return }
        var samples: [URL: Sample] = [:]
        var pending: [URL: Sample] = [:]
        for file in files {
            guard let type = UTType(filenameExtension: file.pathExtension),
                  [.png, .jpeg, .tiff, .heic, .gif].contains(type),
                  chosen != nil || file.lastPathComponent.range(of: #"(?i)^(screenshot|screen shot|screen capture)"#, options: .regularExpression) != nil,
                  let values = try? file.resourceValues(forKeys: keys), values.isRegularFile == true,
                  values.isSymbolicLink != true, let size = values.fileSize, let modified = values.contentModificationDate else { continue }
            let version = Sample(size: size, modified: modified)
            guard !initializing, !prefs.paused, known[file] != version || waiting[file] != nil else {
                samples[file] = version
                continue
            }
            guard waiting[file] == version, size > 0 else {
                pending[file] = version
                samples[file] = version
                continue
            }
            samples[file] = version
            guard !prefs.skippedKinds.contains(.screenshot), size <= library.captureByteLimit,
                  let data = try? Data(contentsOf: file), data.count <= library.captureByteLimit else { continue }
            let payload = ClipPayload(items: [[Representation(type: type.identifier, data: data)]])
            Task { await library.capture(payload, source: nil, screenshotName: file.lastPathComponent, at: modified) }
        }
        known = samples
        waiting = pending
        initializing = false
    }
}
