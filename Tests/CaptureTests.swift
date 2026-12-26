import AppKit
import ImageIO
import UniformTypeIdentifiers

private final class PromisedContent: NSObject, NSPasteboardItemDataProvider {
    var requested: [NSPasteboard.PasteboardType] = []

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem,
                    provideDataForType type: NSPasteboard.PasteboardType) {
        requested.append(type)
        let value = type == .string ? "promised value" : "org.example.remote"
        precondition(item.setString(value, forType: type))
    }
}

@MainActor
final class MemoryBoard: CaptureBoard {
    typealias Format = NSPasteboard.PasteboardType
    var changeCount = 0
    var readingBlocked = false
    var options: NSPasteboard.ContentsOptions?
    var refuseWrite = false
    var extra: [Format] = []
    var items: [NSPasteboardItem] = []
    var typeReads = 0
    var itemReads = 0
    var duringRead: (() -> Void)?
    var duringWrite: (() -> Void)?
    var types: [Format]? {
        typeReads += 1
        return items.flatMap(\.types) + extra
    }
    var pasteboardItems: [NSPasteboardItem]? {
        itemReads += 1
        let previous = items
        duringRead?()
        return previous
    }

    func publish(_ text: String = "sample", extra: [String] = [], source: String? = nil) {
        publish(Data(text.utf8), as: .string)
        self.extra = extra.map { Format($0) }
        if let source {
            precondition(items[0].setString(source, forType: Format("org.nspasteboard.source")))
        }
    }

    func publish(_ data: Data, as type: Format) {
        changeCount += 1
        extra = []
        let item = NSPasteboardItem()
        precondition(item.setData(data, forType: type))
        items = [item]
    }

    func prepareForNewContents(with options: NSPasteboard.ContentsOptions) -> Int {
        changeCount += 1
        self.options = options
        items = []
        extra = []
        return changeCount
    }

    func writeObjects(_ objects: [NSPasteboardWriting]) -> Bool {
        guard !refuseWrite, let list = objects as? [NSPasteboardItem] else { return false }
        items = list
        duringWrite?()
        return true
    }
}

