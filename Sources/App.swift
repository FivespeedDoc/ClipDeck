import AppKit
import SwiftUI

@MainActor final class ClipApp: NSObject, NSApplicationDelegate {
    private let deck = Deck(capture: Capture(), vault: try? Vault(), defaults: .standard)
    private let keys = ShortcutBinding()
    private var status: NSStatusItem!
    private var timer: Timer?
    private var bubble: NSPanel?
    private lazy var panel = ClipPanel(deck: deck)
    private var suspensions: Set<String> = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        guard let button = status.button else { NSApp.terminate(nil); return }
        button.target = self
        button.action = #selector(click)
        button.sendAction(on: [.leftMouseDown,.rightMouseUp])
        keys.action = { [weak self] in self?.deck.receivedShortcut() }
        deck.invokeShortcut = { [weak self] in self?.toggle() }
        deck.feedback = { [weak self] text in self?.message(text) }
        deck.register = { [weak self] key in
            guard let self else { return false }
            let ok = self.keys.bind(key)
            self.deck.registrationError = self.keys.failure
            return ok
        }
        deck.dismiss = { [weak self] in self?.panel.hide() }
        deck.resize = { [weak self] in self?.panel.layoutPanel() }
        deck.updateIcon = { [weak self] in self?.updateIcon() }
        NSApp.servicesProvider = HistoryService(deck:deck,panel:panel)
        NSUpdateDynamicServices()
        deck.bindAtLaunch()
        updateIcon()
        NotificationCenter.default.addObserver(self, selector: #selector(localeChanged(_:)),
            name: NSLocale.currentLocaleDidChangeNotification, object: nil)
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self,selector:#selector(activated(_:)),name:NSWorkspace.didActivateApplicationNotification,object:nil)
        workspace.addObserver(self,selector:#selector(deactivated(_:)),name:NSWorkspace.didDeactivateApplicationNotification,object:nil)
        for name in [NSWorkspace.willSleepNotification,NSWorkspace.screensDidSleepNotification,NSWorkspace.sessionDidResignActiveNotification,
                     NSWorkspace.didWakeNotification,NSWorkspace.screensDidWakeNotification,NSWorkspace.sessionDidBecomeActiveNotification] {
            workspace.addObserver(self,selector: #selector(session(_:)),name: name,object: nil)
        }
        for name in ["com.apple.screenIsLocked","com.apple.screenIsUnlocked"] {
            DistributedNotificationCenter.default().addObserver(self, selector: #selector(session(_:)),name: Notification.Name(name),object: nil)
        }
        let poll = Timer(timeInterval: 0.38, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.panel.reconcileFocus()
                self?.deck.poll()
            }
        }
        poll.tolerance = 0.07
        RunLoop.main.add(poll,forMode: .common)
        timer = poll
        let firstLaunch = !UserDefaults.standard.bool(forKey:"seenAdaptivePanelV12")
        UserDefaults.standard.set(true,forKey:"seenAdaptivePanelV12")
        if deck.prefs.accepted && !deck.locked && deck.hotkeyFailed {
            DispatchQueue.main.async { self.settings() }
        } else if firstLaunch || !deck.prefs.accepted || deck.locked {
            DispatchQueue.main.async { self.reveal() }
        }
    }

    private func message(_ text: String) {
        guard suspensions.isEmpty, let area = (NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main)?.visibleFrame else { return }
        bubble?.orderOut(nil)
        let label = NSTextField(labelWithString:text)
        label.font = .systemFont(ofSize:13,weight:.medium)
        label.textColor = .white
        let w = min(area.width - 50,label.fittingSize.width + 32)
        let frame = NSRect(x:area.midX - w / 2,y:area.minY + 32,width:w,height:40).integral
        let hud = NSPanel(contentRect:frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        hud.ignoresMouseEvents = true
        hud.hidesOnDeactivate = false
        hud.backgroundColor = .clear
        hud.isOpaque = false
        hud.isRestorable = false
        hud.level = .statusBar
        hud.collectionBehavior = [.moveToActiveSpace,.fullScreenAuxiliary,.canJoinAllApplications,.ignoresCycle]
        hud.contentView?.wantsLayer = true
        hud.contentView?.layer?.cornerRadius = 14
        hud.contentView?.layer?.backgroundColor = NSColor(white:0.12,alpha:0.95).cgColor
        label.frame = NSRect(x:16,y:(40-label.fittingSize.height)/2,width:w-32,height:label.fittingSize.height)
        hud.contentView?.addSubview(label)
        bubble = hud
        hud.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline:.now()+3.8) { [weak self,weak hud] in
            hud?.orderOut(nil)
            if self?.bubble === hud { self?.bubble = nil }
        }
    }

    @objc private func localeChanged(_ note: Notification) { deck.localeChanged() }

    @objc private func activated(_ note:Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
        panel.applicationActivated(app)
    }

    @objc private func deactivated(_ note:Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              let id = app.bundleIdentifier else { return }
        deck.leavingApplication(id)
    }

    @objc private func session(_ note: Notification) {
        let kind: String
        let stop: Bool
        switch note.name {
        case NSWorkspace.willSleepNotification: (kind,stop) = ("power",true)
        case NSWorkspace.didWakeNotification: (kind,stop) = ("power",false)
        case NSWorkspace.screensDidSleepNotification: (kind,stop) = ("display",true)
        case NSWorkspace.screensDidWakeNotification: (kind,stop) = ("display",false)
        case NSWorkspace.sessionDidResignActiveNotification: (kind,stop) = ("session",true)
        case NSWorkspace.sessionDidBecomeActiveNotification: (kind,stop) = ("session",false)
        case Notification.Name("com.apple.screenIsLocked"): (kind,stop) = ("lock",true)
        default: (kind,stop) = ("lock",false)
        }
        if stop {
            if suspensions.isEmpty { bubble?.orderOut(nil); deck.protect() }
            suspensions.insert(kind)
        } else {
            suspensions.remove(kind)
            if suspensions.isEmpty { deck.resume() }
        }
    }

    private func updateIcon() {
        let icon = deck.locked ? "lock.fill" : (deck.prefs.paused ? "pause.circle" : (deck.permission ? "exclamationmark.triangle" : "doc.on.clipboard"))
        let image = NSImage(systemSymbolName: icon,accessibilityDescription: "ClipDeck")
        image?.isTemplate = true
        status.button?.image = image
        if image == nil { status.button?.title = "CD" }
        status.button?.toolTip = historyTitle + L("  ·  右键打开设置", "  ·  Right-click for settings")
    }

    private var historyTitle: String {
        let label = L("剪贴板历史", "Clipboard History")
        return deck.activeShortcut == .none ? label : "\(label)    \(deck.shortcutLabel)"
    }

    @objc private func click() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            if deck.visible { panel.hide() }
            let menu = NSMenu()
            func add(_ title: String, _ action: Selector) {
                let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
                item.target = self
            }
            add(historyTitle,#selector(reveal))
            if deck.ready {
                add(deck.prefs.paused ? L("继续记录", "Resume History") : L("暂停记录", "Pause History"),#selector(pause))
                if deck.encrypted { add(L("立即锁定", "Lock Now"), #selector(lock)) }
                let enhanced = NSMenuItem(title:L("增强模式", "Enhanced Paste"),action:#selector(toggleEnhanced),keyEquivalent:"")
                enhanced.target = self
                enhanced.state = deck.prefs.enhancedEnabled ? .on : .off
                menu.addItem(enhanced)
                add(L("更改快捷键…", "Change Shortcut…"),#selector(customize))
                add(L("设置…", "Settings…"),#selector(settings))
            }
            menu.addItem(.separator())
            add(L("退出 ClipDeck", "Quit ClipDeck"), #selector(quit))
            status.menu = menu
            status.button?.performClick(nil)
            status.menu = nil
        } else if NSEvent.modifierFlags.contains(.option),deck.ready {
            deck.pause()
        } else { toggle() }
    }

    @objc private func toggle() {
        if deck.visible && panel.isVisible && panel.isOnActiveSpace { panel.hide() }
        else { reveal() }
    }
    @objc private func reveal() {
        guard suspensions.isEmpty, !deck.serviceActive else { return }
        bubble?.orderOut(nil)
        panel.show()
    }
    @objc private func toggleEnhanced() {
        guard deck.ready, !deck.serviceActive else { return }
        deck.change(\.enhanced,!deck.prefs.enhancedEnabled)
        if deck.prefs.enhancedEnabled { settings() }
    }
    @objc private func customize() {
        settings()
        if deck.page == .settings { deck.toggleRecording() }
    }
    @objc private func pause() { deck.pause() }
    @objc private func lock() { deck.lock() }
    @objc private func settings() { reveal(); if deck.ready { deck.go(.settings) } }
    @objc private func quit() { NSApp.terminate(nil) }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !deck.visible || !panel.isVisible || !panel.isOnActiveSpace || !panel.isKeyWindow { reveal() }
        return true
    }
    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
        deck.finish()
    }
}

@main enum Main {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        if CommandLine.arguments.dropFirst().elementsEqual(["--check"]) {
            let keys = ShortcutBinding()
            let bound = keys.bind(.paste)
            print("Global shortcut",Shortcut.paste.rawValue,bound ? "available" : "unavailable")
            _ = keys.bind(.none)
            let board = NSPasteboard.withUniqueName()
            guard board.name != .general else { exit(1) }
            let local = Capture(port: board) { ("local.clipdeck.test","Test") }
            let example = Clip(kind: .text, text: "ClipDeck sample",source: "Test",bundleID: "local.clipdeck.test")
            let ok = local.copy(example) && board.string(forType:.string) == example.text
            board.releaseGlobally()
            print("Isolated pasteboard",ok ? "verified" : "unavailable")
            exit(bound && ok ? 0 : 2)
        }
        let delegate = ClipApp()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
