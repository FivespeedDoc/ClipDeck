import AppKit
import Carbon.HIToolbox

@MainActor private func keyDown(_ key: Int, _ flags: NSEvent.ModifierFlags = [], repeated: Bool = false) -> NSEvent {
    NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                     context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: repeated, keyCode: UInt16(key))!
}

@MainActor private func testShortcutRecording() {
    let deck = Deck(capture: nil, vault: nil, defaults: nil)
    let panel = ClipPanel(deck: deck)
    var attempts: [Shortcut] = []
    let custom = Shortcut(code: UInt32(kVK_ANSI_K), flags: UInt32(controlKey | optionKey))
    deck.register = { key in
        attempts.append(key)
        return key == custom || key.rawValue == "F12"
    }
    deck.invokeShortcut = { preconditionFailure("Unexpected global toggle from shortcut settings") }
    deck.activate()
    deck.open(target: nil)
    deck.go(.settings)
    deck.toggleRecording()
    panel.sendEvent(keyDown(kVK_ANSI_K, [.control, .option], repeated: true))
    precondition(deck.recordingShortcut && deck.error.isEmpty && attempts.isEmpty)
    panel.sendEvent(keyDown(kVK_ANSI_K, .shift))
    precondition(deck.recordingShortcut && !deck.error.isEmpty && attempts.isEmpty)
    panel.sendEvent(keyDown(kVK_Escape))
    precondition(deck.page == .settings && !deck.recordingShortcut && deck.error.isEmpty && deck.prefs.shortcut == .paste)

    deck.toggleRecording()
    precondition(panel.performKeyEquivalent(with: keyDown(kVK_ANSI_V, .command)))
    precondition(deck.recordingShortcut && !deck.error.isEmpty && attempts.isEmpty)
    panel.sendEvent(keyDown(kVK_ANSI_J, [.control, .option]))
    precondition(attempts.count == 1 && deck.recordingShortcut && !deck.error.isEmpty)
    precondition(deck.activeShortcut == .paste && deck.prefs.shortcut == .paste)
    precondition(panel.performKeyEquivalent(with: keyDown(kVK_ANSI_K, [.control, .option, .capsLock])))
    precondition(attempts.count == 2 && attempts.last == custom && deck.prefs.shortcut == custom)
    precondition(!deck.recordingShortcut && deck.error.isEmpty && deck.shortcutLabel == "⌃⌥K")

    // A registered chord can arrive via Carbon instead of a local key-down.
    deck.toggleRecording()
    deck.receivedShortcut()
    precondition(!deck.recordingShortcut && deck.shortcutVerified && deck.page == .settings)
    precondition(deck.prefs.shortcut == custom && attempts.count == 2)
    deck.receivedShortcut()
    precondition(deck.page == .library)
    deck.go(.settings)
    deck.toggleRecording()
    panel.sendEvent(keyDown(kVK_F12, .function))
    precondition(deck.shortcutLabel == "F12" && !deck.recordingShortcut && !deck.shortcutVerified)
}

@MainActor private func testPanelLayout() {
    var previousColumns = 0
    for width: CGFloat in [320, 480, 640, 768, 1024, 1280, 1440, 1728, 1920, 2560, 3440, 5120] {
        // A secondary screen can have a negative origin and a Dock on either axis.
        let area = NSRect(x: -width + 72, y: -146, width: width, height: 810)
        for height: CGFloat in [230, 322, 460] {
            let frame = ClipPanel.panelFrame(in: area, page: .library, panelHeight: height)
            precondition(area.contains(frame) && abs(frame.width - width * 0.96) <= 1)
            precondition(frame.midX == area.midX && frame.minY == area.minY + 14 && frame.height == height)
            let layout = LibraryLayout(width: frame.width, height: frame.height)
            precondition(layout.scale == min(1,frame.width / 320) && layout.columns >= previousColumns)
            previousColumns = layout.columns
            precondition(layout.cardWidth >= 178 && layout.shelfHeight >= 126)
            if width >= 768 { precondition(layout.cardWidth <= 270) }
            if width >= 1920 { precondition(frame.width > 1228 && layout.columns >= 8) }
            let row = CGFloat(layout.columns) * layout.cardWidth + CGFloat(layout.columns - 1) * layout.spacing
            precondition(abs((row + 2 * layout.inset) * layout.scale - frame.width) < 0.001)
        }
        let settings = ClipPanel.panelFrame(in: area, page: .settings, panelHeight: 460)
        precondition(area.contains(settings) && settings.width == min(Page.settings.size.width, width - 28))
        precondition(settings.height == Page.settings.size.height && settings.midY == area.midY)
        let preview = ClipPanel.panelFrame(in: area, page: .preview, panelHeight: 230)
        precondition(area.contains(preview) && preview.midX == area.midX && preview.midY == area.midY)
        precondition(preview.width == min(Page.preview.size.width, width - 28) && preview.height == Page.preview.size.height)
    }
    let tiny = NSRect(x: 1920, y: 48, width: 306, height: 210)
    let frame = ClipPanel.panelFrame(in: tiny, page: .library, panelHeight: 460)
    let layout = LibraryLayout(width: frame.width, height: frame.height)
    precondition(tiny.contains(frame) && !frame.isEmpty && layout.scale < 1)
    precondition(layout.columns == 1 && layout.shelfHeight >= 126)
    precondition(abs(layout.width * layout.scale - frame.width) < 0.001)
    precondition(abs(layout.height * layout.scale - frame.height) < 0.001)
    precondition(ClipPanel.panelFrame(in: .zero, page: .library, panelHeight: 322).isEmpty)
}

