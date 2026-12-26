import SwiftUI

struct LibraryLayout {
    let width: CGFloat
    let height: CGFloat
    let scale: CGFloat
    let inset: CGFloat
    let spacing: CGFloat
    let columns: Int
    let cardWidth: CGFloat
    var top: CGFloat { height < 280 ? 53 : 64 }
    var bottom: CGFloat { height < 280 ? 38 : 52 }
    var shelfHeight: CGFloat { height - top - bottom }

    init(width: CGFloat, height: CGFloat) {
        // Virtual displays can be smaller than the controls and a single 114 pt card.
        scale = min(1, max(1, width) / 320, max(1, height) / 217)
        self.width = max(1, width) / scale
        self.height = max(1, height) / scale
        inset = self.width < 580 ? 14 : 22
        spacing = self.width < 580 ? 12 : 15
        let available = self.width - 2 * inset + spacing
        // Aim for 224 pt cards, with a minimum width for the hover controls.
        let preferred = (available / (224 + spacing)).rounded()
        columns = max(1, Int(min(preferred, floor(available / (178 + spacing)))))
        cardWidth = available / CGFloat(columns) - spacing
    }
}

private struct ServiceBadge: View {
    @Environment(\.colorScheme) private var theme
    var body: some View {
        Text(L("系统服务", "Service")).font(.system(size: 12, weight: .semibold)).fixedSize()
            .foregroundStyle(theme == .dark ? Color.lilac : .deck)
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(Color.deck.opacity(0.12), in: Capsule())
            .help(L("仅在你调用「从 ClipDeck 插入」时选择内容。双击或按回车插入，Esc 取消。",
                    "Only select an item if you chose Insert from ClipDeck. Double-click or press Return to insert. Esc cancels."))
    }
}

private extension Deck {
    var plainActionTitle: String {
        if serviceActive { return L("插入纯文本", "Insert Plain Text") }
        return enhancedReady ? L("粘贴纯文本", "Paste Plain Text") : L("复制纯文本", "Copy Plain Text")
    }

    var currentPlainTitle: String {
        plainCopyOnly ? L("复制纯文本", "Copy Plain Text") : plainActionTitle
    }

    var actionKey: String {
        let key = showsPlainText && plainModifierHeld ? prefs.plainKey : "↩"
        return plainCopyOnly ? "⌥" + key : key
    }

    var actionHelp: String {
        if showsPlainText {
            if serviceActive && !plainCopyOnly {
                return L("插入纯文本，保留换行和缩进。", "Insert plain text with line breaks and indentation intact.")
            }
            if enhancedReady && !plainCopyOnly {
                return L("将纯文本粘贴到「\(pasteTargetName)」。", "Paste plain text into \(pasteTargetName).")
            }
            return L("复制纯文本，再按 ⌘V 粘贴。", "Copy as plain text, then press ⌘V to paste.")
        }
        if plainCopyOnly { return L("仅复制", "Copy only") }
        if serviceActive { return L("双击或按回车插入。", "Double-click or press Return to insert.") }
        if enhancedReady {
            return L("双击或按回车粘贴到「\(pasteTargetName)」。⌘C 只复制。",
                     "Double-click or press Return to paste into \(pasteTargetName). ⌘C only copies.")
        }
        return L("双击或按回车复制，再按 ⌘V 粘贴。也可拖出卡片。",
                 "Double-click to copy, then press ⌘V to paste. You can also drag an item out.")
    }
}

private struct PlainActionLabel: View {
    @ObservedObject var deck: Deck
    var compact = false
    var preview = false
    @Environment(\.colorScheme) private var theme

    var body: some View {
        let held = deck.plainModifierHeld
        let ink = PlainTextStyle.ink(theme)
        HStack(spacing: compact ? 4 : 6) {
            Image(systemName: PlainTextStyle.icon).accessibilityHidden(true)
            Text(deck.currentPlainTitle).lineLimit(1).minimumScaleFactor(0.9)
            if !compact {
                Text(deck.actionKey).font(.system(size: 12, weight: .semibold, design: .rounded))
                    .padding(.horizontal, 4).frame(minHeight: 18)
                    .background((held ? Color.white : ink).opacity(0.16), in: RoundedRectangle(cornerRadius: 5))
            }
        }
        .font(.system(size: preview ? 13 : 12, weight: .semibold))
        .foregroundStyle(held ? Color.white : ink)
        .padding(.horizontal, compact ? 7 : 10).frame(height: preview ? 34 : 28)
        .background(held ? PlainTextStyle.fill : ink.opacity(0.13), in: RoundedRectangle(cornerRadius: 9))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(deck.currentPlainTitle)
    }
}

