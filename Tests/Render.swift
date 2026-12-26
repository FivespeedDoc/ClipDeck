import AppKit
import SwiftUI
import Carbon.HIToolbox

@MainActor func render() throws {
    let folder = URL(fileURLWithPath: ".build").appendingPathComponent(UIStrings.language)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let deck = Deck(capture: nil, vault: try Vault(directory: directory), defaults: nil)
    func snapshot(_ name: String, _ page: Page, dark: Bool = false,width: CGFloat? = nil, height: CGFloat? = nil, settingsSection: Int? = nil) throws {
        deck.page = page
        var size = page.size
        if let width { size.width = width }
        if let height { size.height = height }
        let root = Group {
            if let settingsSection {
                SettingsView(deck: deck, section: settingsSection)
                    .frame(width: size.width, height: size.height)
                    .background(Color(hex: 0xF4F5FA)).clipShape(RoundedRectangle(cornerRadius:24))
                    .tint(Color.deck)
            }
            else { RootView(deck: deck) }
        }.environment(\.colorScheme, dark ? .dark : .light).environment(\.locale, UIStrings.locale)
        let view = NSHostingView(rootView: root)
        view.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        view.sizingOptions = []
        view.setFrameSize(size)
        view.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.13))
        view.layoutSubtreeIfNeeded()
        let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds,to: bitmap)
        let data = bitmap.representation(using: .png,properties: [:])!
        try data.write(to: folder.appendingPathComponent("\(name).png"))
        print(name,bitmap.pixelsWide,bitmap.pixelsHigh)
    }
    func sample(_ zh: String, _ en: String) -> String {
        if UIStrings.language == "zh-Hant" {
            return zh.applyingTransform(StringTransform("Hans-Hant"), reverse:false) ?? zh
        }
        return UIStrings.isChinese ? zh : en
    }
    let notes = sample("备忘录", "Notes")
    let terminal = sample("终端", "Terminal")
    let preview = sample("预览", "Preview")
    try snapshot("Welcome",.welcome)
    deck.activate()
    try snapshot("Empty",.library)
    let icon = ImageRenderer(content: Mark(side: 128)).cgImage!
    let png = NSBitmapImageRep(cgImage: icon).representation(using: .png,properties: [:])!
    let values: [(String,String,ClipKind,Int)] = [
        ("git switch -c feature/search\ngit add Sources\ngit diff --cached",terminal,.text,25),
        ("128 × 128",preview,.image,17),
        ("#23B6A1","Figma",.color,12),
        ("https://developer.apple.com/documentation/swiftui","Safari",.link,6),
        (sample("周五的设计评审\n带上新版搜索界面和深色模式的对比图。", "Friday design review\nBring the search and dark mode mockups."),notes,.text,0)
    ]
    for (value,app,kind,minutes) in values {
        var item = Clip(kind: kind,text: value,image: kind == .image ? png : nil,source: app,bundleID: "example.source")
        item.createdAt = Date().addingTimeInterval(-Double(minutes * 60))
        item.pinned = kind == .link
        deck.record(item)
    }
    deck.open(target:nil)
    try snapshot("ClipDeck",.library)
    try verifyLiveFeedback(deck:deck)
    deck.updatePlainModifiers(.shift)
    try snapshot("Shift",.library)
    try snapshot("ShiftDark",.library,dark:true)
    try snapshot("ShiftSmall",.library,width:345,height:230)
    try snapshot("ShiftPreview",.preview)
    try snapshot("ShiftPreviewNarrow",.preview,width:358)
    deck.go(.library)
    deck.updatePlainModifiers([])
    deck.change(\.alwaysPlain, true)
    try snapshot("PlainDefault",.library)
    deck.change(\.alwaysPlain, false)
    deck.begin(.newBoard,item:deck.results[1])
    deck.commit(sample("开发资料", "Development"),color:0x27AD9C)
    deck.showBoard(nil)
    try snapshot("Dark",.library,dark: true)
    try snapshot("Boards",.library)
    try snapshot("NewBoard",.newBoard)
    try snapshot("Compact",.library,height:230)
    try snapshot("Narrow",.library,width: 763)
    try snapshot("Settings",.settings)
    try snapshot("SettingsNarrow",.settings,width:435)
    try snapshot("Privacy",.settings,settingsSection:1)
    try snapshot("LocalWarning",.confirmLocal)
    deck.storage = .local
    try snapshot("PrivacyLocal",.settings,settingsSection:1)
    try snapshot("LocalRemove",.erase(.local))
    deck.storage = .encrypted
    try snapshot("PrivacyEncrypted",.settings,settingsSection:1)
    try snapshot("ConvertWarning",.confirmLocal)
    try snapshot("Remember",.remember)
    deck.vaultID = "sample"
    deck.change(\.savedPasswordID,"sample")
    try snapshot("UnlockKeychain",.unlock)
    try snapshot("KeychainEnabled",.settings,settingsSection:1)
    deck.change(\.savedPasswordID,nil)
    deck.vaultID = nil
    deck.storage = .memory
    try snapshot("Ignored",.settings,settingsSection:2)
    deck.change(\.enhanced,true)
    try snapshot("SettingsEnhanced",.settings)
    deck.change(\.enhanced,false)
    try snapshot("Setup",.setup)
    deck.error = L("两次密码不一致。", "Passwords don’t match.")
    try snapshot("SetupError",.setup)
    deck.error = ""
    try snapshot("Unlock",.unlock)
    try snapshot("Delete",.erase(.all))
    try snapshot("DeleteVault",.erase(.vault))
    try snapshot("Preview",.preview)
    try snapshot("PreviewNarrow",.preview,width:445)
    let more: [(String, String, ClipKind)] = [
        ("#F9AC6F", "Figma", .color),
        ("https://swift.org/documentation/", "Safari", .link),
        (sample("周三 10:30\n讨论搜索结果的排序方式。", "Wednesday at 10:30\nReview search ranking."), notes, .text),
        ("git log -5 --oneline", terminal, .text),
        ("#6E63D6", "Figma", .color),
        ("https://developer.apple.com/design/", "Safari", .link),
        (sample("归档前先导出本次评审的标注。", "Export the design notes before archiving."), notes, .text),
        ("let margin = screen.width * 0.02", "Xcode", .text),
        ("#0B86C4", "Figma", .color),
        (sample("待办\n• 确认图标尺寸\n• 测试多显示器布局", "To do\n• Check icon sizes\n• Test multiple displays"), notes, .text)
    ]
    for (text, source, kind) in more {
        deck.record(Clip(kind: kind, text: text, source: source, bundleID: "example.source"))
    }
    if let picture = deck.history.items.first(where: { $0.kind == .image }) {
        deck.record(picture)
    }
    for (name, width, height) in [("Small", 390, 230), ("Wide", 1920, 322), ("Ultrawide", 3440, 322)] {
        let area = NSRect(x: 0, y: 48, width: CGFloat(width), height: 840)
        let frame = ClipPanel.panelFrame(in: area, page: .library, panelHeight: CGFloat(height))
        try snapshot(name, .library, dark: name == "Ultrawide", width: frame.width, height: frame.height)
    }
}

