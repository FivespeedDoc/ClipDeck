import AppKit

// Manual test window. No event injection, hotkey hooks, network or persistent storage.
@MainActor final class Editor: NSObject, NSApplicationDelegate, NSTextViewDelegate {
    let window = NSWindow(contentRect: NSRect(x:0,y:0,width:610,height:270),
        styleMask:[.titled,.closable], backing:.buffered, defer:false)
    let field = NSTextView(frame:NSRect(x:18,y:58,width:574,height:145))
    let status = NSTextField(labelWithString:"")
    let sample = "ClipDeck · 验证粘贴"
    var count = 0
    func applicationDidFinishLaunching(_ notification:Notification) {
        let main = NSMenu()
        let appItem = main.addItem(withTitle:"App",action:nil,keyEquivalent:"")
        let file = NSMenu()
        file.addItem(withTitle:"退出",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let serviceMenuItem = file.insertItem(withTitle:"服务",action:nil,keyEquivalent:"",at:0)
        let services = NSMenu(title:"服务")
        serviceMenuItem.submenu = services
        NSApp.servicesMenu = services
        appItem.submenu = file
        let editItem = main.addItem(withTitle:"编辑",action:nil,keyEquivalent:"")
        let edit = NSMenu(title:"编辑")
        edit.addItem(withTitle:"粘贴",action:#selector(NSText.paste(_:)),keyEquivalent:"v")
        editItem.submenu = edit
        NSApp.mainMenu = main
        window.title="粘贴测试 · 临时编辑器"
        window.isReleasedWhenClosed=false
        window.isRestorable=false
        let buttons:[(String,Selector)] = [("复制样例文字",#selector(text)),("复制样例图像",#selector(picture)),("重置光标",#selector(reset))]
        for (index,pair) in buttons.enumerated() {
            let b=NSButton(title:pair.0,target:self,action:pair.1)
            b.frame=NSRect(x:15+index*178,y:218,width:164,height:34)
            window.contentView?.addSubview(b)
        }
        let servicesButton=NSButton(title:"系统服务",target:self,action:#selector(showServices(_:)))
        servicesButton.frame=NSRect(x:495,y:10,width:100,height:36)
        window.contentView?.addSubview(servicesButton)
        field.isRichText = true
        field.importsGraphics = true
        field.textContainerInset=NSSize(width:10,height:12)
        field.delegate=self
        window.contentView?.addSubview(field)
        status.frame=NSRect(x:20,y:15,width:465,height:25)
        window.contentView?.addSubview(status)
        reset()
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication) -> Bool { true }
    @objc func showServices(_ sender:NSButton) {
        window.makeFirstResponder(field)
        guard let menu=NSApp.servicesMenu else { return }
        menu.update()
        menu.popUp(positioning:nil,at:NSPoint(x:0,y:sender.bounds.height),in:sender)
    }
    @objc func reset() {
        field.string="【】"
        field.font=NSFont.systemFont(ofSize:20)
        window.makeFirstResponder(field)
        field.setSelectedRange(NSRange(location:1,length:0))
        count=0
        status.stringValue="等待粘贴 · 光标在括号之间"
    }
    @objc func text() {
        reset()
        let p=NSPasteboard.general
        p.prepareForNewContents(with:.currentHostOnly)
        status.stringValue=p.setString(sample,forType:.string) ? "文字样例已复制" : "写入失败"
    }
    @objc func picture() {
        reset()
        let r=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:97,pixelsHigh:57,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        for x in 0..<97 { for y in 0..<57 { r.setColor((x+y)%24 < 12 ? NSColor(deviceRed:0.20,green:0.18,blue:0.80,alpha:1) : NSColor(deviceRed:0.0,green:0.9,blue:0.9,alpha:1),atX:x,y:y) } }
        let png=r.representation(using:.png,properties:[:])!
        let p=NSPasteboard.general
        p.prepareForNewContents(with:.currentHostOnly)
        status.stringValue=p.setData(png,forType:.png) ? "97 × 57 图像已复制" : "写入失败"
    }
    func textDidChange(_ notification:Notification) {
        count+=1
        let s=field.string
        let hasImage=field.textStorage?.containsAttachments(in:NSRange(location:0,length:(s as NSString).length)) ?? false
        if s == "【" + sample + "】" { status.stringValue="通过 · 文字插入原光标，更新次数 " + String(count) }
        else if s=="【\u{fffc}】" && hasImage { if let attachment=field.textStorage?.attribute(.attachment,at:1,effectiveRange:nil) as? NSTextAttachment,
            let bytes=attachment.fileWrapper?.regularFileContents ?? attachment.contents,
            let bitmap=NSBitmapImageRep(data:bytes),bitmap.pixelsWide==97,bitmap.pixelsHigh==57,
            let a=bitmap.colorAt(x:3,y:3)?.usingColorSpace(.deviceRGB),
            let b=bitmap.colorAt(x:14,y:3)?.usingColorSpace(.deviceRGB),
            a.alphaComponent>0.95,b.alphaComponent>0.95,abs(a.greenComponent-b.greenComponent)>0.40 {
                status.stringValue="通过 · 图片插入原光标，尺寸与颜色匹配，更新次数 " + String(count)
            } else { status.stringValue="收到图片附件，需核实颜色" } }
        else { status.stringValue="未匹配样例" }
    }
}
MainActor.assumeIsolated {
let app=NSApplication.shared
app.setActivationPolicy(.regular)
let editor=Editor()
app.delegate=editor
withExtendedLifetime(editor) { app.run() }
}
