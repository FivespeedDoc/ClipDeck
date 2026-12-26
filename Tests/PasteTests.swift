import AppKit
import UniformTypeIdentifiers

// Every clipboard and service response in these tests is an in-memory board.
private final class SampleEditor: NSRunningApplication, @unchecked Sendable {
    override var isTerminated: Bool { false }
    override var isActive: Bool { true }
    override var bundleIdentifier: String? { "org.example.testeditor" }
}

@MainActor func runPasteTests() {
    let app = SampleEditor()
    let board = MemoryBoard()
    let capture = Capture(port:board) { ("org.example.testeditor","Example") }
    let deck = Deck(capture:capture,vault:nil,defaults:nil)
    var hints: [String] = []
    deck.dismiss = { [weak deck] in deck?.hide() }
    deck.feedback = { hints.append($0) }
    deck.activate()
    deck.change(\.direct,true)

    board.publish(Data("<b>内容</b><br>第二行".utf8),as:.html)
    deck.poll()
    let rich = deck.chosen!
    precondition(rich.rtf != nil && rich.text == "内容\n第二行")
    let text = Clip(kind:.text,text:"原文 📋",source:"Example",bundleID:"org.example.testeditor")
    let png = ImageCodec.decode(fixture(.png),type:.png)!
    let image = Clip(kind:.image,text:png.size,image:png.data,source:"Example",bundleID:"org.example.testeditor")
    deck.record(text)
    deck.record(image)

    // An ordinary global shortcut cannot manufacture a request from another app.
    deck.open(target:app)
    precondition(!deck.serviceActive && deck.actionLabel == L("复制", "Copy"))
    deck.pick(text)
    precondition(!deck.visible && hints.count == 1 && hints[0].contains("⌘V"))
    precondition(board.items.first?.string(forType:.string) == text.text)
    hints.removeAll()

    func begin() -> PasteServiceRequest {
        let request = PasteServiceRequest()
        deck.service = request
        deck.open(target:app)
        precondition(deck.visible && deck.serviceActive && deck.targetAllowed && deck.actionLabel == L("粘贴", "Paste"))
        return request
    }
    func select(_ item: Clip, plain: Bool? = nil, flags: NSEvent.ModifierFlags = []) -> PasteServiceRequest {
        let request = begin()
        let stamp = board.changeCount
        deck.pick(item,plainText:plain,modifiers:flags)
        precondition(!deck.visible && !deck.serviceActive && hints.isEmpty)
        precondition(request.hasSelection && board.changeCount == stamp)
        return request
    }
    func checkEmpty(_ request: PasteServiceRequest, line: UInt = #line) {
        let output = MemoryBoard()
        output.publish("untouched")
        let stamp = output.changeCount
        precondition(!request.hasSelection && !request.write(to:output),line:line)
        precondition(output.changeCount == stamp && output.items.first?.string(forType:.string) == "untouched",line:line)
    }
    func receive(_ request: PasteServiceRequest) -> NSPasteboardItem {
        let output = MemoryBoard()
        precondition(request.write(to:output) && output.items.count == 1)
        precondition(output.options == .currentHostOnly && !request.hasSelection)
        request.select(text,plain:false)
        checkEmpty(request) // The same selection must never reach a second requester.
        return output.items[0]
    }

    // Even with clipboard writes blocked, the service can return its own data.
    board.publish("independent clipboard")
    capture.skipCurrent()
    let original = board.changeCount
    board.refuseWrite = true
    let first = select(text)
    first.select(image,plain:false) // A second action cannot replace the first choice.
    let value = receive(first)
    precondition(value.types == [.string] && value.string(forType:.string) == text.text)
    let styled = receive(select(rich))
    precondition(styled.data(forType:.rtf) == rich.rtf && styled.string(forType:.string) == rich.text)
    for plain in [receive(select(rich,plain:true)), receive(select(rich,flags:.shift))] {
        precondition(plain.types == [.string] && plain.string(forType:.string) == rich.text)
    }
    deck.change(\.alwaysPlain,true)
    precondition(receive(select(rich)).types == [.string])
    precondition(receive(select(rich,plain:false)).data(forType:.rtf) == rich.rtf)
    let picture = receive(select(image))
    precondition(picture.data(forType:.png) == png.data && !picture.types.contains(.string))
    precondition(picture.data(forType:.tiff).flatMap { ImageCodec.decode($0,type:.tiff) }?.size == png.size)
    deck.change(\.alwaysPlain,false)

    let combined = begin()
    deck.choose(text)
    deck.choose(rich,extend:true)
    precondition(deck.selection.count == 2)
    deck.pick(deck.chosen)
    let joined = receive(combined)
    precondition(joined.types == [.string] && joined.string(forType:.string) == text.text + "\n" + rich.text)

    let cancelled = begin()
    deck.back()
    precondition(!deck.visible && !deck.serviceActive)
    checkEmpty(cancelled)
    let failed = select(rich)
    let refusing = MemoryBoard()
    refusing.refuseWrite = true
    precondition(!failed.write(to:refusing) && refusing.items.isEmpty)
    checkEmpty(failed)
    let replaced = select(text)
    let contested = MemoryBoard()
    contested.duringWrite = { contested.publish("newer value") }
    precondition(!replaced.write(to:contested))
    contested.duringWrite = nil
    precondition(contested.items.first?.string(forType:.string) == "newer value")
    checkEmpty(replaced)

    // A newly excluded destination must not receive data or trigger a copy.
    let blocked = begin()
    deck.change(\.excluded,["org.example.testeditor"])
    precondition(!deck.targetAllowed)
    deck.pick(text)
    precondition(!deck.visible && !deck.serviceActive)
    checkEmpty(blocked)
    deck.change(\.excluded,[])
    hints.removeAll()
    precondition(board.changeCount == original && board.items.first?.string(forType:.string) == "independent clipboard")
    board.refuseWrite = false

    // Explicit copy actions have no result for the service requester.
    for copyOnly in [true,false] {
        let request = begin()
        let stamp = board.changeCount
        deck.pick(rich,copyOnly:copyOnly,modifiers:copyOnly ? [] : .option)
        precondition(!deck.visible && !deck.serviceActive && hints.isEmpty)
        precondition(board.changeCount != stamp && board.items.first?.data(forType:.rtf) == rich.rtf)
        checkEmpty(request)
    }

    let interrupted = begin()
    deck.protect()
    precondition(!deck.visible && !deck.serviceActive && deck.history.items.isEmpty)
    checkEmpty(interrupted)
}