private final class PanelTestEditor: NSRunningApplication, @unchecked Sendable {
    override var processIdentifier: pid_t { 52_001 }
    override var bundleIdentifier: String? { "org.example.panel-editor" }
    override var isTerminated: Bool { false }
}

@MainActor private func testPanelFocusPolicy() {
    // Exercise the real panel configuration without ordering a window onscreen.
    let deck = Deck(capture:nil,vault:nil,defaults:nil)
    deck.activate()
    for text in ["sample A", "sample B", "other"] {
        deck.record(Clip(kind:.text,text:text,source:"Test",bundleID:"test"))
    }
    deck.open(target:nil)
    let panel = ClipPanel(deck:deck)
    deck.resize = { [weak panel] in panel?.layoutPanel() }
    precondition(panel.styleMask.contains(.nonactivatingPanel) && !panel.hidesOnDeactivate)
    precondition(panel.isFloatingPanel && panel.canBecomeKey && !panel.canBecomeMain)
    precondition(panel.level.rawValue > NSWindow.Level.floating.rawValue)
    precondition(panel.level.rawValue < NSWindow.Level.popUpMenu.rawValue)

    for page: Page in [.library,.preview,.welcome,.settings,.setup,.unlock,.edit,.compose,.rename,.newBoard,.erase(.chosen)] {
        deck.go(page)
        let behavior = panel.collectionBehavior
        precondition(!behavior.contains(.canJoinAllSpaces) && behavior.contains(.moveToActiveSpace))
        precondition(behavior.contains([.canJoinAllApplications,.fullScreenAuxiliary,.stationary,.ignoresCycle]))
        precondition(!panel.isVisible && !panel.isKeyWindow)
    }
    deck.go(.library)
    deck.query = "sample"
    deck.scope = .text
    deck.move(1)
    deck.searchMode = true
    precondition(deck.chosen?.text == "sample A")
    deck.preview(deck.chosen)
    deck.updatePlainModifiers(.shift)
    panel.outsideMouseDown()
    precondition(!deck.visible && deck.page == .library && !deck.plainModifierHeld)
    precondition(!deck.searchMode && deck.query.isEmpty && deck.scope == .all)
    deck.open(target:nil)
    precondition(deck.results.count == 3 && deck.chosen == deck.results.first)
    panel.outsideMouseDown()
    precondition(!deck.visible && deck.target == nil && deck.results.count == 3)

    // These tests use an offscreen NSPanel. Its window is never key, so
    // checkFocus sees a genuine loss of focus without watching other apps.
    func drain() { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    deck.open(target: nil)
    deck.go(.settings)
    panel.outsideMouseDown()
    precondition(deck.visible && deck.page == .settings)
    deck.go(.library)
    let menu = NSMenu()
    NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: menu)
    panel.checkFocus()
    drain()
    precondition(deck.visible)
    NotificationCenter.default.post(name: NSMenu.didEndTrackingNotification, object: menu)
    drain()
    precondition(!deck.visible && deck.history.items.count == 3)
    deck.open(target:nil)
    panel.checkFocus()
    panel.hide()
    deck.open(target:nil)
    drain()
    precondition(deck.visible, "A stale focus check closed a new session")
    deck.service = PasteServiceRequest()
    panel.outsideMouseDown()
    precondition(!deck.serviceActive && !deck.visible)

    let editor = PanelTestEditor()
    deck.open(target:editor)
    panel.applicationActivated(.current)
    drain()
    precondition(deck.visible && deck.target === editor)
    // Activation is a handoff even if the paste destination hasn't changed.
    panel.applicationActivated(editor)
    drain()
    precondition(!deck.visible && deck.target == nil)
    deck.open(target:nil)
    deck.preview(deck.chosen)
    panel.applicationActivated(editor)
    drain()
    precondition(!deck.visible && deck.page == .library)
    deck.open(target:editor)
    NotificationCenter.default.post(name:NSApplication.didResignActiveNotification, object:NSApp)
    drain()
    precondition(!deck.visible && deck.history.items.count == 3)
    deck.open(target:editor)
    deck.go(.settings)
    panel.applicationActivated(editor)
    NotificationCenter.default.post(name:NSApplication.didResignActiveNotification, object:NSApp)
    drain()
    precondition(deck.visible && deck.page == .settings)
    deck.go(.library)
    panel.applicationActivated(editor)
    panel.hide()
    deck.open(target:editor)
    drain()
    precondition(deck.visible, "Old activation closed the reopened history")
    panel.hide()
    print("PASS original editor, missing target, application deactivation and rapid reopen")
    print("PASS outside click, preview, menu tracking, stale focus and service cancellation")
}