struct LibraryView: View {
    @ObservedObject var deck: Deck
    private let layout: LibraryLayout
    private var width: CGFloat { layout.width }
    private var height: CGFloat { layout.height }
    @ViewState private var dragOrigin: (CGFloat,CGFloat)?
    @Environment(\.colorScheme) private var theme
    @FocusState private var searching: Bool

    init(deck: Deck, width: CGFloat, height: CGFloat) {
        self.deck = deck
        layout = LibraryLayout(width: width, height: height)
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar.frame(height: layout.top).padding(.horizontal, layout.inset)
            if deck.results.isEmpty { empty.frame(maxWidth: .infinity, maxHeight: .infinity).padding(.horizontal,layout.inset) }
            else { shelf }
            footer.frame(height: layout.bottom).padding(.horizontal, layout.inset)
        }
        .frame(width: width, height: height)
        .overlay(alignment:.top) {
            Capsule().fill(.secondary.opacity(0.36)).frame(width:44,height:4)
                .frame(width:115,height:13).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance:1,coordinateSpace:.global)
                    .onChanged { _ in
                        if dragOrigin == nil { dragOrigin = (NSEvent.mouseLocation.y,height * layout.scale) }
                        if let origin = dragOrigin { deck.setHeight(origin.1 + NSEvent.mouseLocation.y - origin.0) }
                    }
                    .onEnded { _ in
                        dragOrigin = nil
                        deck.setHeight(deck.panelHeight,persist:true)
                    })
                .onTapGesture(count:2) { deck.setHeight(322,persist:true) }
                .help(L("拖动调整高度，双击恢复", "Drag to resize. Double-click to reset."))
                .accessibilityLabel(L("调整面板高度", "Resize panel"))
        }
        .scaleEffect(layout.scale)
        .onAppear { searching = true }
        .onChange(of: deck.searchFocus) { searching = true }
        .onChange(of: deck.query) { if !deck.query.isEmpty { deck.searchMode = true } }
        .onChange(of: deck.searchMode) { if deck.searchMode { searching = true } }
    }

    @ViewBuilder private var toolbar: some View {
        HStack(spacing: width < 480 ? 5 : 8) {
            if deck.serviceActive {
                ServiceBadge()
            } else if width >= 480 {
                HStack(spacing: 6) {
                    Mark(side: 28)
                    if width > 870 { Text(verbatim: "ClipDeck").font(.system(size: 17, weight: .bold, design: .rounded)) }
                }.padding(.trailing, 8)
            }
            if width > 690 {
                Divider().frame(height:21)
                BoardBar(deck:deck)
            } else {
                Menu {
                    Button(L("历史", "History")) { deck.showBoard(nil) }
                    Button(L("已固定", "Pinned")) { deck.showBoard(nil,scope:.pins) }
                    ForEach(deck.pinboards) { board in Button(board.name) { deck.showBoard(board) } }
                    Button(L("新建固定板…", "New Pinboard…")) { deck.begin(.newBoard) }
                } label: {
                    if width < 540 { Image(systemName: "pin").accessibilityLabel(L("固定板", "Pinboards")) }
                    else { Text(L("固定板", "Pinboards")) }
                }.fixedSize()
            }
            if width >= 480 { Spacer(minLength: 0) }
            HStack(spacing: 7) {
                if width >= 480 { Image(systemName: "magnifyingglass").foregroundStyle(.secondary) }
                TextField(width < 900 ? L("搜索", "Search") : L("搜索内容或应用", "Search items or apps"), text: $deck.query)
                    .textFieldStyle(.plain).font(.system(size: 13)).focused($searching).autocorrectionDisabled()
                    .accessibilityLabel(L("搜索内容或应用", "Search items or apps"))
                    .frame(minWidth: 0, maxWidth: .infinity)
                    .onSubmit { deck.pick(deck.chosen) }.onTapGesture { deck.searchMode = true }
                if width >= 400 && deck.scope != .all && deck.scope != .pins {
                    Button(deck.scope.title) { deck.scope = .all }.buttonStyle(.plain).foregroundStyle(Color.deck)
                        .lineLimit(1).help(L("清除类型筛选", "Clear type filter"))
                }
                if !deck.query.isEmpty {
                    Button { deck.query = ""; deck.searchMode = false; searching = true } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel(L("清空搜索", "Clear search"))
                }
                Menu {
                    Button(L("全部类型", "All Types")) { deck.scope = .all }
                    Divider()
                    ForEach([Scope.text,.link,.image,.color],id: \.self) { kind in
                        Button(kind.title) { deck.scope = kind }
                    }
                } label: {
                    Image(systemName: deck.scope != .all && deck.scope != .pins
                          ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle").font(.system(size:15))
                }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .help(L("按类型筛选", "Filter by type")).accessibilityLabel(L("按类型筛选", "Filter by type"))
                    .accessibilityValue(deck.scope.title)
            }.padding(.horizontal, width < 480 ? 7 : 11)
                .frame(maxWidth: width < 480 ? .infinity : min(360, max(174, width * 0.19)), minHeight: 32)
                .layoutPriority(1)
                .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 11))
                .overlay(RoundedRectangle(cornerRadius: 11).stroke(.primary.opacity(0.07)))
                .padding(.trailing, 3)
            IconButton(symbol: deck.prefs.paused ? "play.fill" : "pause.fill", help: deck.prefs.paused ? L("恢复记录  ⌘T", "Resume History  ⌘T") : L("暂停记录  ⌘T", "Pause History  ⌘T"),
                       color: deck.prefs.paused ? .orange : .secondary) { deck.pause() }
            IconButton(symbol: "gearshape", help: L("设置  ⌘,", "Settings  ⌘,")) { deck.go(.settings) }
            IconButton(symbol: "xmark", help: deck.serviceActive ? L("取消插入  Esc", "Cancel Insert  Esc") : L("收起  Esc", "Close  Esc"), size: 26) { deck.dismiss() }
        }
    }

    private var shelf: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal) {
                LazyHStack(spacing: layout.spacing) {
                    ForEach(Array(deck.results.enumerated()), id: \.element.id) { index, item in
                        Card(deck: deck, item: item, index: index, width: layout.cardWidth, height: layout.shelfHeight - 12).id(item.id)
                    }
                }.padding(.horizontal, min(8,layout.inset)).frame(height: layout.shelfHeight)
            }
            .padding(.horizontal,max(0,layout.inset - 8))
            .frame(height: layout.shelfHeight)
            .scrollIndicators(.hidden)
            .onChange(of: width) {
                if let id = deck.selected { reader.scrollTo(id, anchor: .center) }
            }
            .onChange(of: deck.selected, initial: true) {
                if let id = deck.selected {
                    withAnimation(.easeOut(duration: 0.14)) { reader.scrollTo(id, anchor: .center) }
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: width < 480 ? 5 : 10) {
            if deck.serviceActive {
                if !deck.notice.isEmpty {
                    Text(deck.notice).foregroundStyle(.primary).help(deck.notice)
                } else {
                    Text(width < 580 ? L("未主动发起请按 Esc", "Unexpected? Press Esc")
                         : L("仅在你主动调用服务时选择内容，Esc 取消。", "Only choose an item if you started this service. Esc cancels."))
                        .foregroundStyle(.primary).lineLimit(2)
                    if width > 800 && !deck.otherSelection.isEmpty {
                        Text(selectionHint)
                    }
                }
            } else if deck.storageFailure {
                Button(L("保存失败，重试", "Save Failed · Retry")) { deck.save() }.foregroundStyle(.red)
            } else if deck.permission && !deck.prefs.paused {
                Button(L("允许读取剪贴板", "Allow Clipboard Access")) { deck.go(.settings) }.foregroundStyle(.orange)
            } else if deck.remote {
                Button { deck.receive() } label: {
                    Label(L("接收跨设备内容", "Get from Device"), systemImage: "iphone.and.arrow.forward")
                        .foregroundStyle(theme == .dark ? Color.lilac : .deck)
                        .help(L("接收通用剪贴板内容", "Get the item from Universal Clipboard"))
                }.buttonStyle(.plain)
            } else if !deck.notice.isEmpty {
                Text(deck.notice).foregroundStyle(.primary).help(deck.notice)
            } else if !deck.imageHint.isEmpty {
                Text(deck.imageHint).help(deck.imageHint)
            } else if !deck.otherSelection.isEmpty {
                Text(selectionHint)
            } else if deck.prefs.enhancedEnabled && deck.destinationChanged {
                Text(L("已切换应用 · 仅复制", "App changed · Copy only")).foregroundStyle(.orange)
            } else if deck.prefs.enhancedEnabled && deck.targetAllowed && !deck.enhancedReady {
                Button(width < 580 ? L("检查授权", "Check Access") : L("增强模式 · 检查授权", "Enhanced Paste · Check Access")) {
                    deck.go(.settings)
                }.foregroundStyle(.orange)
            } else if deck.hotkeyFailed {
                Button(L("快捷键冲突 · 改用 \(deck.shortcutLabel)", "Shortcut in use · \(deck.shortcutLabel)")) { deck.go(.settings) }.foregroundStyle(.orange)
            } else {
                HStack(spacing: 6) {
                    Image(systemName: deck.prefs.paused ? "pause.circle.fill" : (deck.encrypted ? "lock.fill" : (deck.isLocal ? "lock.open" : "shield.lefthalf.filled")))
                        .foregroundStyle(deck.prefs.paused ? Color.orange : (theme == .dark ? .lilac : .deck))
                    Text(deck.prefs.paused ? L("已暂停", "Paused") : (deck.encrypted ? L("本地加密", "Encrypted") : (deck.isLocal ? L("未加密", "Unencrypted") : L("仅本次会话", "Session only"))))
                    if width >= 420 {
                        let count = deck.results.count
                        Text(verbatim: "·")
                        Text(L("\(count) 条", count == 1 ? "1 item" : "\(count) items"))
                    }
                }.help(deck.prefs.paused ? L("已暂停", "Paused") : (deck.encrypted ? StorageCopy.encrypted : (deck.isLocal ? StorageCopy.local : StorageCopy.memory)))
                if deck.activeShortcut != .none && width > (deck.results.isEmpty ? 620 : 790) {
                    Button { deck.go(.settings) } label: {
                        if deck.results.isEmpty { hint(deck.shortcutLabel, L("打开历史", "Open History")) }
                        else { Key(deck.shortcutLabel) }
                    }.buttonStyle(.plain).help(L("修改历史快捷键", "Change the History shortcut"))
                }
                if deck.encrypted { IconButton(symbol: "lock", help: L("立即锁定", "Lock Now"), size: 23) { deck.lock() } }
            }
            Spacer(minLength: 2)
            if width > (deck.serviceActive && !UIStrings.isChinese ? 1200 : 960) && !deck.results.isEmpty {
                hint("← →", L("选择", "Select"))
                Button { if let item = deck.chosen { deck.pin(item) } } label: {
                    hint("⌘P", deck.chosen?.pinned == true ? L("取消固定", "Unpin") : L("固定", "Pin"))
                }.buttonStyle(.plain)
                Button { deck.requestDeletion() } label: { hint(deck.searchMode ? "⌘⌫" : "⌫", L("删除", "Delete")) }.buttonStyle(.plain)
            }
            if !deck.results.isEmpty {
                if width > 700 {
                    Button { deck.preview(deck.chosen) } label: { hint(!deck.searchMode ? L("空格", "Space") : "⌘Y", L("预览", "Preview")) }.buttonStyle(.plain)
                }
                if width > 830, !deck.showsPlainText, let item = deck.chosen, item.kind != .image,
                   deck.otherSelection.isEmpty || deck.selection.allSatisfy({ $0.kind != .image }) {
                    Button { deck.pick(item,plainText:true) } label: {
                        hint(deck.prefs.plainKey, deck.plainActionTitle)
                    }.buttonStyle(.plain).help(L("去掉格式，保留换行和缩进", "Remove formatting but keep line breaks and indentation."))
                }
                Button { deck.pick(deck.chosen,modifiers:NSEvent.modifierFlags) } label: {
                    if deck.showsPlainText {
                        PlainActionLabel(deck: deck, compact: width < 480)
                    } else {
                        hint(deck.actionKey, actionHint)
                    }
                }.buttonStyle(.plain).layoutPriority(1)
                    .help(deck.actionHelp)
            }
            if deck.results.count > layout.columns {
                Divider().frame(height: 15)
                HStack(spacing: 0) {
                    IconButton(symbol: "chevron.left", help: L("上一条", "Previous Item"), size: 24) { deck.move(-1) }
                    IconButton(symbol: "chevron.right", help: L("下一条", "Next Item"), size: 24) { deck.move(1) }
                }
            }
        }.font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
    }

    private var selectionHint: String {
        let count = deck.selection.count
        return width < 580 ? L("已选 \(count) 条", "\(count) selected") : L("已选 \(count) 条 · 合并文本", "\(count) selected · Combine text")
    }

    private var actionHint: String {
        if deck.plainCopyOnly { return L("复制", "Copy") }
        if deck.serviceActive { return L("插入", "Insert") }
        if deck.enhancedReady {
            if width < 700 { return deck.actionLabel }
            let name = deck.pasteTargetName
            let title = name.count > 16 ? String(name.prefix(15)) + "…" : name
            return L("粘贴到 \(title)", "Paste into \(title)")
        }
        return width < 580 ? deck.actionLabel : L("复制后按 ⌘V 粘贴", "Copy · ⌘V to paste")
    }

    private func hint(_ key: String, _ action: String) -> some View {
        HStack(spacing: 6) { Key(key); Text(action) }.padding(.leading, 4).contentShape(Rectangle())
    }

    private var empty: some View {
        let filtered = !deck.query.isEmpty || deck.scope != .all || deck.currentBoard != nil
        let compact = layout.shelfHeight < 155
        return VStack(spacing: compact ? 6 : 11) {
            if !compact || width >= 580 {
                Image(systemName: filtered ? "magnifyingglass" : (deck.prefs.paused ? "pause.circle" : "doc.on.clipboard"))
                    .font(.system(size: compact ? 24 : 32, weight: .medium)).foregroundStyle(theme == .dark ? Color.lilac : .deck)
            }
            Text(emptyTitle(filtered: filtered)).font(.system(size: 16, weight: .semibold)).lineLimit(2)
            if filtered {
                Button(L("显示全部", "Show All")) { deck.resetSearch() }
            } else if deck.prefs.paused {
                Button(L("恢复记录", "Resume History")) { deck.pause() }
            } else if deck.permission {
                Text(L("在「隐私与安全性」中，始终允许 ClipDeck 从其他 App 粘贴。",
                       "In Privacy & Security, allow ClipDeck to always paste from other apps.")).foregroundStyle(.secondary)
                Button(L("打开隐私设置", "Open Privacy Settings")) { openPrivacy() }
            } else if deck.serviceActive {
                Text(L("按 Esc 取消。复制后，从目标应用的「服务」菜单重新打开。",
                       "Press Esc, copy an item, then reopen ClipDeck from the app’s Services menu.")).foregroundStyle(.secondary)
            } else {
                Text(deck.actionHelp).foregroundStyle(.secondary)
            }
        }.font(.system(size: 13)).multilineTextAlignment(.center)
    }

    private func emptyTitle(filtered: Bool) -> String {
        if filtered {
            return deck.currentBoard != nil && deck.query.isEmpty && deck.scope == .all
                ? L("从历史拖入卡片即可固定", "Drag items from History to this pinboard")
                : L("没有匹配的记录", "No matches")
        }
        if deck.prefs.paused { return L("记录已暂停", "History is paused") }
        if deck.permission { return L("需要读取剪贴板", "Clipboard access required") }
        return deck.imageHint.isEmpty ? L("复制文字或图片试试", "Copy text or an image to get started") : deck.imageHint
    }
}

