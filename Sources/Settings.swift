import SwiftUI
import ServiceManagement

@MainActor func openPrivacy() {
    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy") {
        NSWorkspace.shared.open(url)
    }
}

enum StorageCopy {
    static var memory: String {
        L("ClipDeck 只在内存中保留历史，不保存历史文件。收起面板后仍可查看。锁屏、睡眠或退出 ClipDeck 会清空所有记录，包括已固定项。",
          "ClipDeck keeps history in memory without saving a file. Closing the panel keeps your items. Quitting ClipDeck, locking your Mac or putting it to sleep clears all items, even pinned ones.")
    }

    static var local: String {
        L("历史保存在这台 Mac 上，重启后自动加载。任何能读取历史文件的人或应用都能查看内容。",
          "This Mac loads your history automatically. Anyone with file access can read your clips.")
    }

    static var keychain: String {
        L("密码仅存入这台 Mac 的钥匙串。登录后，点按解锁可能无需再次验证身份。",
          "Save the password in this Mac’s Keychain. While signed in, you may be able to unlock with one click.")
    }

    static var encrypted: String {
        L("历史加密保存在这台 Mac 上。锁屏、睡眠或退出 ClipDeck 后，历史会保留并自动锁定。解锁后即可查看历史并继续记录新内容。",
          "Your history stays encrypted on this Mac when you quit ClipDeck or your Mac locks or sleeps. Unlock with your password or Keychain to view history and resume recording.")
    }
}

struct SettingsView: View {
    @ObservedObject var deck: Deck
    @ViewState private var section: Int

