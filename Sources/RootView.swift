import SwiftUI

struct Welcome: View {
    @ObservedObject var deck: Deck
    @Environment(\.colorScheme) private var theme
    var body: some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                if geometry.size.width >= 580 { artwork.frame(width: min(232, geometry.size.width - 428)).clipped() }
                ScrollView {
                    introduction.frame(minHeight: geometry.size.height)
                }.scrollBounceBehavior(.basedOnSize)
            }
        }
    }

    private var artwork: some View {
        ZStack {
            LinearGradient(colors: [Color(hex: 0x6777FA),Color(hex: 0x3B3FB7)], startPoint: .topLeading, endPoint: .bottomTrailing)
            Circle().stroke(.white.opacity(0.13),lineWidth: 1).frame(width: 302).offset(x: -5, y: 10)
            Circle().stroke(.white.opacity(0.12),lineWidth: 1).frame(width: 241).offset(x: -5, y: 10)
            RoundedRectangle(cornerRadius: 17).fill(Color(hex: 0xFFAE8B)).frame(width: 137,height: 155)
                .rotationEffect(.degrees(-19)).offset(x: -15, y: -12)
            RoundedRectangle(cornerRadius: 17).fill(Color(hex: 0x93E2D4)).frame(width: 137,height: 155)
                .rotationEffect(.degrees(-7)).offset(x: 1, y: -4)
            VStack(alignment: .leading,spacing: 13) {
                Image(systemName: "doc.on.clipboard.fill").font(.system(size: 26)).foregroundStyle(Color.deck)
                ForEach([92,76,95,54], id: \.self) { w in
                    Capsule().fill(Color(hex: 0xD8DAFA)).frame(width: CGFloat(w),height: 7)
                }
            }.padding(20).background(.white,in: RoundedRectangle(cornerRadius: 17))
                .shadow(color: .black.opacity(0.14),radius: 12,y: 5).rotationEffect(.degrees(9)).offset(x: 13,y: 13)
        }.accessibilityHidden(true)
    }

    private var introduction: some View {
        VStack(alignment: .leading,spacing: 12) {
            HStack(spacing: 8) {
                Mark(side: 30)
                Text(verbatim: "ClipDeck").font(.system(size: 23,weight: .bold,design: .rounded))
                Spacer()
                IconButton(symbol: "xmark",help: L("稍后开启", "Not Now")) { deck.dismiss() }
            }
            Text(deck.activeShortcut == .none
                 ? L("点击菜单栏图标打开历史。", "Open History from the menu bar.")
                 : L("用 \(deck.shortcutLabel) 打开历史。", "Open History with \(deck.shortcutLabel)."))
                .font(.system(size: 16, weight: .semibold))
            VStack(alignment: .leading,spacing: 9) {
                detail("internaldrive", L("默认在锁屏、睡眠或退出时清空历史，包括已固定项。想保留记录，可在设置中开启本地加密。",
                    "By default, ClipDeck clears all items, even pinned ones, when you quit or your Mac locks or sleeps. To keep them, turn on encryption in Settings."))
                detail("shield.lefthalf.filled", L("跳过常见密码管理器和标为保密的内容。其他敏感信息仍可能被记录，可随时暂停。",
                    "ClipDeck skips common password managers and clips marked private. Pause before copying other sensitive data."))
                detail("iphone.and.arrow.forward", L("通用剪贴板可在附近设备粘贴当前内容。历史不会同步。",
                    "Universal Clipboard shares only the current item with nearby devices."))
            }
            HStack {
                Button(L("开启剪贴板历史", "Enable History")) { deck.activate() }.buttonStyle(ActionButton())
                Spacer()
                Button(L("退出", "Quit")) { NSApp.terminate(nil) }.buttonStyle(.plain).foregroundStyle(.secondary)
            }.padding(.top,3)
        }.padding(.horizontal,28).padding(.vertical,24)
    }

    private func detail(_ icon: String, _ title: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).frame(width: 17).foregroundStyle(theme == .dark ? Color.lilac : .deck).accessibilityHidden(true)
            Text(title).font(.system(size: 12.5)).lineSpacing(2).foregroundStyle(.secondary).fixedSize(horizontal: false,vertical: true)
        }
    }
}

struct RootView: View {
    @ObservedObject var deck: Deck
    @Environment(\.colorScheme) private var theme
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 24,style: .continuous)
        GeometryReader { g in
            Group {
                switch deck.page {
                case .compose,.edit,.rename,.newBoard: ComposeView(deck:deck,mode:deck.page)
                case .welcome: Welcome(deck: deck)
                case .library: LibraryView(deck: deck,width: g.size.width,height: g.size.height)
                case .preview:
                    if let item = deck.chosen { Preview(deck: deck,item: item) }
                case .settings: SettingsView(deck: deck, section: deck.settingsTab).id(UIStrings.language)
                case .confirmLocal: LocalWarningView(deck: deck)
                case .openLocal, .storageIssue: StorageStatusView(deck: deck)
                case .remember: RememberView(deck: deck)
                case .setup: VaultView(deck: deck,setup: true)
                case .unlock: VaultView(deck: deck,setup: false)
                case .erase(let choice): ConfirmErase(deck: deck,choice: choice)
                }
            }.frame(width: g.size.width,height: g.size.height)
        }.background(theme == .dark ? Color(hex: 0x202126) : Color(hex: 0xF4F5FA))
            .clipShape(shape).overlay(shape.strokeBorder(.white.opacity(theme == .dark ? 0.15 : 0.90), lineWidth: 1))
            .tint(theme == .dark ? .lilac : .deck)
            .environment(\.locale, UIStrings.locale)
    }
}
