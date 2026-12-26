import AppKit
import SwiftUI
import Carbon.HIToolbox

final class ClipPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    let deck: Deck
    private var openingScreen: NSScreen?
    private var scroll = 0.0

    private var outsideClicks: Any?
    private var presentation: UInt = 0
    private var trackingMenus = Set<ObjectIdentifier>()
    private var checkingFocus = false
    private var leftApplication = false
    private var acquiredKey = false

    private var historyVisible: Bool {
        deck.visible && (deck.page == .library || deck.page == .preview)
    }

    init(deck: Deck) {
        self.deck = deck
        super.init(contentRect: .zero,styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
                   backing: .buffered,defer: false)
        isReleasedWhenClosed = false
        becomesKeyOnlyIfNeeded = false
        isFloatingPanel = true
        hidesOnDeactivate = false
        isRestorable = false
        animationBehavior = .none
        hasShadow = true
        isOpaque = false
        backgroundColor = .clear
        level = .statusBar   // Above application windows, below pop-up menus.
        collectionBehavior = [.fullScreenAuxiliary, .stationary, .ignoresCycle, .canJoinAllApplications, .moveToActiveSpace]
        title = "ClipDeck"
        NotificationCenter.default.addObserver(self, selector: #selector(screenChanged(_:)),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(screenChanged(_:)),
            name: NSWindow.didChangeScreenNotification, object: self)
        NotificationCenter.default.addObserver(self, selector: #selector(menuOpened(_:)),
            name: NSMenu.didBeginTrackingNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(menuClosed(_:)),
            name: NSMenu.didEndTrackingNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(applicationResigned(_:)),
            name: NSApplication.didResignActiveNotification, object: NSApp)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(spaceChanged(_:)),
            name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
    }

    func show(target: NSRunningApplication? = NSWorkspace.shared.frontmostApplication) {
        guard !deck.serviceActive || NSApp.modalWindow !== self else { return }
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return }
        // open() can request a resize before the window has moved to this screen.
        openingScreen = screen
        defer { openingScreen = nil }
        presentation &+= 1
        checkingFocus = false
        leftApplication = false
        acquiredKey = false
        trackingMenus.removeAll()
        stopOutsideClicks()
        deck.open(target: target)
        layoutPanel()
        let host = NSHostingView(rootView: RootView(deck: deck))
        host.sizingOptions = []
        host.frame = NSRect(origin: .zero, size: frame.size)
        contentView = host
        // Install before ordering the panel. AppKit can report isVisible late.
        updateOutsideClicks()
        makeKeyAndOrderFront(nil)
        acquiredKey = acquiredKey || isKeyWindow
        syncPlainFeedback()
        invalidateShadow()
    }

    static func panelFrame(in area: NSRect, page: Page, panelHeight: CGFloat) -> NSRect {
        guard area.width >= 1, area.height >= 1 else { return .zero }
        let library = page == .library
        let width = library ? area.width - 2 * (area.width * 0.02).rounded()
                            : min(page.size.width, max(1, area.width - 28))
        let height = min(library ? panelHeight : page.size.height, max(1, area.height - 20))
        let x = area.minX + floor((area.width - width) / 2)
        let y = area.minY + (library ? min(14, area.height - height) : floor((area.height - height) / 2))
        return NSRect(x: x, y: y, width: width, height: height)
    }

    @objc private func screenChanged(_ note: Notification) {
        if isVisible { layoutPanel() }
    }

    // The editor behind a nonactivating panel can still be the frontmost
    // application. Clicking it need not produce a workspace activation.
    // Only observe button-down events sent to other apps, never keys, pointer
    // movement or mouse-up (which may finish a drag that started on a card).
    private func updateOutsideClicks() {
        guard historyVisible, contentView != nil else { stopOutsideClicks(); return }
        guard outsideClicks == nil else { return }
        let current = presentation
        outsideClicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            guard let self, current == self.presentation else { return }
            self.outsideMouseDown()
        }
    }

    func outsideMouseDown() {
        guard historyVisible else { return }
        hide()
    }

    // Key-window state can lag or remain true for a nonactivating panel.
    // An actual handoff is sufficient even if it returns to the original PID.
    @objc private func applicationResigned(_ note: Notification) {
        guard historyVisible else { return }
        leftApplication = true
        checkFocus()
    }

    func applicationActivated(_ app: NSRunningApplication) {
        deck.frontChanged(to: app)
        guard app != .current, historyVisible else { return }
        leftApplication = true
        checkFocus()
    }

    // Reuse the app's existing clipboard tick for missed notifications. A
    // nonactivating panel normally leaves its original editor in front.
    func reconcileFocus() {
        guard historyVisible, !deck.busy, trackingMenus.isEmpty else { return }
        if outsideClicks == nil { updateOutsideClicks() }
        if let target = deck.target, let front = NSWorkspace.shared.frontmostApplication,
           front != .current, front.processIdentifier != target.processIdentifier {
            applicationActivated(front)
        } else if leftApplication || deck.destinationChanged || (acquiredKey && !isKeyWindow) || !isOnActiveSpace {
            checkFocus()
        }
    }

    private func stopOutsideClicks() {
        if let outsideClicks { NSEvent.removeMonitor(outsideClicks) }
        outsideClicks = nil
    }

    @objc private func spaceChanged(_ note: Notification) {
        if historyVisible { checkFocus() }
    }

    // Allow AppKit to complete a transient focus transfer before dismissing.
    // An old callback must never close a newly opened panel.
    func checkFocus() {
        guard deck.visible, !checkingFocus, !deck.busy, trackingMenus.isEmpty else { return }
        let current = presentation
        checkingFocus = true
        DispatchQueue.main.async { [weak self] in
            guard let self, current == self.presentation else { return }
            self.checkingFocus = false
            guard self.deck.visible, !self.deck.busy, self.trackingMenus.isEmpty else { return }
            let leftHistory = self.historyVisible && (self.leftApplication || self.deck.destinationChanged || !self.isOnActiveSpace)
            guard !self.isKeyWindow || leftHistory else { return }
            // Do not tear down the drag source while dragging across apps.
            if NSEvent.pressedMouseButtons & 1 != 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                    guard let self, current == self.presentation else { return }
                    self.checkFocus()
                }
            } else { self.hide() }
        }
    }

    // The global shortcut can open this window with a modifier already down.
    // Resample on focus and when returning from Settings or menu tracking.
    private func syncPlainFeedback() {
        guard isKeyWindow, deck.visible, deck.page == .library || deck.page == .preview else { return }
        deck.updatePlainModifiers(NSEvent.modifierFlags)
    }

    @objc private func menuOpened(_ note: Notification) {
        guard deck.visible, let menu = note.object as? NSMenu else { return }
        trackingMenus.insert(ObjectIdentifier(menu))
    }

    @objc private func menuClosed(_ note: Notification) {
        if let menu = note.object as? NSMenu, trackingMenus.remove(ObjectIdentifier(menu)) != nil {
            checkFocus()
        }
        syncPlainFeedback()
    }

    override func becomeKey() {
        super.becomeKey()
        acquiredKey = true
        syncPlainFeedback()
    }

    func layoutPanel() {
        guard deck.visible else { return }
        if !historyVisible { leftApplication = false }
        syncPlainFeedback()
        updateOutsideClicks()
        // Re-read the current work area on every resize, including Dock changes.
        guard let display = openingScreen ?? screen ?? NSScreen.main else { return }
        let target = Self.panelFrame(in: display.visibleFrame, page: deck.page, panelHeight: deck.panelHeight)
        guard !target.isEmpty, target != frame else { return }
        setFrame(target,display: true)
        invalidateShadow()
    }

    func hide() {
        guard deck.visible else { return }
        presentation &+= 1
        checkingFocus = false
        leftApplication = false
        acquiredKey = false
        trackingMenus.removeAll()
        stopOutsideClicks()
        if NSApp.modalWindow === self { NSApp.stopModal() }
        deck.hide()
        contentView = nil
        orderOut(nil)
    }

    override func resignKey() {
        super.resignKey()
        deck.updatePlainModifiers([])
        checkFocus()
    }

    override func sendEvent(_ event: NSEvent) {
        // Only events delivered to this panel. A drag or menu may have absorbed
        // the last key release, so reconcile on the next local interaction.
        switch event.type {
        case .flagsChanged, .keyDown, .leftMouseDown, .leftMouseUp, .rightMouseDown, .mouseEntered:
            deck.updatePlainModifiers(event.modifierFlags)
        default: break
        }
        if event.type == .keyDown && handle(event) { return }
        if event.type == .scrollWheel, deck.page == .library, !event.hasPreciseScrollingDeltas,
           abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX), event.scrollingDeltaY != 0 {
            scroll += event.scrollingDeltaY
            if abs(scroll) >= 0.9 {
                deck.move(scroll < 0 ? 1 : -1)
                scroll = 0
            }
            return
        }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown && (deck.recordingShortcut || Shortcut(event:event) == deck.activeShortcut) {
            return handle(event)
        }
        return super.performKeyEquivalent(with:event)
    }

    private func handle(_ event: NSEvent) -> Bool {
        if deck.recordingShortcut { deck.recordShortcut(event); return true }
        // A nonactivating key panel can receive the shortcut as a local
        // key-down instead of a Carbon hotkey when it already owns focus.
        if deck.visible && Shortcut(event:event) == deck.activeShortcut {
            if !event.isARepeat { deck.receivedShortcut(global:false) }
            return true
        }
        if let client = firstResponder as? NSTextInputClient, client.hasMarkedText() { return false }
        let key = Int(event.keyCode)
        let flags = event.modifierFlags.intersection([.control,.command,.option,.shift])
        let enter = key == kVK_Return || key == kVK_ANSI_KeypadEnter
        if key == kVK_Escape { deck.back(); return true }
        if flags == .command && key == kVK_ANSI_Q { NSApp.terminate(nil); return true }
        if flags == .command && key == kVK_ANSI_W { hide(); return true }
        if flags == .command, let editor = firstResponder as? NSTextView {
            switch key {
            case kVK_ANSI_A where deck.page == .library && !deck.searchMode && deck.query.isEmpty: deck.selectAll(); return true
            case kVK_ANSI_A: editor.selectAll(nil); return true
            case kVK_ANSI_C where !deck.page.passwordEntry && editor.selectedRange().length > 0: editor.copy(nil); return true
            case kVK_ANSI_X where !deck.page.passwordEntry: editor.cut(nil); return true
            case kVK_ANSI_V: editor.pasteAsPlainText(nil); return true
            case kVK_ANSI_Z: editor.undoManager?.undo(); return true
            default: break
            }
        }
        guard !deck.busy else { return true }
        if deck.page == .welcome && enter { deck.activate(); return true }
        guard deck.page == .library || deck.page == .preview else { return false }
        let mode = deck.prefs.modifier
        if enter && (flags.isEmpty || flags == .option || flags == mode.flag || flags == [mode.flag,.option]) {
            if !event.isARepeat { deck.pick(deck.chosen,modifiers:flags) }
            return true
        }
        if flags == [.command,mode.quickFlag], quick(key,plainText:true) { return true }
        if flags == .command {
            switch key {
            case kVK_ANSI_Comma: deck.go(.settings)
            case kVK_ANSI_F: deck.go(.library); deck.searchMode = true
            case kVK_ANSI_A: deck.selectAll()
            case kVK_ANSI_E: deck.begin(.edit,item:deck.chosen)
            case kVK_ANSI_N: deck.begin(.compose)
            case kVK_ANSI_R: deck.begin(.rename,item:deck.chosen)
            case kVK_ANSI_T: deck.pause()
            case kVK_ANSI_C: deck.pick(deck.chosen,copyOnly: true)
            case kVK_ANSI_P: if let item = deck.chosen { deck.pin(item) }
            case kVK_ANSI_Y: togglePreview()
            case kVK_Delete: if !event.isARepeat { deck.requestDeletion() }
            case kVK_UpArrow: deck.move(-1000)
            case kVK_DownArrow: deck.move(1000)
            case kVK_LeftArrow, kVK_RightArrow:
                if deck.page == .preview { deck.go(.library) }
                deck.cycleBoard(key == kVK_LeftArrow ? -1 : 1)
            default: return quick(key)
            }
        } else if flags == [.shift,.command] {
            if key == kVK_ANSI_N { deck.begin(.newBoard) }
            else { return false }
        } else if flags == .shift && deck.page == .library && (key == kVK_LeftArrow || key == kVK_RightArrow) {
            deck.move(key == kVK_LeftArrow ? -1 : 1,extend:true)
        } else if flags.isEmpty {
            switch key {
            case kVK_LeftArrow, kVK_UpArrow: deck.move(-1)
            case kVK_RightArrow, kVK_DownArrow: deck.move(1)
            case kVK_Tab: deck.searchMode.toggle()
            case kVK_Delete where !deck.searchMode || deck.page == .preview: if !event.isARepeat { deck.requestDeletion() }
            case kVK_Space where !deck.searchMode || deck.page == .preview: togglePreview()
            default: return false
            }
        } else { return false }
        return true
    }

    private func quick(_ key:Int, plainText: Bool? = nil) -> Bool {
        let keys = [kVK_ANSI_1,kVK_ANSI_2,kVK_ANSI_3,kVK_ANSI_4,kVK_ANSI_5,kVK_ANSI_6,kVK_ANSI_7,kVK_ANSI_8,kVK_ANSI_9]
        guard let index = keys.firstIndex(of:key), index < deck.results.count else { return false }
        let item = deck.results[index]
        deck.choose(item)
        deck.pick(item,plainText:plainText)
        return true
    }

    private func togglePreview() {
        if deck.page == .preview { deck.go(.library) } else { deck.preview(deck.chosen) }
    }
}
