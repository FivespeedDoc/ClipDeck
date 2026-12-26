import SwiftUI
import UniformTypeIdentifiers

extension Clip {
    static let internalType = "org.example.clipdeck.item"
    func dragProvider(plainText: Bool = false) -> NSItemProvider {
        let provider = NSItemProvider()
        let identifier = Data(id.uuidString.utf8)
        provider.registerDataRepresentation(forTypeIdentifier: Self.internalType, visibility: .ownProcess) { send in
            send(identifier,nil); return nil
        }
        if let image {
            provider.registerDataRepresentation(forTypeIdentifier: UTType.png.identifier,visibility: .all) { send in
                send(image,nil); return nil
            }
            provider.registerDataRepresentation(forTypeIdentifier: UTType.tiff.identifier,visibility:.all) { send in
                if let data = ImageCodec.tiff(image) { send(data,nil) }
                else { send(nil,CocoaError(.fileReadCorruptFile)) }
                return nil
            }
        } else {
            if !plainText, let rtf, !rtf.isEmpty, rtf.count <= RichText.limit {
                provider.registerDataRepresentation(forTypeIdentifier: UTType.rtf.identifier, visibility: .all) { send in
                    send(rtf,nil); return nil
                }
            }
            provider.registerObject(text as NSString,visibility: .all)
        }
        return provider
    }
}

struct BoardButton: View {
    @ObservedObject var deck: Deck
    var board: Pinboard?
    var scope: Scope = .all
    @ViewState private var hover = false
    var selected: Bool { deck.currentBoard == board && (board != nil || deck.scope == scope) }
    var body: some View {
        Button { deck.showBoard(board,scope:scope) } label: {
            HStack(spacing: 5) {
                if let board { Circle().fill(Color(hex:board.color)).frame(width:9,height:9) }
                else { Image(systemName: scope == .pins ? "pin.fill" : "clock.arrow.circlepath").font(.system(size: 12)) }
                Text(verbatim: board?.name ?? (scope == .pins ? L("已固定", "Pinned") : L("历史", "History"))).lineLimit(1)
            }.font(.system(size: 13,weight: selected ? .semibold : .regular))
                .padding(.horizontal,11).frame(height: 30)
                .background(selected ? Color.deck : Color.deck.opacity(hover ? 0.17 : 0),in: Capsule())
                .foregroundStyle(selected ? Color.white : Color.primary.opacity(0.8)).contentShape(Capsule())
        }.buttonStyle(.plain).fixedSize()
            .onDrop(of: (scope == .pins || board != nil) ? [Clip.internalType] : [], isTargeted: $hover) { providers in
                guard let source = providers.first else { return false }
                source.loadDataRepresentation(forTypeIdentifier:Clip.internalType) { bytes,_ in
                    guard let bytes, let id = UUID(uuidString:String(decoding:bytes,as:UTF8.self)) else { return }
                    DispatchQueue.main.async { deck.assign(id,to:board) }
                }
                return true
            }
            .contextMenu {
                if let board {
                    Button(L("移除固定板，保留记录", "Remove Pinboard and Keep Items")) { deck.dissolve(board) }
                }
            }
    }
}

struct BoardBar: View {
    @ObservedObject var deck: Deck
    var body: some View {
        HStack(spacing: 2) {
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    HStack(spacing: 2) {
                        BoardButton(deck:deck).id("home")
                        BoardButton(deck:deck,scope:.pins)
                        ForEach(deck.pinboards) { board in
                            BoardButton(deck: deck,board:board).id(board.id.uuidString)
                        }
                    }
                }.scrollIndicators(.hidden).fixedSize(horizontal: deck.pinboards.isEmpty,vertical: true)
                    .onChange(of: deck.currentBoard, initial: true) { reader.scrollTo(deck.currentBoard?.id.uuidString ?? "home") }
            }.frame(height: 33)
            IconButton(symbol:"plus",help:L("新建固定板  ⇧⌘N", "New Pinboard  ⇧⌘N"),size:25) { deck.begin(.newBoard) }
        }
    }
}

struct ComposeView: View {
    @ObservedObject var deck: Deck
    let mode: Page
    @ViewState private var value = ""
    @ViewState private var color = 0x5862E8
    @FocusState private var focus: Bool
    private var short: Bool { mode == .rename || mode == .newBoard }
    private var heading: String {
        switch mode {
        case .newBoard: return L("新建固定板", "New Pinboard")
        case .rename: return L("重命名", "Rename")
        case .edit: return L("编辑文本", "Edit Text")
        default: return L("新建文本", "New Text")
        }
    }
    private func submit() { deck.commit(value,color:color) }
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            Text(heading).font(.system(size:18,weight:.semibold))
            if short {
                TextField(mode == .newBoard ? L("固定板名称", "Pinboard name") : L("名称，留空恢复默认", "Name (leave blank to reset)"),text:$value)
                    .focused($focus).controlSize(.large).onSubmit(submit)
                if mode == .newBoard {
                    HStack(spacing:12) {
                        ForEach([0x5862E8,0xAF58CF,0xEC6487,0xFB8749,0xE4AB20,0x23B69F,0x399FE9],id:\.self) { hue in
                            Button { color = hue } label: {
                                Circle().fill(Color(hex:hue)).frame(width:24,height:24)
                                    .overlay { if hue == color { Image(systemName:"checkmark").foregroundStyle(.white).fontWeight(.bold) } }
                            }.buttonStyle(.plain).accessibilityLabel(String(format:L("颜色 #%06X", "Color #%06X"), hue))
                                .accessibilityValue(hue == color ? L("已选中", "Selected") : "")
                        }
                    }
                    Text(L("拖入卡片即可固定。空固定板仅保留到本次会话结束。", "Drag items here to pin them. Empty pinboards last one session."))
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                TextEditor(text:$value).font(.system(size:15)).scrollContentBackground(.hidden)
                    .padding(12).background(.background,in:RoundedRectangle(cornerRadius:12))
                    .focused($focus).autocorrectionDisabled().accessibilityLabel(heading)
            }
            Spacer(minLength:0)
            HStack {
                Text(deck.error).font(.caption).foregroundStyle(.red)
                Spacer()
                Button(L("取消", "Cancel")) { deck.go(.library) }.fixedSize()
                Button(short ? L("确定", "OK") : L("保存  ⌘↩", "Save  ⌘↩"),action:submit)
                    .buttonStyle(ActionButton()).fixedSize().keyboardShortcut(.return,modifiers:.command)
            }
        }.padding(24).onAppear {
            if mode == .edit { value = deck.editing?.text ?? "" }
            if mode == .rename { value = deck.editing?.title ?? "" }
            DispatchQueue.main.async { if deck.page == mode { focus = true } }
        }
    }
}
