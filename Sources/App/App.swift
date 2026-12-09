import AppKit
import ApplicationServices
import Carbon.HIToolbox
import os
import ServiceManagement

private let log = Logger(subsystem: "dev.rander.clipswift", category: "runtime")

private let eventCallback: CGEventTapCallBack = { _, type, event, context in
    if let context {
        Unmanaged<ClipApp>.fromOpaque(context).takeUnretainedValue().observe(type, event)
    }
    return Unmanaged.passUnretained(event)
}

final class ClipApp: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let defaults = UserDefaults.standard
    private let trackpad = Trackpad.shared
    private var statusItem: NSStatusItem?
    private let menu = NSMenu()
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var observations: [NSObjectProtocol] = []
    private var pending: DispatchWorkItem?
    private var copyEpoch: UInt64 = 0
    private var press: (position: CGPoint, pid: pid_t)?
    private var sleeping = false
    private var inactive = false
    private var menuOpen = false
    private var lastApp: NSRunningApplication?
    private let excluded: Set<String> = [
        "com.apple.finder", "com.apple.loginwindow", "com.apple.SecurityAgent",
        "com.apple.Passwords", "com.agilebits.onepassword7", "com.1password.1password",
        "com.bitwarden.desktop", "org.keepassxc.keepassxc"
    ]
    private var copyEnabled: Bool { defaults.bool(forKey: "copyEnabled") }
    private var pasteEnabled: Bool { defaults.bool(forKey: "pasteEnabled") }
    private var heuristicApps: Set<String> { Set(defaults.stringArray(forKey: "heuristicApps") ?? []) }
    private var active: Bool { !sleeping && !inactive && !menuOpen }

    func applicationDidFinishLaunching(_ notification: Notification) {
        defaults.register(defaults: ["copyEnabled": true, "pasteEnabled": true])
        lastApp = foreground()
        trackpad.onSwipe = { [weak self] in self?.paste() }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem?.button {
            button.image = NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: "ClipSwift")
            if button.image == nil { button.title = "CS" }
        }
        menu.delegate = self
        statusItem?.menu = menu
        let center = NSWorkspace.shared.notificationCenter
        func observe(_ name: Notification.Name, _ action: @escaping (ClipApp) -> Void) {
            observations.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                if let self { action(self) }
            })
        }
        observe(NSWorkspace.didActivateApplicationNotification) { app in
            app.lastApp = app.foreground() ?? app.lastApp
            app.cancelCopy(); app.press = nil; app.trackpad.cancel()
        }
        observe(NSWorkspace.willSleepNotification) { app in
            app.sleeping = true; app.reconcile()
        }
        observe(NSWorkspace.didWakeNotification) { app in
            app.sleeping = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak app] in app?.reconcile() }
        }
        observe(NSWorkspace.sessionDidResignActiveNotification) { app in
            app.inactive = true; app.reconcile()
        }
        observe(NSWorkspace.sessionDidBecomeActiveNotification) { app in
            app.inactive = false; app.reconcile()
        }
        reconcile()
        rebuildMenu()
    }

    func applicationWillTerminate(_ notification: Notification) {
        cancelCopy(); stopTap(); trackpad.stop()
        for token in observations { NSWorkspace.shared.notificationCenter.removeObserver(token) }
    }

    private func foreground() -> NSRunningApplication? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              let id = app.bundleIdentifier, id != Bundle.main.bundleIdentifier,
              !excluded.contains(id) else { return nil }
        return app
    }

    private func reconcile() {
        cancelCopy(); press = nil
        guard !sleeping, !inactive, AXIsProcessTrusted(), CGPreflightListenEventAccess() else {
            stopTap(); trackpad.stop(); return
        }
        if copyEnabled { startTap() } else { stopTap() }
        if pasteEnabled { trackpad.start() } else { trackpad.stop() }
    }

    private func startTap() {
        guard tap == nil else { return }
        // No mouse-move or ordinary typing stream. Only selection candidates.
        let mask = (1 << CGEventType.leftMouseDown.rawValue)
            | (1 << CGEventType.leftMouseUp.rawValue)
            | (1 << CGEventType.keyUp.rawValue)
        guard let newTap = CGEvent.tapCreate(tap: .cgSessionEventTap,
            place: .headInsertEventTap, options: .listenOnly,
            eventsOfInterest: CGEventMask(mask), callback: eventCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return }
        guard let newSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, newTap, 0) else {
            CFMachPortInvalidate(newTap); return
        }
        tap = newTap; source = newSource
        CFRunLoopAddSource(CFRunLoopGetMain(), newSource, .commonModes)
        CGEvent.tapEnable(tap: newTap, enable: true)
    }

    private func stopTap() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil; source = nil
    }

    fileprivate func observe(_ type: CGEventType, _ event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            cancelCopy(); press = nil
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        guard active, copyEnabled else { return }
        // Ignore synthetic events, including our own Cmd+C / Cmd+V.
        guard event.getIntegerValueField(.eventSourceUnixProcessID) == 0,
              event.getIntegerValueField(.eventSourceUserData) != Selection.syntheticTag else { return }
        switch type {
        case .leftMouseDown:
            cancelCopy()
            press = foreground().map { (event.location, $0.processIdentifier) }
        case .leftMouseUp:
            defer { press = nil }
            guard let press, foreground()?.processIdentifier == press.pid else { return }
            let dx = event.location.x - press.position.x
            let dy = event.location.y - press.position.y
            let multiple = event.getIntegerValueField(.mouseEventClickState) >= 2
            if dx * dx + dy * dy >= 16 || multiple || event.flags.contains(.maskShift) {
                scheduleCopy(pid: press.pid)
            }
        case .keyUp:
            guard event.flags.contains(.maskShift) else { return }
            let key = event.getIntegerValueField(.keyboardEventKeycode)
            // Home, End, Page Up/Down, arrow keys. No typed characters retained.
            guard key == 115 || key == 119 || key == 116 || key == 121 ||
                  (123...126).contains(key), let app = foreground() else { return }
            scheduleCopy(pid: app.processIdentifier)
        default: break
        }
    }

    private func cancelCopy() {
        pending?.cancel(); pending = nil; copyEpoch &+= 1
    }

    private func scheduleCopy(pid: pid_t) {
        cancelCopy()
        let epoch = copyEpoch
        let job = DispatchWorkItem { [weak self] in
            guard let self, self.copyEpoch == epoch else { return }
            self.pending = nil
            guard self.active, self.copyEnabled, AXIsProcessTrusted(),
                  CGPreflightListenEventAccess(),
                  let app = self.foreground(), app.processIdentifier == pid,
                  let id = app.bundleIdentifier else { return }
            let state = Selection.state(pid: pid)
            log.notice("copy app=\(id, privacy: .public) state=\(String(describing: state), privacy: .public)")
            switch state {
            case .selected:
                Selection.shortcut(kVK_ANSI_C, pid: pid)
            case .unknown where self.heuristicApps.contains(id):
                Selection.shortcut(kVK_ANSI_C, pid: pid)
            default: break
            }
        }
        pending = job
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(55), execute: job)
    }

    private func paste() {
        guard active, pasteEnabled, AXIsProcessTrusted(), CGPreflightListenEventAccess(),
              let app = foreground() else {
            log.notice("paste skipped active=\(self.active, privacy: .public) enabled=\(self.pasteEnabled, privacy: .public)")
            return
        }
        let flags = CGEventSource.flagsState(.hidSystemState)
        guard flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift]).isEmpty,
              !IsSecureEventInputEnabled() else {
            log.notice("paste blocked modifiers_or_secure=true")
            return
        }
        cancelCopy()
        log.notice("paste shortcut app=\(app.bundleIdentifier ?? "unknown", privacy: .public)")
        // Never inspect the clipboard or the selected text when pasting.
        Selection.shortcut(kVK_ANSI_V, pid: app.processIdentifier)
    }

    func menuWillOpen(_ menu: NSMenu) {
        menuOpen = true; cancelCopy(); press = nil; trackpad.cancel()
        if !sleeping, !inactive, AXIsProcessTrusted(), CGPreflightListenEventAccess(),
           (copyEnabled && tap == nil) || (pasteEnabled && !trackpad.isRunning) {
            reconcile()
        }
        rebuildMenu()
    }

    func menuDidClose(_ menu: NSMenu) { menuOpen = false }

    private func add(_ title: String, action: Selector? = nil, checked: Bool? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        if let checked { item.state = checked ? .on : .off }
        if action == nil { item.isEnabled = false }
        menu.addItem(item)
        return item
    }

    private func rebuildMenu() {
        menu.removeAllItems()
        menu.autoenablesItems = false
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        _ = add(version.isEmpty ? "ClipSwift" : "ClipSwift \(version)")
        let ax = AXIsProcessTrusted(), input = CGPreflightListenEventAccess()
        if ax && input {
            _ = add("Permissions granted")
        } else {
            _ = add("Accessibility: \(ax ? "granted" : "required")")
            _ = add("Input Monitoring: \(input ? "granted" : "required")")
        }
        _ = add(copyEnabled ? (tap != nil ? "Copy: listening" : "Copy: unavailable") : "Copy: paused")
        _ = add(pasteEnabled ? (trackpad.isRunning ? "Paste: trackpad registered" : "Paste: unavailable") : "Paste: paused")
        menu.addItem(.separator())
        _ = add("Copy selected text", action: #selector(toggleCopy), checked: copyEnabled)
        _ = add("Four-finger swipe down to paste", action: #selector(togglePaste), checked: pasteEnabled)
        if let app = lastApp, let id = app.bundleIdentifier, !excluded.contains(id) {
            _ = add("Allow fallback in " + (app.localizedName ?? id), action: #selector(toggleFallback), checked: heuristicApps.contains(id))
        }
        let login = SMAppService.mainApp.status
        _ = add("Launch at login", action: #selector(toggleLogin), checked: login == .enabled || login == .requiresApproval)
        menu.addItem(.separator())
        if !ax { _ = add("Open Accessibility Settings", action: #selector(openAccessibilitySettings)) }
        if !input { _ = add("Open Input Monitoring Settings", action: #selector(openInputMonitoringSettings)) }
        _ = add("Reconnect / refresh", action: #selector(reconnect))
        _ = add("Quit ClipSwift", action: #selector(quit))
    }

    @objc private func toggleCopy() { defaults.set(!copyEnabled, forKey: "copyEnabled"); reconcile() }
    @objc private func togglePaste() { defaults.set(!pasteEnabled, forKey: "pasteEnabled"); reconcile() }
    @objc private func toggleFallback() {
        guard let id = lastApp?.bundleIdentifier, !excluded.contains(id) else { return }
        var list = heuristicApps
        if list.contains(id) { list.remove(id) } else {
            let alert = NSAlert()
            alert.messageText = "Allow approximate selection detection?"
            alert.informativeText = "For this app only, a drag or double-click may send Command+C even if text selection cannot be verified. Existing clipboard contents could be replaced. Protected input is still blocked where detected."
            alert.addButton(withTitle: "Allow"); alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            list.insert(id)
        }
        defaults.set(list.sorted(), forKey: "heuristicApps")
        cancelCopy()
    }
    @objc private func toggleLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled || service.status == .requiresApproval { try service.unregister() }
            else { try service.register() }
        } catch {
            let alert = NSAlert(error: error); alert.runModal()
        }
    }
    private func openPrivacySettings(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }
    @objc private func openAccessibilitySettings() {
        if !AXIsProcessTrusted() {
            _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        }
        openPrivacySettings("Privacy_Accessibility")
        reconcile()
    }
    @objc private func openInputMonitoringSettings() {
        if !CGPreflightListenEventAccess() { _ = CGRequestListenEventAccess() }
        openPrivacySettings("Privacy_ListenEvent")
        reconcile()
    }
    @objc private func reconnect() { stopTap(); trackpad.stop(); reconcile() }
    @objc private func quit() { NSApplication.shared.terminate(nil) }
}

@main
struct ClipSwift {
    static func main() {
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        let delegate = ClipApp()
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }
}