struct Preview: View {
    @ObservedObject var deck: Deck
    let item: Clip
    @Environment(\.colorScheme) private var theme
    private var plain: Bool { deck.usesPlainText(for: item) }
    var body: some View {
        VStack(spacing: 15) {
            HStack {
                IconButton(symbol: "chevron.left", help: L("返回", "Back")) { deck.go(.library) }
                if deck.serviceActive { ServiceBadge() }
                Label(item.kind.title, systemImage: item.kind.icon).font(.headline)
                Text(verbatim: "·  \(item.displaySource)").lineLimit(1).foregroundStyle(.secondary).help(item.displaySource)
                Spacer(minLength: 0)
                if item.kind != .image { IconButton(symbol:"pencil",help:L("编辑  ⌘E", "Edit  ⌘E")) { deck.begin(.edit,item:item) } }
                IconButton(symbol: item.pinned ? "pin.fill" : "pin", help: item.pinned ? L("取消固定", "Unpin") : L("固定", "Pin")) { deck.pin(item) }
                IconButton(symbol: "trash", help: L("删除", "Delete")) { deck.remove(item) }
                IconButton(symbol: "xmark", help: deck.serviceActive ? L("取消插入", "Cancel Insert") : L("收起", "Close")) { deck.dismiss() }
            }
            Group {
                if item.kind == .image {
                    Picture(item: item, large: true)
                } else if item.kind == .color {
                    RoundedRectangle(cornerRadius: 18).fill(item.color).padding(16)
                } else {
                    ScrollView {
                        Text(verbatim: item.text)
                            .font(.system(size: 15,design: item.code ? .monospaced : .default))
                            .lineSpacing(5).frame(maxWidth: .infinity,alignment: .topLeading).padding(18)
                    }.id(item.id)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.background.opacity(0.7),in: RoundedRectangle(cornerRadius: 16))
                .overlay {
                    if plain {
                        RoundedRectangle(cornerRadius: 16)
                            .strokeBorder(PlainTextStyle.ink(theme), lineWidth: deck.plainModifierHeld ? 2 : 1)
                            .allowsHitTesting(false)
                    }
                }
            ViewThatFits(in: .horizontal) {
                HStack { details; Spacer(); controls }
                VStack(alignment: .leading, spacing: 8) { details; controls }
            }.font(.callout).foregroundStyle(.secondary)
        }.padding(22)
    }

    @ViewBuilder private var details: some View {
        if deck.serviceActive {
            Text(L("仅在你主动调用服务时选择内容。", "Only choose an item if you started this service.")).foregroundStyle(.primary)
        } else {
            let count = item.text.count
            let summary = item.kind == .image || item.kind == .color ? item.text : L("\(count) 个字符", count == 1 ? "1 character" : "\(count) characters")
            let date = item.createdAt.formatted(.dateTime.year().month(.abbreviated).day().hour().minute().locale(UIStrings.locale))
            Text(verbatim: "\(summary)  ·  \(date)")
        }
    }

    private var controls: some View {
        HStack(spacing: 6) {
            IconButton(symbol: "chevron.left", help: L("上一条", "Previous Item")) { deck.move(-1) }
            IconButton(symbol: "chevron.right", help: L("下一条", "Next Item")) { deck.move(1) }
            if plain {
                Button { deck.pick(item,modifiers:NSEvent.modifierFlags) } label: {
                    PlainActionLabel(deck: deck, preview: true)
                }.buttonStyle(.plain).help(deck.actionHelp)
            } else {
                if item.kind != .image {
                    Button("\(deck.plainActionTitle)  \(deck.prefs.plainKey)") { deck.pick(item,plainText:true) }
                }
                let action = deck.plainCopyOnly ? L("复制", "Copy") : deck.actionLabel
                Button("\(action)  \(deck.actionKey)") { deck.pick(item,modifiers:NSEvent.modifierFlags) }
                    .buttonStyle(ActionButton()).help(deck.actionHelp)
            }
        }
    }
}
