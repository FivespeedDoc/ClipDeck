import SwiftUI

struct LocalWarningView: View {
    @ObservedObject var deck: Deck
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.title)
                Text(L("确认以明文保存历史？", "Save history without encryption?"))
                    .font(.system(size: 20, weight: .semibold))
            }
            Text(L("现有和今后的文字、图片及固定项将以明文保存在这台 Mac 上。任何能读取文件的人或应用都能查看内容，包括可能漏过过滤的密码和验证码。",
                   "Existing and new clips, including images and pinned items, will be saved on this Mac without encryption. Anyone who can read the file can see them, including passwords or codes the filter misses."))
                .lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            if deck.encrypted {
                Text(L("这会替换加密库，并移除已保存的钥匙串密码。", "This replaces the encrypted vault and removes its saved Keychain password."))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Text(L("锁屏、睡眠或退出后仍会保留。建议使用本地加密。", "Items remain after locking, sleep or quitting. Encryption is recommended."))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if !deck.error.isEmpty { Text(deck.error).font(.caption).foregroundStyle(.red) }
            Spacer(minLength: 0)
            HStack {
                if deck.busy { ProgressView().controlSize(.small) }
                Spacer()
                Button(L("取消", "Cancel")) { deck.back() }.keyboardShortcut(.cancelAction)
                Button(L("仍然保存为明文", "Save Unencrypted")) { deck.confirmLocal() }
                    .buttonStyle(ActionButton(destructive: true)).fixedSize()
            }
        }.padding(26).disabled(deck.busy)
    }
}

struct StorageStatusView: View {
    @ObservedObject var deck: Deck
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            if deck.page == .openLocal {
                ProgressView(L("正在读取本机历史…", "Opening local history…"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Text(deck.requiresConsent ? L("发现未加密的历史", "Unencrypted history found") : L("无法打开历史文件", "Can’t open history"))
                    .font(.system(size: 19, weight: .semibold))
                Text(deck.requiresConsent
                     ? L("未确认保存方式，已暂停记录。确认后才会打开这个文件并继续以明文保存。", "Recording is paused. Review the storage warning before opening this file and continuing without encryption.")
                     : L("已暂停记录，原文件保持不变。请检查文件权限或版本后重试。", "Recording is paused. The original file is unchanged. Check file permissions or the app version and try again."))
                    .foregroundStyle(.secondary).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                Spacer()
                HStack {
                    Button(L("关闭", "Close")) { deck.dismiss() }
                    Spacer()
                    Button(L("重试", "Retry")) { deck.retryStorage() }
                    if deck.requiresConsent {
                        Button(L("查看风险…", "Review Risks…")) { deck.go(.confirmLocal) }
                    }
                }.disabled(deck.busy)
            }
        }.padding(26)
    }
}

struct RememberView: View {
    @ObservedObject var deck: Deck
    @ViewState private var password = ""
    @FocusState private var focused: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Label(L("存入本机钥匙串", "Save to Keychain"), systemImage: "key.fill")
                .font(.system(size: 20, weight: .semibold))
            Text(StorageCopy.keychain).foregroundStyle(.secondary).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            SecureField(L("当前 ClipDeck 密码", "Current ClipDeck password"), text: $password)
                .focused($focused).onSubmit(submit)
            if !deck.error.isEmpty { Text(deck.error).foregroundStyle(.red).font(.callout) }
            Spacer(minLength: 0)
            HStack {
                Button(L("取消", "Cancel")) { deck.back() }
                Spacer()
                if deck.busy { ProgressView().controlSize(.small) }
                Button(L("存入钥匙串", "Save to Keychain"), action: submit)
                    .buttonStyle(ActionButton()).disabled(password.isEmpty)
            }
        }.padding(26).controlSize(.large).disabled(deck.busy)
            .onAppear { focused = true }.onDisappear { password = "" }
    }

    private func submit() {
        deck.rememberPassword(password)
        password = ""
    }
}
