import AppKit
import ApplicationServices
import Carbon.HIToolbox

enum SelectionState {
    case selected, empty, unknown, protected
}

enum Selection {
    static let syntheticTag: Int64 = 0x43535746

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    // Read only selection metadata where possible. No clipboard contents are kept.
    static func state(pid: pid_t) -> SelectionState {
        if IsSecureEventInputEnabled() { return .protected }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.15)
        guard let value = attribute(app, kAXFocusedUIElementAttribute),
              CFGetTypeID(value) == AXUIElementGetTypeID() else { return .unknown }
        let focused = unsafeBitCast(value, to: AXUIElement.self)
        AXUIElementSetMessagingTimeout(focused, 0.15)
        let role = attribute(focused, kAXRoleAttribute) as? String
        let subrole = attribute(focused, kAXSubroleAttribute) as? String
        if role == "AXSecureTextField" || subrole == "AXSecureTextField" { return .protected }
        var range = CFRange()
        var knownEmpty = false
        if let v = attribute(focused, kAXSelectedTextRangeAttribute),
           CFGetTypeID(v) == AXValueGetTypeID() {
            let ax = unsafeBitCast(v, to: AXValue.self)
            if AXValueGetType(ax) == .cfRange && AXValueGetValue(ax, .cfRange, &range) {
                if range.length > 0 { return .selected }
                knownEmpty = true
            }
        }
        if let selected = attribute(focused, kAXSelectedTextAttribute) as? String {
            return selected.isEmpty ? .empty : .selected
        }
        if let markerRange = attribute(focused, "AXSelectedTextMarkerRange") {
            var text: CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(
                focused, "AXStringForTextMarkerRange" as CFString, markerRange, &text
            ) == .success, let str = text as? String {
                return str.isEmpty ? .empty : .selected
            }
        }
        return knownEmpty ? .empty : .unknown
    }

    // Target the validated foreground process instead of broadcasting keystrokes.
    static func shortcut(_ key: Int, pid: pid_t) {
        guard AXIsProcessTrusted(), !IsSecureEventInputEnabled(),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
              let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(key), keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(key), keyDown: false) else { return }
        down.flags = .maskCommand; up.flags = .maskCommand
        down.setIntegerValueField(.eventSourceUserData, value: syntheticTag)
        up.setIntegerValueField(.eventSourceUserData, value: syntheticTag)
        down.post(tap: .cghidEventTap); up.post(tap: .cghidEventTap)
    }
}
