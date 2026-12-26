import AppKit
import SwiftUI

// A separately sandboxed, interactive integration test. Never access NSPasteboard.general.
@MainActor final class Probe: NSObject, NSApplicationDelegate {
    private var board: NSPasteboard!
    private var panel: ClipPanel!
    private var keys = ShortcutBinding()
    private var deck: Deck!
    private var dir: URL!

    func applicationDidFinishLaunching(_ notification: Notification) {
        board = NSPasteboard.withUniqueName()
        precondition(board.name != .general)
        let capture = Capture(port: board) { ("local.example.app", "测试应用") }
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let example = Clip(kind: .text,text: "Test on Mac",source: "示例",bundleID: "local.example")
        var status: [String] = []
        let initial = board.prepareForNewContents(with: .currentHostOnly)
        let sample = NSPasteboardItem()
        sample.setString("Example",forType:.string)
        let wrote = board.writeObjects([sample])
        status.append("系统测试板写入 \(wrote) · 计数 \(initial) → \(board.changeCount)")
        let captured = capture.poll(excluding: [], filterSecrets: true)?.text == "Example"
        status.append("捕获 \(captured)")
        for handoff in [true,false] {
            capture.handoff = handoff
            let ok = capture.copy(example) && board.string(forType:.string) == example.text && capture.poll(excluding:[],filterSecrets:true) == nil
            status.append("\(handoff ? "普通写回" : "仅本机写回") \(ok)")
        }
        do {
            let vault = try Vault(directory:dir)
            try vault.create(password:"OnlyForTesting",clips:[example])
            vault.lock()
            let verified = try vault.unlock(password:"OnlyForTesting") == [example]
            try vault.destroy()
            status.append("加密库 \(verified)")
        } catch { status.append("加密失败 \(error.localizedDescription)") }
        // Match the AppKit paths used by screenshot and browser copies.
        let art = ImageRenderer(content: Mark(side:384)).cgImage!
        let png = NSBitmapImageRep(cgImage:art).representation(using:.png,properties:[:])!
        board.prepareForNewContents(with:.currentHostOnly)
        board.setData(png,forType:.png)
        let shot = capture.poll(excluding:[],filterSecrets:true)
        let hasShot = shot?.kind == .image && shot?.text == "384 × 384"
        let tiff = ImageCodec.tiff(png)!
        board.prepareForNewContents(with:.currentHostOnly)
        board.setData(tiff,forType:.tiff)
        let hasTiff = capture.poll(excluding:[],filterSecrets:true)?.kind == .image
        let both = shot.map { capture.copy($0) && board.data(forType:.png) != nil &&
            board.data(forType:.tiff) != nil && NSImage(pasteboard:board) != nil } ?? false
        status.append("PNG 截图 \(hasShot) · TIFF 截图 \(hasTiff) · 双格式写回 \(both)")
        let shortcut = keys.bind(.extra)
        status.append("⌃⇧⌘V 注册 \(shortcut)")
        _ = keys.bind(.none)
        deck = Deck(capture:capture,vault:try? Vault(directory:dir),defaults:nil)
        deck.change(\.direct,true)
        // Ordinary picks reach this callback after the panel closes. Inspect only
        // the private board supplied to Capture, without touching another app.
        deck.feedback = { [weak self] _ in
            guard let self, !self.deck.visible else { return }
            let isImage = self.board.types?.contains(.png) == true
            let imageOK = isImage && self.board.data(forType:.tiff) != nil && NSImage(pasteboard:self.board) != nil
            let result = self.board.data(forType:.rtf) == nil ? "纯文本" : "保留样式"
            let match = self.board.string(forType:.string) == "格式示例\n第二行"
            self.panel.show(target:.current)
            self.deck.go(.settings)
            if isImage {
                self.deck.notify(imageOK ? "图片写回成功 · PNG + TIFF · NSImage 可读取" : "图片写回失败")
                return
            }
            self.deck.notify("独立测试板 · " + result + (match ? " · 文字匹配" : " · 其他示例"))
        }
        deck.change(\.shortcut,.extra)
        deck.register = { [weak self] key in self?.keys.bind(key) ?? false }
        deck.bindAtLaunch()
        keys.action = { [weak self] in self?.deck.receivedShortcut() }
        deck.invokeShortcut = { [weak self] in
            guard let self else { return }
            if self.deck.visible { self.panel.hide() } else { self.panel.show(target:.current) }
        }
        panel = ClipPanel(deck:deck)
        deck.dismiss = { [weak self] in self?.panel.hide() }
        deck.resize = { [weak self] in self?.panel.layoutPanel() }
        deck.activate()
        for (value,kind) in [("https://developer.apple.com/documentation/appkit",ClipKind.link),("#1EAE92",.color),("独立测试内容",.text)] {
            deck.record(Clip(kind:kind,text:value,source:"测试",bundleID:"local.example"))
        }
        deck.record(Clip(kind:.text,text:status.joined(separator:"\n"),source:"本机检测",bundleID:"local.test"))
        board.prepareForNewContents(with:.currentHostOnly)
        board.setData(Data("<strong>格式示例</strong><br>第二行".utf8),forType:.html)
        deck.poll()
        let formatted = deck.chosen?.rtf != nil
        let hotkey = keys.checkDelivery()
        let web = NSPasteboardItem()
        web.setData(png,forType:.png)
        web.setString("https://example.invalid/fixture.png",forType:.URL)
        web.setString("<img src='https://example.invalid/fixture.png'>",forType:.html)
        web.setString("file:///not-a-file.png",forType:.init("com.apple.pasteboard.promised-file-url"))
        board.prepareForNewContents(with:.currentHostOnly)
        board.writeObjects([web])
        deck.poll()
        panel.show(target:.current)
        let ratio = Int((panel.frame.width / (panel.screen?.visibleFrame.width ?? 1) * 100).rounded())
        DispatchQueue.main.asyncAfter(deadline:.now()+0.25) { [weak self] in
            guard let self else { return }
            let webOK = self.deck.chosen?.kind == .image && self.deck.chosen?.text == "384 × 384"
            let ok = hasShot && hasTiff && both && formatted && hotkey
            self.deck.notice = "宽度 \(ratio)% · 截图与写回 \(ok) · 网页图片 \(webOK)"
        }
        // Leave no long-lived test process or hotkey behind.
        DispatchQueue.main.asyncAfter(deadline:.now()+100) { NSApp.terminate(nil) }
    }
    func applicationWillTerminate(_ notification: Notification) {
        deck.finish()
        board.releaseGlobally()
        try? FileManager.default.removeItem(at:dir)
    }
}

@main enum RunProbe {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = Probe()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