    init(deck: Deck, section: Int = 0) {
        self.deck = deck
        _section = ViewState(initialValue: section)
    }
    @ViewState private var login = SMAppService.mainApp.status == .enabled

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                IconButton(symbol: "chevron.left", help: L("返回剪贴板历史", "Back to History")) { deck.go(.library) }
                Text(L("设置", "Settings")).font(.system(size: 17, weight: .semibold)).fixedSize()
                Spacer(minLength: 0)
                ViewThatFits(in: .horizontal) {
                    sections.pickerStyle(.segmented).fixedSize()
                    sections.pickerStyle(.menu)
                }
                Spacer(minLength: 0)
                IconButton(symbol: "xmark", help: L("收起", "Close")) { deck.dismiss() }
            }
            Group {
                switch section {
                case 1: ScrollView { privacy }.scrollBounceBehavior(.basedOnSize)
                case 2: exclusions
                default: ScrollView { general }.scrollBounceBehavior(.basedOnSize)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Divider()
            HStack {
                if !deck.error.isEmpty {
                    Text(deck.error).foregroundStyle(.red).lineLimit(2).help(deck.error)
                } else if !deck.notice.isEmpty {
                    Text(deck.notice).lineLimit(2).help(deck.notice)
                } else {
                    Text(versionLabel).lineLimit(1)
                }
                Spacer(minLength: 4)
                Button(L("退出 ClipDeck", "Quit ClipDeck")) { NSApp.terminate(nil) }.fixedSize()
                Button(L("完成", "Done")) { deck.go(.library) }.buttonStyle(.borderedProminent).fixedSize()
            }.font(.system(size: 12)).foregroundStyle(.secondary)
        }.padding(22).disabled(deck.busy).onChange(of: section) { deck.error = ""; deck.recordingShortcut = false }
    }

    private var sections: some View {
        Picker(L("设置", "Settings"), selection: $section) {
            Text(L("通用", "General")).tag(0)
            Text(L("隐私与存储", "Privacy & Storage")).tag(1)
            Text(L("忽略应用", "Ignored Apps")).tag(2)
        }.labelsHidden()
    }

    private var versionLabel: String {
        let count = deck.history.items.count
        return L("ClipDeck \(UIStrings.appVersion)  ·  \(count) 条记录",
                 "ClipDeck \(UIStrings.appVersion)  ·  \(count) \(count == 1 ? "item" : "items")")
    }

    private func row<Content: View>(_ title: String, _ caption: String = "", @ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 13, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                if !caption.isEmpty {
                    Text(caption).font(.system(size: 11.5)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true).lineSpacing(2)
                }
            }
            Spacer(minLength: 5)
            content().fixedSize()
        }.frame(minHeight: 31)
    }

    private func toggle(_ name: String, _ key: WritableKeyPath<Preferences,Bool>) -> some View {
        Toggle(name, isOn: Binding(get: { deck.prefs[keyPath:key] },set: { deck.change(key,$0) }))
            .labelsHidden().toggleStyle(.switch).controlSize(.small)
    }

    private var shortcutHint: String {
        if deck.recordingShortcut {
            return L("按下组合键或 F1–F20，按 Esc 取消。", "Press a shortcut or F1–F20. Esc cancels.")
        }
        if deck.hotkeyFailed {
            if deck.temporaryShortcut == nil { return L("快捷键不可用，请重新录制。", "Shortcut unavailable. Record a new one.") }
            return L("\(deck.prefs.shortcut.title) 不可用，暂用 \(deck.shortcutLabel)。",
                     "\(deck.prefs.shortcut.title) is unavailable. Using \(deck.shortcutLabel) for now.")
        }
        if deck.activeShortcut == .none {
            return L("点菜单栏图标打开，或录制快捷键。", "Use the menu bar icon or record a shortcut.")
        }
        if deck.shortcutVerified {
            return L("快捷键可用，点按更改。", "Shortcut verified. Click to change it.")
        }
        return L("点按右侧按键更改。", "Click the shortcut to change it.")
    }

    private var shortcutRow: some View {
        let label = L("剪贴板历史快捷键", "History Shortcut")
        let options = L("预设快捷键或停用", "Choose a preset or turn off the shortcut")
        let shortcut = deck.activeShortcut.title
        return row(label, shortcutHint) {
            HStack(spacing: 6) {
                Button { deck.toggleRecording() } label: {
                    HStack(spacing: 7) {
                        Image(systemName: deck.recordingShortcut ? "record.circle" : "keyboard")
                        Text(deck.recordingShortcut ? L("按下组合键…", "Press keys…") : shortcut)
                            .font(.system(size:13,weight:.semibold,design:.rounded))
                    }.frame(minWidth:102)
                }
                .help(L("点按后按下新快捷键", "Click, then press a new shortcut"))
                .accessibilityLabel(label)
                .accessibilityValue(Text(deck.recordingShortcut ? L("正在录制", "Recording") : shortcut))
                Menu {
                    Button(L("录制快捷键…", "Record Shortcut…")) { if !deck.recordingShortcut { deck.toggleRecording() } }
                    Divider()
                    ForEach(Shortcut.presets,id: \.self) { key in
                        let name = key.title
                        Button(key == .paste ? L("\(name)（默认）", "\(name) (Default)") : name) { deck.setShortcut(key) }
                    }
                } label: { Image(systemName:"chevron.down") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help(options).accessibilityLabel(options)
            }
        }
    }

    private var accessCaption: String {
        if deck.destinationChanged {
            return L("已切换应用，请在新输入框重新打开历史。", "App changed. Reopen History in the new text field.")
        }
        if !deck.targetAllowed {
            return L("从目标应用打开历史以查看授权。", "Open History in the target app to check access.")
        }
        switch deck.enhancedAccess {
        case .none: return L("尚未获准向「\(deck.pasteTargetName)」发送按键", "Access needed for \(deck.pasteTargetName)")
        case .target: return L("已允许向「\(deck.pasteTargetName)」发送按键", "Allowed to send keystrokes to \(deck.pasteTargetName)")
        case .global: return L("已允许向所有应用发送按键", "Allowed to send keystrokes to all apps")
        }
    }

    private var accessHint: String {
        let pane = EnhancedPaste.permissionName
        if #available(macOS 27.3, *) {
            return L("隐私与安全性 → \(pane) → ＋ → ClipDeck → 选取 App",
                     "Privacy & Security → \(pane) → + → ClipDeck → Choose Apps")
        }
        return L("隐私与安全性 → \(pane) → ClipDeck", "Privacy & Security → \(pane) → ClipDeck")
    }

    private var languageRow: some View {
        let label = L("语言", "Language")
        return HStack {
            Label(label, systemImage: "globe").font(.system(size: 13, weight: .medium))
            Spacer()
            Picker(label, selection: Binding(get: { deck.prefs.language }, set: { deck.setLanguage($0) })) {
                ForEach(InterfaceLanguage.allCases, id: \.self) { language in
                    Text(verbatim: language.title).tag(language)
                }
            }.labelsHidden().accessibilityLabel(label).frame(width: 158)
        }.frame(minHeight: 29)
    }

    private var general: some View {
        VStack(spacing: 8) {
            languageRow
            shortcutRow
            row(L("增强模式", "Enhanced Paste"),
                L("授权后，双击或按回车直接粘贴到原应用。", "With permission, double-click or press Return to paste into the original app.")) {
                Toggle(L("增强模式", "Enhanced Paste"), isOn:Binding(get:{ deck.prefs.enhancedEnabled },
                    set:{ deck.change(\.enhanced,$0) })).labelsHidden().toggleStyle(.switch).controlSize(.small)
                    .disabled(deck.serviceActive)
            }.help(L("向原应用发送一次 ⌘V。⌘C 只复制。", "Sends ⌘V once. Use ⌘C to copy only."))
            if deck.prefs.enhancedEnabled && !deck.serviceActive {
                row(accessCaption, accessHint) {
                    Button(deck.enhancedAccess == .none ? L("申请权限…", "Request Access…") : L("管理权限…", "Manage Access…")) {
                        let request = deck.enhancedAccess == .none
                        deck.dismiss()
                        EnhancedPaste.openSettings(request:request)
                    }
                }
            }
            row(L("登录时打开", "Open at Login")) {
                Toggle(L("登录时打开", "Open at Login"), isOn: Binding(get: { login }, set: { enable in
                    do {
                        if enable { try SMAppService.mainApp.register() }
                        else { try SMAppService.mainApp.unregister() }
                        login = SMAppService.mainApp.status == .enabled
                        deck.error = login == enable ? "" : L("请在系统设置的「登录项」中允许 ClipDeck。", "Allow ClipDeck in System Settings → Login Items.")
                    } catch {
                        deck.error = L("无法更改登录项。请先将 ClipDeck 移到「应用程序」。", "Can’t change login items. Move ClipDeck to Applications first.")
                    }
                })).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            Divider()
            row(L("通用剪贴板", "Universal Clipboard"),
                L("跨设备粘贴。收到的内容经确认后才加入历史。", "Paste across devices. Confirm incoming items to save them.")) {
                toggle(L("通用剪贴板", "Universal Clipboard"), \.handoff)
            }
            row(L("默认使用纯文本", "Plain Text by Default"),
                L("去除字体和颜色，保留换行和缩进。", "Remove fonts and colors. Keep line breaks and indentation.")) {
                Toggle(L("默认使用纯文本", "Plain Text by Default"),isOn:Binding(get:{ deck.prefs.plainByDefault },
                    set:{ deck.change(\.alwaysPlain,$0) })).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }.help(L("图片不受影响。", "Images are unaffected."))
            row(L("去格式快捷键", "Plain Text Shortcut"),
                L("也可按住 \(deck.prefs.modifier.rawValue) 双击，或按 \(deck.prefs.modifier.quickLabel)⌘1–9。",
                  "Hold \(deck.prefs.modifier.rawValue) and double-click or press \(deck.prefs.modifier.quickLabel)⌘1–9.")) {
                Picker(L("去格式修饰键", "Paste Plain Modifier"),selection: Binding(get: { deck.prefs.modifier },set: { deck.change(\.plainModifier,$0) })) {
                    ForEach(PlainModifier.allCases,id:\.self) { key in Text(key.rawValue + " ↩").tag(key) }
                }.labelsHidden().frame(width:106)
            }
            Divider()
            row(L("通过 macOS 服务插入", "Insert via macOS Services"),
                L("在支持的编辑器中按 ⌃⇧⌘V，或选「服务 → 从 ClipDeck 插入」。", "In supported editors, use ⌃⇧⌘V or Services → Insert from ClipDeck.")) {
                toggle(L("通过 macOS 服务插入", "Insert via macOS Services"), \.direct)
            }.help(L("由编辑器插入所选内容，无需授权 ClipDeck 控制其他应用。", "The editor inserts the item without giving ClipDeck control of other apps."))
            if deck.permission {
                row(L("剪贴板读取受限", "Clipboard Access Limited"),
                    L("在「从其他 App 粘贴」中选择「始终允许」。", "Choose Always Allow under Paste from Other Apps.")) {
                    Button(L("隐私设置", "Privacy Settings")) { openPrivacy() }
                }
            }
        }.task(id:deck.prefs.enhancedEnabled) {
            while !Task.isCancelled && deck.visible && deck.page == .settings && deck.prefs.enhancedEnabled {
                deck.refreshAccess()
                try? await Task.sleep(for:.seconds(1))
            }
        }
    }

    private func storageOption<Actions: View>(_ title: String, _ description: String, active: Bool,
                                                @ViewBuilder actions: () -> Actions) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(title).font(.system(size: 13, weight: .semibold))
                if active {
                    Text(L("当前模式", "Current")).font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.accentColor).padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.11), in: Capsule()).fixedSize()
                }
                Spacer(minLength: 0)
                actions()
            }
            Text(description).font(.system(size: 12)).foregroundStyle(.primary.opacity(0.72))
                .lineSpacing(2).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var storage: some View {
        if deck.encrypted {
            storageOption(L("本地加密保存", "Encrypted History"), StorageCopy.encrypted, active: true) {
                Button(L("立即锁定", "Lock Now")) { deck.lock() }
            }
        } else if deck.isLocal {
            storageOption(L("本地保存（未加密）", "Local · Unencrypted"), StorageCopy.local, active: true) {
                Button(L("改为仅内存…", "Use Memory Only…")) { deck.go(.erase(.local)) }
            }
        } else {
            storageOption(L("仅保存在内存中", "Memory Only"), StorageCopy.memory, active: true) { EmptyView() }
        }
        if deck.encrypted || deck.prefs.savedPasswordID != nil {
            row(L("钥匙串解锁", "Keychain Unlock"),
                deck.prefs.savedPasswordID == nil ? StorageCopy.keychain :
                    (deck.hasKeychainPassword
                        ? L("密码已存入本机钥匙串。移除后需手动输入密码。", "Password saved on this Mac. Removing it requires manual entry next time.")
                        : L("旧密码仍保存在本机钥匙串中，请移除。", "Remove the old password from this Mac’s Keychain."))) {
                if deck.prefs.savedPasswordID != nil {
                    Button(L("移除密码…", "Remove Password…")) { deck.go(.erase(.keychain)) }
                } else {
                    Button(L("存入钥匙串…", "Save to Keychain…")) { deck.go(.remember) }
                }
            }
        }
        if !deck.encrypted {
            storageOption(L("本地加密保存", "Encrypted History"),
                L("将现有和今后的记录加密保存在这台 Mac 上。锁屏、睡眠或退出后，可用密码或钥匙串解锁。未固定的记录仍会按期清理。",
                  "Encrypt existing and new items on this Mac. Unlock with your password or Keychain after you quit ClipDeck or your Mac locks or sleeps. Unpinned items still expire."), active: false) {
                Button(L("开启本地加密…", "Set Up Encryption…")) { deck.go(.setup) }.disabled(!deck.canEncrypt)
            }
        }
        if !deck.isLocal {
            storageOption(L("本地保存（未加密）", "Local · Unencrypted"), StorageCopy.local, active: false) {
                Button(L("明文保存…", "Save Unencrypted…")) { deck.go(.confirmLocal) }.disabled(!deck.canEncrypt)
            }
        }
        if deck.encrypted {
            row(L("切换到仅内存模式", "Switch to Memory Only"),
                L("删除加密库会永久清空历史，包括已固定项。", "Deleting the vault permanently clears all history, including pinned items.")) {
                Button(L("删除加密库…", "Delete Vault…"), role: .destructive) { deck.go(.erase(.vault)) }
            }
        }
    }

    private var privacy: some View {
        VStack(spacing: deck.encrypted ? 9 : 12) {
            row(L("过滤敏感文本", "Filter Sensitive Text"),
                L("验证码、卡号和密钥可能漏判。复制敏感信息前请暂停记录。", "Filters can miss codes, card numbers and keys. Pause before copying sensitive data.")) {
                toggle(L("过滤敏感文本", "Filter Sensitive Text"), \.filter)
            }
            row(L("接收访达图片", "Images from Finder"),
                L("仅导入单张本地图片，不保存文件路径。", "Import one local image at a time without storing its file path.")) {
                Toggle(L("接收访达图片", "Images from Finder"),isOn:Binding(get:{ deck.prefs.finderImages == true },
                    set:{ deck.change(\.finderImages,$0) })).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }.help(L("截图和网页图片默认记录。", "Screenshots and web images are saved by default."))
            row(L("保留时间", "Keep Unpinned Items"),
                L("仅适用于未固定记录。缩短期限会立即清除过期记录。", "Shortening this period removes expired items immediately.")) {
                Picker(L("保留时间", "Retention Period"),selection: Binding(get: { deck.prefs.hours },set: { deck.change(\.hours,$0); deck.trim() })) {
                    Text(L("1 小时", "1 hour")).tag(1)
                    Text(L("24 小时", "24 hours")).tag(24)
                    Text(L("7 天", "7 days")).tag(168)
                    Text(L("30 天", "30 days")).tag(720)
                }.labelsHidden().frame(width: 113)
            }
            row(L("记录上限", "History Limit"),
                L("上限 48 MiB，固定项最多 20 条、24 MiB。", "48 MiB total. Pin up to 20 items or 24 MiB.")) {
                Picker(L("记录上限", "History Limit"), selection: Binding(get: { deck.prefs.limit },set: { deck.change(\.limit,$0); deck.trim() })) {
                    ForEach([50,100,200,500],id: \.self) { count in
                        Text(L("\(count) 条", "\(count) items")).tag(count)
                    }
                }.labelsHidden().frame(width: 113)
            }
            Divider()
            storage
            Divider()
            row(L("清理历史", "Clear History"),
                L("保留系统剪贴板内容。", "The system clipboard stays unchanged.")) {
                Button(L("清空未固定…", "Clear Unpinned…")) { deck.go(.erase(.unpinned)) }
                Button(L("清空全部…", "Clear All…"), role: .destructive) { deck.go(.erase(.all)) }
            }
        }
    }

    private var exclusions: some View {
        VStack(alignment: .leading, spacing: 13) {
            row(L("忽略新复制的内容", "Skip New Copies"),
                L("自动忽略常见密码管理器和保密标记。来源判断可能有误。", "Skips common password managers and private items. App detection can be inaccurate.")) {
                Menu(L("添加应用…", "Add App…")) {
                    ForEach(runningApps, id: \.processIdentifier) { app in
                        if let id = app.bundleIdentifier { Button(app.localizedName ?? id) { deck.exclude(id) } }
                    }
                }.frame(width: 132).help(L("从运行中的应用选取", "Choose from running apps"))
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if deck.prefs.excluded.isEmpty {
                        Text(L("尚未添加应用", "No apps added")).foregroundStyle(.secondary)
                            .padding(.vertical, 55).frame(maxWidth: .infinity)
                    }
                    ForEach(deck.prefs.excluded, id: \.self) { id in
                        HStack(spacing: 9) {
                            Text(verbatim:id).font(.system(size: 12,design: .monospaced)).lineLimit(1).help(id)
                            Spacer()
                            IconButton(symbol: "minus.circle", help: L("恢复记录 \(id)", "Resume recording from \(id)")) {
                                deck.change(\.excluded, deck.prefs.excluded.filter { $0 != id })
                            }
                        }.padding(.vertical, 3)
                    }
                }.padding(.horizontal, 14)
            }.background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
            Text(L("也可右键点按记录来忽略来源应用。已有记录会保留。", "Right-click an item to ignore its source app. Existing items stay in History."))
                .font(.callout).foregroundStyle(.secondary)
        }
    }
    private var runningApps: [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { app in
            app.activationPolicy == .regular && app.bundleIdentifier.map { !deck.exclusions.contains($0) } == true
        }.sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
    }
}

