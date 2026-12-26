import SwiftUI
import ImageIO

struct IconButton: View {
    let symbol: String
    let help: String
    var size: CGFloat = 28
    var color: Color = .secondary
    var action: () -> Void
    @ViewState private var hover = false
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size * 0.51, weight: .medium))
                .foregroundStyle(hover ? .primary : color).frame(width: size, height: size)
                .background(.primary.opacity(hover ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hover = $0 }.help(help).accessibilityLabel(help)
    }
}

struct ActionButton: ButtonStyle {
    var destructive = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
            .padding(.horizontal, 17).frame(height: 34)
            .background((destructive ? Color.red : .deck).opacity(configuration.isPressed ? 0.75 : 1), in: RoundedRectangle(cornerRadius: 10))
    }
}

enum PlainTextStyle {
    static let icon = "eraser.fill"
    static let fill = Color(hex: 0x00745F)
    static func ink(_ theme: ColorScheme) -> Color {
        theme == .dark ? Color(hex: 0x6CE1C5) : fill
    }
}

struct Key: View {
    let value: String
    init(_ value: String) { self.value = value }
    var body: some View {
        Text(value).font(.system(size: 11, weight: .medium, design: .rounded))
            .padding(.horizontal, 5).frame(minWidth: 20, minHeight: 19)
            .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(.primary.opacity(0.08), lineWidth: 0.7))
    }
}

extension ClipKind {
    var tint: Color {
        switch self {
        case .text: return Color(hex: 0x7362DF)
        case .link: return Color(hex: 0x267AD5)
        case .image: return Color(hex: 0x008976)
        case .color: return Color(hex: 0xD1603C)
        }
    }

    var icon: String {
        switch self {
        case .text: return "text.alignleft"
        case .link: return "link"
        case .image: return "photo"
        case .color: return "paintpalette"
        }
    }
}

extension Clip {
    var color: Color {
        var hex = String(text.trimmingCharacters(in: .whitespacesAndNewlines).dropFirst())
        if hex.count == 3 { hex = hex.map { String(repeating: $0, count: 2) }.joined() }
        return Color(hex: Int(hex.prefix(6), radix: 16) ?? 0)
            .opacity(hex.count == 8 ? Double(Int(hex.suffix(2), radix: 16) ?? 255)/255 : 1)
    }
    var sourceSymbol: String {
        switch bundleID.lowercased() {
        case "" where source == "通用剪贴板": return "iphone.and.arrow.forward"
        case "com.apple.safari": return "safari"
        case "com.apple.notes": return "note.text"
        case "com.apple.terminal": return "terminal"
        case "com.apple.preview": return "photo"
        case "com.figma.desktop": return "square.on.circle"
        default: return "macwindow"
        }
    }
    // Older records store these two system labels as source metadata.
    var displaySource: String {
        guard bundleID.isEmpty else { return source }
        switch source {
        case "通用剪贴板": return L("通用剪贴板", "Universal Clipboard")
        case "未知应用": return L("未知应用", "Unknown App")
        default: return source
        }
    }
    var relativeTime: String {
        let seconds = max(0, Int(-createdAt.timeIntervalSinceNow))
        if seconds < 60 { return L("刚刚", "Just now") }
        if seconds < 3600 { return L("\(seconds / 60) 分钟前", "\(seconds / 60)m ago") }
        if seconds < 86400 { return L("\(seconds / 3600) 小时前", "\(seconds / 3600)h ago") }
        return createdAt.formatted(.dateTime.month(.twoDigits).day(.twoDigits).locale(UIStrings.locale))
    }
    var code: Bool {
        let sample = text.prefix(120).trimmingCharacters(in: .whitespacesAndNewlines)
        return ["func ", "class ", "if ", "def ", "const ", "let ", "var ", "git ", "import ", "SELECT ", "npm ", "struct ", "for ", "curl ", "export ", "sudo ", "brew ", "{", "#!"].contains { sample.hasPrefix($0) }
    }
}