// Exercise both edges of Shift on one mounted view. Constructing a new view
// for each snapshot alone would miss a stale SwiftUI dependency.
@MainActor private func verifyLiveFeedback(deck: Deck) throws {
    let panel = ClipPanel(deck:deck)
    let view = NSHostingView(rootView:RootView(deck:deck))
    view.sizingOptions = []
    view.setFrameSize(Page.library.size)
    func snapshot() -> Data {
        view.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.22))
        view.layoutSubtreeIfNeeded()
        let bitmap = view.bitmapImageRepForCachingDisplay(in:view.bounds)!
        view.cacheDisplay(in:view.bounds,to:bitmap)
        // Only compare the bottom-right action, avoiding clocks and focus.
        let crop = bitmap.cgImage!.cropping(to:CGRect(x:1040,y:275,width:175,height:45))!
        return NSBitmapImageRep(cgImage:crop).representation(using:.png,properties:[:])!
    }
    func shift(_ held: Bool) {
        let event = NSEvent.keyEvent(with:.flagsChanged, location:.zero,modifierFlags:held ? .shift : [],
                                     timestamp:0,windowNumber:0,context:nil,characters:"",
                                     charactersIgnoringModifiers:"",isARepeat:false,keyCode:UInt16(kVK_Shift))!
        panel.sendEvent(event)
    }
    let before = snapshot()
    shift(true)
    let pressed = snapshot()
    shift(false)
    let released = snapshot()
    precondition(before != pressed && before == released, "Shift feedback did not toggle and restore")
    print("PASS Shift updates and restores the same mounted view")
}