@MainActor
private func testRichTextCapture() {
    let board = MemoryBoard()
    let capture = Capture(port: board) { ("org.example.writer", "Writer") }
    func poll() -> Clip? { capture.poll(excluding: [], filterSecrets: true) }

    let html = """
    <p><strong>Bold</strong> 中文 🦅<br><a href="https://example.invalid/private">Visible</a></p>
    <span hidden>Hidden</span><span style="display:none">Invisible</span>
    <script>unwanted()</script><img src="https://example.invalid/pixel" alt="Tracking">
    <p>End &amp; done</p>
    """
    board.publish(Data(html.utf8), as: .html)
    let rich = poll()!
    let visible = "Bold 中文 🦅\nVisible\nEnd & done"
    precondition(rich.kind == .text && rich.text == visible && rich.image == nil)
    let rtf = rich.rtf!
    precondition(rich.byteCount == visible.utf8.count + rtf.count)
    let decoded = NSAttributedString(rtf: rtf, documentAttributes: nil)!
    precondition(decoded.string == visible)
    let font = decoded.attribute(.font, at: 0, effectiveRange: nil) as! NSFont
    precondition(font.fontDescriptor.symbolicTraits.contains(.bold))
    let linkStart = (visible as NSString).range(of: "Visible").location
    precondition(decoded.attribute(.link, at: linkStart, effectiveRange: nil) == nil)
    precondition(rtf.range(of: Data("example.invalid".utf8)) == nil)
    board.publish(Data(#"<img src="https://example.invalid/pixel" alt="Tracking">"#.utf8), as: .html)
    precondition(poll() == nil)

    board.publish(rtf, as: .rtf)
    let rtfOnly = poll()!
    precondition(rtfOnly.text == visible && rtfOnly.rtf != nil)
    board.publish(visible)
    precondition(board.items[0].setData(rtf, forType: .rtf))
    let matching = poll()!
    precondition(matching.text == visible && matching.rtf != nil)
    board.publish("Plain value")
    precondition(board.items[0].setData(rtf, forType: .rtf))
    let mismatch = poll()!
    precondition(mismatch.text == "Plain value" && mismatch.rtf == nil)

    // A blocked string cannot be replaced by the alternate representation.
    board.publish("123456")
    precondition(board.items[0].setData(rtf, forType: .rtf))
    precondition(poll() == nil)
    board.publish(Data("<b>123</b><i>456</i>".utf8), as: .html)
    precondition(poll() == nil)
    board.publish(Data(#"{\rtf1\ansi\b 123456}"#.utf8), as: .rtf)
    precondition(poll() == nil)
    let oversized = Data(("<b>Short</b><!--" + String(repeating: "x", count: RichText.limit) + "-->").utf8)
    board.publish(oversized, as: .html)
    precondition(poll() == nil)
    board.publish("Short")
    precondition(board.items[0].setData(oversized, forType: .html))
    let limited = poll()!
    precondition(limited.text == "Short" && limited.rtf == nil)

    for enabled in [false, true] {
        capture.handoff = enabled
        for plain in [false, true] {
            precondition(capture.copy(rich, plainText: plain) && poll() == nil)
            precondition(board.options == (enabled ? [] : .currentHostOnly))
            precondition(board.items.count == 1 && board.items[0].string(forType: .string) == visible)
            precondition(board.items[0].types == (plain ? [.string] : [.rtf, .string]))
            precondition(board.items[0].data(forType: .rtf) == (plain ? nil : rtf))
        }
    }
    precondition(capture.copy(rich) && board.items[0].data(forType: .rtf) == rtf)
    var history = History()
    history.add(rich, limit: 10, hours: 1)
    precondition(history.edit(rich.id, text: "Edited", kind: .text))
    let edited = history.items[0]
    precondition(edited.text == "Edited" && edited.rtf == nil && edited.byteCount == edited.text.utf8.count)
}

@MainActor
func runCaptureTests() throws {
    testRichTextCapture()
    let board = MemoryBoard()
    board.publish("before start")
    var app = "org.example.editor"
    let capture = Capture(port: board) { (app, "Editor") }
    func poll(_ filter: Bool = true, except: Set<String> = []) -> Clip? {
        capture.poll(excluding: except, filterSecrets: filter)
    }
    precondition(poll() == nil && board.typeReads == 0)
    board.publish("ignored while paused")
    capture.skipCurrent()
    precondition(poll() == nil && board.typeReads == 0)
    board.readingBlocked = true
    board.publish()
    precondition(capture.needsPermission && poll() == nil && board.typeReads == 0)
    board.readingBlocked = false
    precondition(!capture.needsPermission && poll() == nil)

    board.publish(" hello 中文 🦅\n")
    let text = poll()!
    precondition(text.text == " hello 中文 🦅\n" && text.source == "Editor" && text.bundleID == app)
    precondition(poll() == nil)
    board.publish("old")
    board.duringRead = { board.publish("new") }
    precondition(poll() == nil)
    board.duringRead = nil
    precondition(poll()?.text == "new")
    board.publish("locked while reading")
    board.duringRead = { capture.skipCurrent() }
    precondition(poll() == nil)
    board.publish("marked later")
    board.duringRead = { board.extra = [.init("org.nspasteboard.ConcealedType")] }
    precondition(poll() == nil)
    board.duringRead = nil

    let reads = board.itemReads
    for marker in ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType",
                   "org.nspasteboard.AutoGeneratedType", "Pasteboard generator type",
                   "net.antelle.keeweb", "com.agilebits.onepassword", "public.file-url",
                   "NSFilenamesPboardType", "com.apple.pasteboard.promised-file-url"] {
        board.publish(extra: [marker])
        precondition(poll(false) == nil && board.itemReads == reads)
    }
    board.publish(source: "org.example.allowed")
    precondition(poll(false, except: [app.uppercased()]) == nil && board.itemReads == reads)
    app = "com.apple.Passwords.helper"
    board.publish()
    precondition(poll(false) == nil && board.itemReads == reads)
    app = "org.example.editor"
    for id in ["com.bitwarden.desktop", "com.1password.1password", "org.example.skip", "bad\nsource"] {
        board.publish(source: id)
        precondition(poll(false, except: ["org.example.skip"]) == nil)
    }
    board.publish(source: "org.example.writer")
    precondition(poll()?.bundleID == "org.example.writer")
    board.publish()
    board.items.append(NSPasteboardItem())
    precondition(poll() == nil)

    let secrets = [
        "123456", "１２３４５６", " 123 456 ", "Your verification code is 9382", "您的验证码是 329308",
        "Your code is 368888", "234567 is your sign in code",
        "password=example", "https://demo:example@example.org", "https://example.org?access_token=sample",
        "-----BEGIN OPENSSH PRIVATE KEY-----", #"{"api_key": "sample"}"#, "Bearer Example000",
        "eyJ1dGVzdA.eyJ0ZXN0.example", "AKIA" + String(repeating: "X", count: 16),
        "sk-proj-example00000000", "ghp_0000000000000000", "4111 1111 1111 1111"
    ]
    for secret in secrets {
        board.publish(secret)
        precondition(poll() == nil)
        board.publish(secret)
        precondition(poll(false)?.text == secret)
    }
    for sample in ["\t\n", "\u{0000}test", "file:///tmp/Example", String(repeating: "é", count: 131_073)] {
        board.publish(sample)
        precondition(poll(false) == nil)
    }
    board.publish(Data([255, 254]), as: .string)
    precondition(poll(false) == nil)
    board.publish(String(repeating: "é", count: 131_072))
    precondition(poll()?.text.utf8.count == 262_144)
    board.publish(String(repeating: "eyJ", count: 85_000))
    precondition(poll()?.text.utf8.count == 255_000)
    for (sample, kind): (String, ClipKind) in [
        ("#Abf", .color), ("#aAbb03", .color), ("#000000FF", .color), ("#abcd", .text),
        ("https://example.org/a?b=3", .link), ("HTTP://example.org", .link),
        ("http://", .text), ("http://bad link", .text), ("javascript:void(0)", .text),
        ("https://例子.测试/文件", .link), ("#ＡＡ", .text), ("task-management", .text)
    ] {
        board.publish(sample)
        precondition(poll()?.kind == kind)
    }
    board.publish(Data("https://example.org".utf8), as: .URL)
    precondition(poll()?.kind == .link)

    let remote = ["com.apple.is-remote-clipboard"]
    func receive() -> Clip? { capture.receiveRemote(excluding: [], filterSecrets: true) }
    let beforeRemote = board.itemReads
    board.publish("before monitoring")
    capture.skipCurrent()
    let previous = (board.changeCount, board.items)
    board.publish("remote 1", extra: remote)
    precondition(poll() == nil && capture.hasRemoteCopy)
    board.publish("remote 2", extra: remote)
    precondition(poll() == nil && capture.hasRemoteCopy)
    (board.changeCount, board.items) = previous
    board.extra = []
    precondition(poll() == nil && !capture.hasRemoteCopy && board.itemReads == beforeRemote)
    board.publish("remote", extra: remote)
    precondition(capture.handoff && poll() == nil && capture.hasRemoteCopy)
    precondition(poll() == nil && board.itemReads == beforeRemote)
    let received = receive()
    precondition(received?.source == "通用剪贴板" && received?.text == "remote")
    precondition(!capture.hasRemoteCopy && receive() == nil && poll() == nil)
    // AppKit invokes a lazy provider even on a detached in-memory item. Verify
    // that a background check requests neither the payload nor the source ID.
    let provider = PromisedContent()
    let promised = NSPasteboardItem()
    let sourceType = NSPasteboard.PasteboardType("org.nspasteboard.source")
    precondition(promised.setDataProvider(provider, forTypes: [.string, sourceType]))
    board.publish(extra: remote)
    board.items = [promised]
    precondition(poll() == nil && capture.hasRemoteCopy && provider.requested.isEmpty)
    precondition(receive()?.text == "promised value" && provider.requested == [sourceType, .string])
    board.publish("123456", extra: remote)
    precondition(poll() == nil && receive() == nil)
    board.publish(extra: remote, source: "com.bitwarden.desktop")
    precondition(poll() == nil && receive() == nil)
    board.publish(extra: remote + ["org.nspasteboard.ConcealedType"])
    precondition(poll() == nil && !capture.hasRemoteCopy)
    board.publish(extra: remote)
    precondition(poll() == nil && capture.hasRemoteCopy)
    board.publish("new local")
    precondition(!capture.hasRemoteCopy && receive() == nil && poll()?.text == "new local")
    board.publish(extra: remote)
    precondition(poll() == nil && capture.hasRemoteCopy)
    board.duringRead = { board.publish("local during transfer") }
    precondition(receive() == nil)
    board.duringRead = nil
    precondition(poll()?.text == "local during transfer")
    board.publish(extra: remote)
    precondition(poll() == nil && capture.hasRemoteCopy)
    capture.handoff = false
    let beforeDisabled = board.itemReads
    board.publish(extra: remote)
    precondition(poll() == nil && !capture.hasRemoteCopy && receive() == nil && board.itemReads == beforeDisabled)
    for enabled in [false, true] {
        capture.handoff = enabled
        precondition(capture.copy(text) && poll() == nil)
        precondition(capture.lastWriteCount == board.changeCount)
        precondition(board.options == (enabled ? [] : .currentHostOnly))
        precondition(board.items[0].types == [.string] && board.items[0].string(forType: .string) == text.text)
    }
    board.refuseWrite = true
    precondition(!capture.copy(text) && capture.lastWriteCount == nil)
    board.refuseWrite = false
    board.duringWrite = { board.publish("external copy") }
    precondition(!capture.copy(text) && capture.lastWriteCount == nil)
    board.duringWrite = nil
    precondition(poll()?.text == "external copy")

    for type in [UTType.png, .tiff, .jpeg] {
        let data = fixture(type)
        board.publish(data, as: .init(type.identifier))
        let clip = poll()!
        precondition(clip.kind == .image && clip.text == "9 × 5")
        let png = clip.image!
        let source = CGImageSourceCreateWithData(png as CFData, nil)!
        precondition(CGImageSourceGetType(source) as String? == UTType.png.identifier)
        precondition(png.range(of: Data("FixtureAuthor".utf8)) == nil)
        precondition(capture.copy(clip) && poll() == nil && board.items[0].data(forType: .png) == png)
    }
    board.publish(fixture(.jpeg, orientation: 6), as: .init(UTType.jpeg.identifier))
    precondition(poll()?.text == "5 × 9")
    for data in [fixture(.tiff, frames: 2), fixture(.tiff, width: 8193), fixture(.png), Data([0, 1, 2])] {
        board.publish(data, as: .tiff)
        precondition(poll() == nil)
    }
    board.publish(Data(count: 32 * 1024 * 1024 + 1), as: .png)
    precondition(poll() == nil)
    tryIsolatedPasteboard()
}

func fixture(_ type: UTType, width: Int = 9, frames: Int = 1, orientation: Int = 1) -> Data {
    let context = CGContext(data: nil, width: width, height: 5, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(red: 1, green: 0, blue: 0, alpha: 0.6)
    context.fill(CGRect(x: 0, y: 0, width: width, height: 5))
    let data = NSMutableData()
    let writer = CGImageDestinationCreateWithData(data, type.identifier as CFString, frames, nil)!
    let props: [CFString: Any] = [
        kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFArtist: "FixtureAuthor"],
        kCGImagePropertyPNGDictionary: [kCGImagePropertyPNGAuthor: "FixtureAuthor"],
        kCGImagePropertyOrientation: orientation
    ]
    for _ in 0..<frames { CGImageDestinationAddImage(writer, context.makeImage()!, props as CFDictionary) }
    precondition(CGImageDestinationFinalize(writer))
    return data as Data
}

@MainActor
private func tryIsolatedPasteboard() {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    precondition(board.name != .general)
    board.prepareForNewContents(with: .currentHostOnly)
    guard board.setString("seed", forType: .string) else {
        print("Capture: isolated pasteboard unavailable, memory board checks completed.")
        return
    }
    let capture = Capture(port: board) { ("org.example.test", "Test") }
    precondition(capture.poll(excluding: [], filterSecrets: true) == nil)
    board.prepareForNewContents(with: .currentHostOnly)
    precondition(board.setString("isolated", forType: .string))
    let clip = capture.poll(excluding: [], filterSecrets: true)!
    precondition(clip.text == "isolated")
    for enabled in [true, false] {
        capture.handoff = enabled
        precondition(capture.copy(clip) && board.string(forType: .string) == "isolated")
        precondition(capture.poll(excluding: [], filterSecrets: true) == nil)
    }
}