struct Picture: View {
    let item: Clip
    var large = false
    @ViewState private var thumbnail: CGImage?
    var body: some View {
        Group {
            if let thumbnail {
                Image(decorative: thumbnail, scale: 1).resizable().aspectRatio(contentMode: .fit)
            } else { Image(systemName: "photo").foregroundStyle(.secondary) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("图片，\(item.text) 像素", "Image, \(item.text) pixels"))
        .task(id: item.id) {
            let data = item.image
            let maxSide = large ? 1440 : 460
            thumbnail = nil
            let result = await Task.detached(priority: .userInitiated) { () -> CGImage? in
                guard let data, let src = CGImageSourceCreateWithData(data as CFData,nil) else { return nil }
                let settings = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                kCGImageSourceThumbnailMaxPixelSize: maxSide,
                                kCGImageSourceShouldCacheImmediately: true] as CFDictionary
                return CGImageSourceCreateThumbnailAtIndex(src,0,settings)
            }.value
            if !Task.isCancelled { thumbnail = result }
        }
    }
}

struct Card: View {
    @ObservedObject var deck: Deck
    let item: Clip
    let index: Int
    let width: CGFloat
    let height: CGFloat
    private var compact: Bool { height < 160 }
    @Environment(\.colorScheme) private var theme
    @ViewState private var hover = false
    private var selected: Bool { deck.selected == item.id || deck.otherSelection.contains(item.id) }
    private var ink: Color { theme == .dark ? .lilac : .deck }
    private var tint: Color { item.kind.tint }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 17, style: .continuous)
        let plain = selected && deck.showsPlainText && deck.usesPlainText(for: item)
        let held = plain && deck.plainModifierHeld
        let accent = plain ? PlainTextStyle.ink(theme) : ink
        let plainTitle = held || hover ? L("纯文本", "Plain Text") : L("默认纯文本", "Plain by default")
        let kind = plain ? plainTitle : (item.rtf == nil ? item.kind.title : L("富文本", "Rich Text"))
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: plain ? PlainTextStyle.icon : item.kind.icon)
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(plain ? accent : tint)
                    .accessibilityLabel(kind).accessibilityHidden(item.title == nil || !plain)
                Text(verbatim: item.title ?? kind)
                    .lineLimit(1).minimumScaleFactor(plain ? 0.9 : 1)
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(plain ? accent : Color.primary.opacity(0.80))
                if item.kind == .image && !hover {
                    Text(item.text).font(.system(size:10,design:.rounded)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                if hover {
                    IconButton(symbol: "eye", help: L("预览", "Preview"), size: 24) { deck.preview(item) }
                }
                if item.pinned || hover {
                    IconButton(symbol: item.pinned ? "pin.fill" : "pin", help: item.pinned ? L("取消固定", "Unpin") : L("固定", "Pin"),
                               size: 24, color: item.pinned ? ink : .secondary) { deck.pin(item) }
                } else if index < 9 {
                    let prefix = deck.plainModifierHeld && item.kind != .image ? deck.prefs.modifier.quickLabel : ""
                    Text(verbatim: "\(prefix)⌘\(index + 1)")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(prefix.isEmpty ? Color.secondary : PlainTextStyle.ink(theme))
                }
            }.frame(height: compact ? 32 : 41).padding(.horizontal, 14)
                .background((plain ? accent : tint).opacity(held ? 0.19 : (theme == .dark ? 0.17 : 0.09)))
            face.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.horizontal, 14).padding(.top, 13).padding(.bottom, 7).clipped()
            HStack(spacing: 5) {
                if !item.bundleID.isEmpty, let source = NSRunningApplication.runningApplications(withBundleIdentifier: item.bundleID).first?.icon {
                    Image(nsImage: source).resizable().frame(width: 16, height: 16)
                } else {
                    Image(systemName:item.sourceSymbol).font(.system(size: 12))
                }
                Text(verbatim: item.displaySource).lineLimit(1).truncationMode(.tail).help(item.displaySource)
                Spacer(minLength: 4)
                Text(item.relativeTime).lineLimit(1).fixedSize()
            }.font(.system(size: 11)).foregroundStyle(.primary.opacity(0.63)).padding(.horizontal, 14).frame(height: compact ? 25 : 34).padding(.bottom, 3)
        }.frame(width:width,height:max(114,height))
            .background(theme == .dark ? Color(hex: 0x303038) : Color.white)
            .clipShape(shape)
            .overlay(shape.strokeBorder(.primary.opacity(0.08), lineWidth: 1))
            .overlay(shape.inset(by: -2.5).stroke(selected ? accent : (hover ? ink.opacity(0.45) : .clear), lineWidth: held ? 3 : 2))
            .shadow(color: .black.opacity(theme == .dark ? 0.14 : 0.055), radius: 4, y: 2)
            .contentShape(shape).onHover { hover = $0 }
            .onTapGesture(count: 2) {
                let held = NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags
                deck.pick(item,combine:!held.contains(deck.prefs.modifier.flag),modifiers:held)
            }
            .onTapGesture {
                let flags = NSEvent.modifierFlags
                deck.choose(item,extend:flags.contains(.shift),toggle:flags.contains(.command))
            }
            .onDrag {
                let held = NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags
                return item.dragProvider(plainText: deck.prefs.plainByDefault || held.contains(deck.prefs.modifier.flag))
            }
            .accessibilityAction { deck.pick(item) }
            .contextMenu {
                if deck.serviceActive || deck.enhancedReady { Button(deck.actionLabel) { deck.pick(item,combine:false) } }
                if item.kind != .image {
                    Button(L("以纯文本\(deck.actionLabel)    \(deck.prefs.plainKey)", "\(deck.actionLabel) as Plain Text    \(deck.prefs.plainKey)")) {
                        deck.pick(item,combine:false,plainText:true)
                    }
                    if deck.prefs.plainByDefault && item.rtf != nil {
                        Button(L("保留格式\(deck.actionLabel)", "\(deck.actionLabel) with Formatting")) { deck.pick(item,combine:false,plainText:false) }
                    }
                }
                Button(item.kind == .image ? L("复制图片", "Copy Image") : L("复制", "Copy")) { deck.pick(item, copyOnly:true,combine:false) }
                Button(L("预览", "Preview")) { deck.preview(item) }
                if item.kind != .image { Button(L("编辑…", "Edit…")) { deck.begin(.edit,item:item) } }
                Button(L("重命名…", "Rename…")) { deck.begin(.rename,item:item) }
                Divider()
                Menu(L("固定到", "Pin to")) {
                    Button(L("已固定", "Pinned")) { deck.assign(item.id,to:nil) }
                    ForEach(deck.pinboards) { board in Button(board.name) { deck.assign(item.id,to:board) } }
                    Divider()
                    Button(L("新建固定板…", "New Pinboard…")) { deck.begin(.newBoard,item:item) }
                }
                Button(item.pinned ? L("取消固定", "Unpin") : L("固定", "Pin")) { deck.pin(item) }
                if !item.bundleID.isEmpty && !deck.exclusions.contains(item.bundleID) {
                    Button(L("忽略「\(item.source)」的新内容", "Ignore New Items from \(item.source)")) { deck.exclude(item.bundleID) }
                }
                Divider()
                Button(L("删除", "Delete"), role: .destructive) { deck.remove(item) }
            }
    }

    @ViewBuilder private var face: some View {
        switch item.kind {
        case .color:
            VStack(alignment: .leading, spacing: 8) {
                RoundedRectangle(cornerRadius: 9).fill(item.color).frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(.primary.opacity(0.08)))
                Text(verbatim: item.text.uppercased()).font(.system(size: 15, weight: .medium, design: .monospaced))
            }
        case .link:
            let link = String(item.text.prefix(384)).trimmingCharacters(in: .whitespacesAndNewlines)
            let site = URL(string: link)?.host ?? item.kind.title
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 7) {
                    Image(systemName: "globe").foregroundStyle(tint)
                    Text(verbatim: site).font(.system(size: 15,weight: .semibold)).lineLimit(1).truncationMode(.middle)
                }
                Text(verbatim: link).foregroundStyle(.secondary).font(.system(size: 13)).lineSpacing(3).lineLimit(3)
            }
        case .image:
            Picture(item: item).frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9)).clipShape(RoundedRectangle(cornerRadius: 9))
        case .text:
            let copy = String(item.text.prefix(280)).trimmingCharacters(in: .whitespacesAndNewlines)
            let short = copy.count <= 22 && !copy.contains("\n")
            Text(verbatim: copy).font(item.code ? .system(size: 13, design: .monospaced) :
                    .system(size: short ? 19 : 14, weight: short ? .semibold : .regular))
                .lineSpacing(4).lineLimit(max(1,Int((height-95)/19))).multilineTextAlignment(.leading)
        }
    }
}
