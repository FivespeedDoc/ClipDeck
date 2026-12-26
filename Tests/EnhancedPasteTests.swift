import AppKit
import UniformTypeIdentifiers

private final class EnhancedTestEditor: NSRunningApplication, @unchecked Sendable {
    var simulatedPID: pid_t = 51_001
    var simulatedID = "org.example.editor"
    override var processIdentifier: pid_t { simulatedPID }
    override var bundleIdentifier: String? { simulatedID }
    override var isTerminated: Bool { false }
    override var isActive: Bool { true }
}

// Install all three test doubles before activating Deck. No access checks,
// system pasteboard, other processes or synthesized events are involved.
@MainActor func runEnhancedPasteTests() {
    let editor = EnhancedTestEditor()
    let other = EnhancedTestEditor()
    other.simulatedID = "org.example.other"
    other.simulatedPID += 1
    let board = MemoryBoard()
    let capture = Capture(port:board) { ("org.example.editor","Editor") }
    let deck = Deck(capture:capture,vault:nil,defaults:nil)
    var access: PasteAccess = .target
    var focus: PasteFocus = .ready
    var transitions: [PasteFocus] = []
    var acceptsDelivery = true
    var attempts: [NSPasteboardItem] = []
    deck.dismiss = { [weak deck] in deck?.hide() }
    deck.pasteAccess = { _ in access }
    deck.pasteFocus = { _ in transitions.isEmpty ? focus : transitions.removeFirst() }
    deck.pasteDelivery = { [weak deck] app, stamp in
        precondition(app === editor && deck?.visible == false)
        precondition(stamp == board.changeCount && board.items.count == 1)
        attempts.append(board.items[0])
        return acceptsDelivery
    }
    deck.activate()
    deck.change(\.direct,true)
    deck.change(\.plainModifier,.shift)
    board.publish(Data("<strong>片段</strong><br>第二行".utf8),as:.html)
    deck.poll()
    let rich = deck.chosen!
    precondition(rich.rtf != nil)
    let png = ImageCodec.decode(fixture(.png),type:.png)!
    let image = Clip(kind:.image,text:png.size,image:png.data,source:"Editor",bundleID:editor.simulatedID)
    deck.record(image)

    func pick(_ clip: Clip, copyOnly: Bool = false, flags: NSEvent.ModifierFlags = []) {
        deck.open(target:editor)
        deck.pick(clip,copyOnly:copyOnly,modifiers:flags)
    }
    func settle(_ seconds: TimeInterval) {
        RunLoop.main.run(until:Date().addingTimeInterval(seconds))
    }
    func expectNone(line: UInt = #line, _ action: () -> Void) {
        let before = attempts.count
        action()
        settle(0.24)
        precondition(attempts.count == before,line:line)
    }
    @discardableResult
    func expectOne(quietPeriod: TimeInterval = 0.14, line: UInt = #line, _ action: () -> Void) -> NSPasteboardItem {
        let before = attempts.count
        action()
        let deadline = Date().addingTimeInterval(1.5)
        while attempts.count == before && Date() < deadline { settle(0.01) }
        settle(quietPeriod)
        precondition(attempts.count == before + 1,line:line)
        return attempts[before]
    }

    // Older preferences lack the new flag, even when native services were enabled.
    var old = deck.prefs
    old.enhanced = nil
    let restored = try! JSONDecoder().decode(Preferences.self,from:JSONEncoder().encode(old))
    precondition(restored.direct && !restored.enhancedEnabled)

    // A pre-existing system grant must not opt the user in.
    precondition(!deck.prefs.enhancedEnabled)
    expectNone { pick(rich) }
    precondition(board.items.first?.string(forType:.string) == rich.text)
    deck.change(\.enhanced,true)
    deck.change(\.direct,false)
    precondition(deck.prefs.enhancedEnabled)
    let styled = expectOne { pick(rich) }
    precondition(styled.string(forType:.string) == rich.text && styled.data(forType:.rtf) == rich.rtf)
    transitions = [.restoring,.modifiers,.ready]
    let plain = expectOne { pick(rich,flags:.shift) }
    precondition(plain.types == [.string] && plain.string(forType:.string) == rich.text)
    access = .global
    let picture = expectOne { pick(image) }
    precondition(picture.data(forType:.png) == png.data && picture.types.contains(.tiff))
    access = .target

    // Explicit copies and the native service must not also send a paste.
    deck.change(\.direct,true)
    expectNone { pick(rich,copyOnly:true) }
    expectNone { pick(rich,flags:.option) }
    let request = PasteServiceRequest()
    let original = board.changeCount
    expectNone {
        deck.service = request
        pick(rich)
    }
    let output = MemoryBoard()
    precondition(board.changeCount == original && request.write(to:output))
    precondition(output.items.first?.data(forType:.rtf) == rich.rtf)

    access = .none
    expectNone { pick(image) }
    precondition(board.items.first?.data(forType:.png) == png.data)
    access = .target
    expectNone {
        pick(rich)
        access = .none
    }
    access = .target
    expectNone {
        deck.open(target:nil)
        deck.pick(rich)
    }
    deck.change(\.excluded,[editor.simulatedID])
    expectNone { pick(rich) }
    deck.change(\.excluded,[])
    for reason in [PasteFocus.changed,.secure] {
        focus = reason
        expectNone { pick(rich) }
    }
    focus = .ready
    expectNone {
        pick(rich)
        board.publish("newer copy")
    }
    precondition(board.items.first?.string(forType:.string) == "newer copy")
    board.refuseWrite = true
    expectNone { pick(rich) }
    board.refuseWrite = false
    deck.hide()

    // Returning to the first app must not revive an invalidated target.
    expectNone {
        deck.open(target:editor)
        deck.frontChanged(to:other)
        deck.frontChanged(to:editor)
        deck.pick(rich)
    }
    expectOne {
        deck.open(target:editor)
        deck.frontChanged(to:other)
        deck.hide()
        deck.open(target:editor)
        deck.pick(rich)
    }
    expectNone {
        pick(rich)
        deck.frontChanged(to:other)
        deck.frontChanged(to:editor)
    }
    expectNone {
        pick(rich)
        deck.open(target:editor)
        deck.hide()
    }
    expectNone {
        pick(rich)
        deck.change(\.enhanced,false)
    }
    expectNone { pick(rich) }
    deck.change(\.enhanced,true)

    // A rejected command must not trigger a second attempt or a different route.
    acceptsDelivery = false
    expectOne(quietPeriod:1.0) { pick(rich) }
    acceptsDelivery = true
    expectNone {
        pick(rich)
        deck.protect()
        deck.resume()
    }
    precondition(deck.history.items.isEmpty)
}