@MainActor func runPanelTests() {
    testPanelLayout()
    testPanelFocusPolicy()
    testShortcutRecording()
    testPasteKeys()
    testModifierFeedback()
    let deck = Deck(capture:nil,vault:nil,defaults:nil)
    precondition(deck.prefs.shortcut == .paste && deck.shortcutLabel == "⇧⌘V")
    // Registration conflicts must keep the previous working shortcut.
    deck.register = { $0 == .alt }
    deck.setShortcut(.ctrl)
    precondition(deck.prefs.shortcut == .paste && !deck.error.isEmpty)
    deck.setShortcut(.alt)
    precondition(deck.prefs.shortcut == .alt && deck.error.isEmpty)
    deck.setHeight(195)
    precondition(deck.panelHeight == 230)
    deck.setHeight(803)
    precondition(deck.panelHeight == 460)
    deck.activate()
    for text in ["A","B","C"] {
        deck.record(Clip(kind:.text,text:text,source:"Test",bundleID:"test"))
    }
    let panel = ClipPanel(deck:deck)
    // Dispatch exclusively to a non-visible test panel, never to the system.
    func press(_ key:Int,_ flags:NSEvent.ModifierFlags = []) {
        panel.sendEvent(keyDown(key, flags))
    }
    press(kVK_RightArrow)
    precondition(deck.chosen?.text == "B")
    press(kVK_RightArrow,.shift)
    precondition(deck.selection.map(\.text) == ["B","A"])
    press(kVK_Space)
    precondition(deck.page == .preview && deck.selection.count == 1)
    press(kVK_Escape)
    press(kVK_ANSI_N,[.shift,.command])
    precondition(deck.page == .newBoard)
    deck.commit("Samples",color:0x4466ff)
    let board = deck.pinboards.first!
    let id = deck.history.items[1].id
    deck.assign(id,to:board)
    precondition(deck.chosen?.text == "B")
    press(kVK_LeftArrow,.command)
    precondition(deck.scope == .pins)
    press(kVK_LeftArrow,.command)
    precondition(deck.scope == .all && deck.results.count == 3)
    press(kVK_ANSI_R,.command)
    precondition(deck.page == .rename)
    deck.commit("note",color:0)
    press(kVK_ANSI_E,.command)
    precondition(deck.page == .edit)
    deck.back()
    press(kVK_ANSI_A,.command)
    precondition(deck.selection.count == 3)
    press(kVK_Delete)
    precondition(deck.page == .erase(.chosen))
    deck.back()
    press(kVK_ANSI_T,.command)
    precondition(deck.prefs.paused)
}

