import AppKit
import ApplicationServices
import Carbon.HIToolbox

enum PasteAccess { case none, target, global }
enum PasteFocus { case ready, restoring, changed, modifiers, secure }

/// Only the explicit settings action can request access. Opening history,
/// preflighting a destination and selecting a card must never cause a prompt.
@MainActor enum EnhancedPaste {
    static var permissionName: String {
        if #available(macOS 27.3, *) { return L("系统与 App 保护覆盖", "System & App Protection Override") }
        if #available(macOS 27, *) { return L("设备控制和数据访问", "Device Control and Data Access") }
        return L("辅助功能", "Accessibility")
    }

    static func openSettings(request: Bool) {
        if request && !CGPreflightPostEventAccess() {
            // Also registers a sandboxed app under "+" → Recently Requested
            // on systems where the request itself does not display a dialog.
            _ = CGRequestPostEventAccess()
        }
        if let url = URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"),
           NSWorkspace.shared.open(url) { return }
        openPrivacy()
    }

    static func access(to app: NSRunningApplication) -> PasteAccess {
        guard let id = app.bundleIdentifier, !id.isEmpty, !app.isTerminated else { return .none }
        if CGPreflightPostEventAccess() { return .global }
        if #available(macOS 27.3, *) {
            // Global preflight can be negative with an individual grant.
            let options: [String:Any] = [
                kAXTrustedCheckOptionTargetBundleIdentifier as String:id,
                kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String:false
            ]
            if AXIsProcessTrustedWithOptions(options as CFDictionary) { return .target }
        }
        return .none
    }

    static func focus(of app: NSRunningApplication) -> PasteFocus {
        guard app.processIdentifier > 0, !app.isTerminated, app != .current else { return .changed }
        guard let front = NSWorkspace.shared.frontmostApplication, front != .current else { return .restoring }
        guard front == app else { return .changed }
        guard app.isActive, NSApp.keyWindow == nil else { return .restoring }
        guard !IsSecureEventInputEnabled() else { return .secure }
        return NSEvent.modifierFlags.intersection([.shift,.option,.control]).isEmpty ? .ready : .modifiers
    }

    // Resolve the key producing Command-V on the active keyboard layout.
    // Do not send a different command on layouts with remapped letters.
    private static func pasteKey() -> CGKeyCode? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source,kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue()
        return withExtendedLifetime(source) {
            guard CFDataGetLength(data) >= MemoryLayout<UCKeyboardLayout>.size,
                  let bytes = CFDataGetBytePtr(data) else { return nil }
            let layout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
            let type = UInt32(LMGetKbdType())
            func matches(_ code: UInt16) -> Bool {
                var dead: UInt32 = 0
                var length = 0
                var character: UniChar = 0
                let result = UCKeyTranslate(layout,code,UInt16(kUCKeyActionDown),
                    UInt32(cmdKey >> 8),type,OptionBits(kUCKeyTranslateNoDeadKeysMask),
                    &dead,1,&length,&character)
                return result == noErr && length == 1 && (character == 118 || character == 86)
            }
            let usual = UInt16(kVK_ANSI_V)
            if matches(usual) { return usual }
            for code in UInt16(0)...UInt16(50) where matches(code) { return code }
            return nil
        }
    }

    // Core Graphics doesn't acknowledge insertion. No retry, global event tap
    // or programmatic app activation, even when the delegate ignores the event.
    static func send(to app: NSRunningApplication, stamp: Int) -> Bool {
        guard let code = pasteKey(),
              let source = CGEventSource(stateID:.combinedSessionState),
              let down = CGEvent(keyboardEventSource:source,virtualKey:code,keyDown:true),
              let up = CGEvent(keyboardEventSource:source,virtualKey:code,keyDown:false),
              access(to:app) != .none, focus(of:app) == .ready,
              NSPasteboard.general.changeCount == stamp else { return false }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.postToPid(app.processIdentifier)
        up.postToPid(app.processIdentifier)
        return true
    }
}