struct VaultView: View {
    @ObservedObject var deck: Deck
    var setup: Bool
    @ViewState private var password = ""
    @ViewState private var confirmation = ""
    @ViewState private var remember = false
    @FocusState private var focus: Int?

    var body: some View {
        VStack(spacing: 13) {
            HStack {
                Image(systemName: setup ? "lock.shield" : "lock.fill").foregroundStyle(Color.deck).font(.title).accessibilityHidden(true)
                Text(setup ? L("开启本地加密", "Set Up Encryption") : L("解锁 ClipDeck", "Unlock ClipDeck"))
                    .font(.system(size: 20,weight: .semibold))
                Spacer()
                IconButton(symbol: "xmark", help: L("关闭", "Close")) { deck.dismiss() }
            }
            Text(setup
                 ? L("ClipDeck 会将现有和今后的记录加密保存在这台 Mac 上。锁屏、睡眠或退出后需重新解锁。未固定记录仍会按期清理。",
                     "ClipDeck saves your history in an encrypted file on this Mac. It locks when you quit ClipDeck or your Mac locks or sleeps. Unpinned items still expire.")
                 : (deck.hasKeychainPassword
                    ? L("用本机钥匙串或 ClipDeck 密码解锁。锁定期间复制的内容不会加入历史。",
                        "Use Keychain or your ClipDeck password. Items copied while locked won’t be added to history.")
                    : L("历史已加密保存在这台 Mac 上。请输入设置加密时创建的密码。锁定期间复制的内容不会加入历史。",
                        "Your history is encrypted on this Mac. Enter the password you created in ClipDeck. Items copied while locked won’t be added to history.")))
                .foregroundStyle(.secondary).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if setup {
                Text(L("请设置至少 8 个字符的独立密码。若忘记密码且钥匙串不可用，历史将无法恢复。",
                       "Use at least 8 characters. Keep a copy of your password. Without it or a working Keychain entry, you can’t recover your history."))
                    .font(.callout).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !setup && deck.hasKeychainPassword {
                Button { deck.unlockWithKeychain() } label: {
                    Label(L("用钥匙串解锁", "Unlock with Keychain"), systemImage: "key.fill")
                        .frame(maxWidth: .infinity)
                }.buttonStyle(.borderedProminent)
            }
            SecureField(setup ? L("新密码", "New password") : L("加密库密码", "Vault password"), text: $password)
                .focused($focus,equals: 1)
                .onSubmit { if setup { focus = 2 } else { submit() } }
            if setup {
                SecureField(L("再次输入密码", "Confirm password"),text: $confirmation)
                    .focused($focus,equals: 2).onSubmit { submit() }
            }
            if deck.prefs.savedPasswordID == nil {
                Toggle(L("将密码存入本机钥匙串", "Save password in this Mac’s Keychain"), isOn: $remember)
                    .toggleStyle(.checkbox).controlSize(.regular).frame(maxWidth: .infinity, alignment: .leading)
                    .help(StorageCopy.keychain)
                if remember {
                    Text(L("登录后，点按解锁可能无需再次验证身份。", "While signed in, one click may be enough to unlock."))
                        .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Text(deck.error).foregroundStyle(.red).font(.callout).frame(maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 0)
            HStack {
                if setup {
                    Button(L("取消", "Cancel")) { deck.go(.settings) }
                } else {
                    Button(L("忘记密码？删除加密库…", "Forgot password? Delete vault…")) { deck.go(.erase(.vault)) }
                        .buttonStyle(.plain).foregroundStyle(.secondary).font(.callout)
                }
                Spacer()
                if deck.busy { ProgressView().controlSize(.small) }
                Button(setup ? L("加密保存", "Encrypt & Save") : L("解锁", "Unlock"), action: submit)
                    .buttonStyle(ActionButton()).fixedSize()
            }
        }.padding(28).controlSize(.large).disabled(deck.busy)
            .onAppear { DispatchQueue.main.async { focus = 1 } }.onDisappear { password = ""; confirmation = "" }
    }

    private func submit() {
        deck.authenticate(password: password, confirmation: confirmation, remember: remember)
        password = ""
        confirmation = ""
        focus = 1
    }
}

struct ConfirmErase: View {
    @ObservedObject var deck: Deck
    let choice: ClearChoice

    private var warning: String {
        switch choice {
        case .chosen:
            let count = deck.selection.count
            if count == 1 {
                return L("所选记录会永久删除，即使已固定也无法恢复。", "This permanently deletes the selected item, even if it’s pinned.")
            }
            return L("所选的 \(count) 条记录会永久删除，包括其中的已固定项。", "This permanently deletes all \(count) selected items, including any pinned items.")
        case .local:
            return L("将删除本机未加密的历史文件。本次会话仍可查看记录，锁屏、睡眠或退出后将全部清空，包括已固定项。",
                     "The unencrypted file will be deleted. All items stay in memory until you quit ClipDeck or your Mac locks or sleeps, including pinned items.")
        case .keychain:
            return L("仅移除钥匙串中的 ClipDeck 密码，加密历史会保留。请先确认你记得密码，否则以后可能无法解锁。",
                     "This removes the ClipDeck password from Keychain. Your history stays encrypted. Make sure you know the password before continuing.")
        case .vault:
            if deck.hasKeychainPassword {
                return L("这会永久删除加密库、全部历史和保存在本机钥匙串中的密码。之后仅使用内存。",
                         "This permanently deletes all history, the encrypted file and its saved Keychain password. ClipDeck will use memory only.")
            }
            return L("这会永久删除本机加密库和全部历史，包括已固定项。之后的新记录仅保存在内存中。系统剪贴板内容不变。",
                     "This permanently deletes the encrypted file and all history, including pinned items. ClipDeck will use memory only. The system clipboard stays unchanged.")
        case .all:
            return L("所有记录（含已固定项）会永久删除。系统剪贴板内容保留。",
                     "This permanently deletes all items, including pinned ones. The system clipboard stays unchanged.")
        case .unpinned:
            return L("所有未固定记录会永久删除。已固定项和系统剪贴板内容保留。",
                     "This permanently deletes unpinned items. Pinned items and the system clipboard stay unchanged.")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("\(choice.title)？", "\(choice.title)?")).font(.system(size: 19,weight: .semibold))
            Text(warning).foregroundStyle(.secondary).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            if !deck.error.isEmpty { Text(deck.error).foregroundStyle(.red).font(.caption) }
            Spacer(minLength: 0)
            HStack {
                Spacer()
                Button(L("取消", "Cancel")) { deck.back() }
                Button(choice.title) { deck.clear(choice) }.buttonStyle(ActionButton(destructive: true))
            }
        }.padding(24).disabled(deck.busy)
    }
}