@MainActor private func testPasteKeys() {
    let board = MemoryBoard()
    let capture = Capture(port:board) { ("org.example.editor","Editor") }
    let deck = Deck(capture:capture,vault:nil,defaults:nil)
    deck.activate()
    let panel = ClipPanel(deck:deck)
    var feedback = 0
    deck.dismiss = { [weak deck] in deck?.hide() }
    deck.feedback = { [weak deck] message in
        precondition(deck?.visible == false && message.contains("⌘V"))
        feedback += 1
    }
    board.publish(Data("<b>Bold</b><br> 你好".utf8),as:.html)
    deck.poll()
    let clip = deck.chosen!
    precondition(clip.rtf != nil && deck.prefs.modifier == .shift && !deck.prefs.plainByDefault)
    func test(_ key:Int,_ flags:NSEvent.ModifierFlags,plain:Bool,expectHint:Bool = true,line:UInt = #line) {
        deck.open(target:nil)
        let before = feedback
        panel.sendEvent(keyDown(key,flags))
        precondition(!deck.visible && feedback - before == (expectHint ? 1 : 0),line:line)
        precondition(board.items.first?.string(forType:.string) == clip.text,line:line)
        precondition(board.items.first?.data(forType:.rtf) == (plain ? nil : clip.rtf),line:line)
        precondition(deck.chosen == clip,line:line)
    }
    test(kVK_Return,[],plain:false)
    test(kVK_Return,.option,plain:false,expectHint:false)
    test(kVK_ANSI_C,.command,plain:false,expectHint:false)
    test(kVK_ANSI_1,.command,plain:false)
    for modifier in PlainModifier.allCases {
        deck.change(\.plainModifier,modifier)
        test(kVK_Return,modifier.flag,plain:true)
        test(kVK_ANSI_1,[.command,modifier.quickFlag],plain:true)
    }
    deck.change(\.alwaysPlain,true)
    test(kVK_Return,[],plain:true)
    test(kVK_ANSI_C,.command,plain:false,expectHint:false)
    deck.change(\.direct,false)
    test(kVK_Return,[],plain:true,expectHint:false)
    deck.open(target:nil)
    deck.go(.settings)
    panel.sendEvent(keyDown(kVK_ANSI_V,[.command,.shift]))
    precondition(deck.page == .library && !deck.shortcutVerified)
}

@MainActor private func testModifierFeedback() {
    let deck = Deck(capture:nil,vault:nil,defaults:nil)
    let panel = ClipPanel(deck:deck)
    func flags(_ value:NSEvent.ModifierFlags) {
        let event = NSEvent.keyEvent(with:.flagsChanged,location:.zero,modifierFlags:value,timestamp:0,
                                     windowNumber:0,context:nil,characters:"",charactersIgnoringModifiers:"",
                                     isARepeat:false,keyCode:UInt16(kVK_Shift))!
        panel.sendEvent(event)
    }
    deck.activate()
    let image = Clip(kind:.image,text:"32 × 32",source:"Test",bundleID:"org.example")
    let text = Clip(kind:.text,text:"Text",source:"Test",bundleID:"org.example")
    deck.record(image)
    deck.record(text)
    deck.open(target:nil)
    precondition(!deck.plainModifierHeld && !deck.showsPlainText)
    flags([.shift,.capsLock])
    precondition(deck.plainModifierHeld && deck.showsPlainText && !deck.plainCopyOnly)
    precondition(!deck.usesPlainText(for:image) && deck.usesPlainText(for:text))
    flags([.shift,.option])
    precondition(deck.plainCopyOnly && deck.showsPlainText)
    flags([])
    precondition(!deck.plainModifierHeld && !deck.showsPlainText && !deck.plainCopyOnly)
    deck.preview(text)
    flags(.shift)
    precondition(deck.showsPlainText && deck.page == .preview)
    deck.go(.settings)
    flags(.shift)
    precondition(!deck.plainModifierHeld && !deck.showsPlainText)
    deck.go(.library)
    for mode in PlainModifier.allCases {
        deck.change(\.plainModifier,mode)
        flags(mode.flag)
        precondition(deck.plainModifierHeld && deck.showsPlainText && !deck.plainCopyOnly)
        flags([])
        precondition(!deck.showsPlainText)
    }
    deck.change(\.plainModifier,.shift)
    flags(.shift)
    deck.selectAll()
    precondition(!deck.showsPlainText && deck.selection.count == 2)
    deck.choose(image)
    precondition(!deck.showsPlainText)
    deck.choose(text)
    precondition(deck.showsPlainText)
    panel.hide()
    flags(.shift)
    precondition(!deck.plainModifierHeld && !deck.showsPlainText)
    deck.open(target:nil)
    deck.change(\.alwaysPlain,true)
    precondition(!deck.plainModifierHeld && deck.showsPlainText)
    deck.choose(image)
    precondition(!deck.showsPlainText)
}
