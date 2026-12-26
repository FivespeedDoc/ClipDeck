import AppKit
import SwiftUI

enum HistoryStorage { case memory, local, encrypted, unavailable }

enum Page: Equatable {
    case confirmLocal, openLocal, storageIssue, remember
    case compose, rename, edit, newBoard
    case welcome, library, preview, settings, setup, unlock, erase(ClearChoice)
    var passwordEntry: Bool { self == .setup || self == .unlock || self == .remember }
    var size: CGSize {
        switch self {
        case .rename,.newBoard: return CGSize(width: 456, height: 252)
        case .compose,.edit: return CGSize(width: 586, height: 372)
        case .library: return CGSize(width: 1228, height: 322)
        case .preview: return CGSize(width: 696, height: 454)
        case .settings: return CGSize(width: 624, height: 616)
        case .welcome: return CGSize(width: 660, height: 332)
        case .unlock: return CGSize(width: 472, height: 370)
        case .remember: return CGSize(width: 464, height: 286)
        case .confirmLocal: return CGSize(width: 490, height: 306)
        case .openLocal, .storageIssue: return CGSize(width: 462, height: 235)
        case .setup: return CGSize(width: 482, height: 420)
        case .erase: return CGSize(width: 428, height: 228)
        }
    }
}

enum ClearChoice {
    case chosen, unpinned, all, vault, local, keychain

    var title: String {
        switch self {
        case .chosen: return L("删除所选记录", "Delete Selected Items")
        case .unpinned: return L("清空未固定记录", "Clear Unpinned Items")
        case .all: return L("清空全部历史", "Clear All History")
        case .vault: return L("删除加密库", "Delete Vault")
        case .local: return L("切换到仅内存模式", "Switch to Memory Only")
        case .keychain: return L("从钥匙串移除密码", "Remove from Keychain")
        }
    }
}

enum PlainModifier: String, CaseIterable, Codable {
    case shift = "⇧", control = "⌃", option = "⌥", command = "⌘"
    var flag: NSEvent.ModifierFlags {
        switch self {
        case .shift: return .shift
        case .command: return .command
        case .control: return .control
        case .option: return .option
        }
    }
    var quickFlag: NSEvent.ModifierFlags { self == .command ? .shift : flag }
    var quickLabel: String { self == .command ? "⇧" : rawValue }
}

struct Preferences: Codable {
    // Optional for 1.6 and earlier. An unknown language must not invalidate
    // the remaining preferences, particularly shortcut and privacy settings.
    // Only the explicit opt-in and a nonsecret vault identifier, never a credential.
    var allowPlainHistory: Bool?
    var savedPasswordID: String?
    var languageID: String?
    var language: InterfaceLanguage { languageID.flatMap(InterfaceLanguage.init(rawValue:)) ?? .system }
    var finderImages: Bool?
    var alwaysPlain: Bool?
    var plainModifier: PlainModifier?
    var modifier: PlainModifier { plainModifier ?? .shift }
    var plainKey: String { modifier.rawValue + "↩" }
    var plainByDefault: Bool { alwaysPlain == true }
    var panelHeight: Int?
    var accepted = false
    var paused = false
    var handoff = true
    var filter = true
    // Reuse the existing preference. It now gates only output-only macOS Services.
    var direct = true
    // Never infer permission to send keystrokes from the 1.4 Services switch.
    var enhanced: Bool?
    var enhancedEnabled: Bool { enhanced == true }
    var directRevision: Int? = 1
    var limit = 100
    var hours = 24
    var shortcut = Shortcut.paste
    var excluded: [String] = []
}

// Keep the newest pending snapshot only, so rapid copies cannot queue an
// unbounded number of image buffers while storage is slow.
private final class Disk {
    private let queue = DispatchQueue(label: "clipdeck.local-vault", qos: .userInitiated)
    private let vault: Vault
    private let mutex = NSLock()
    private var pending: [Clip]?
    private var scheduled = false
    init(_ vault: Vault) { self.vault = vault }

    func perform<T>(_ operation: @escaping (Vault) throws -> T, then: @escaping (Result<T, Error>) -> Void) {
        queue.async { [self] in
            let result = Result { try operation(vault) }
            DispatchQueue.main.async { then(result) }
        }
    }

    func write(_ items: [Clip], then: @escaping (Bool) -> Void) {
        mutex.lock()
        pending = items
        defer { mutex.unlock() }
        if scheduled { return }
        scheduled = true
        queue.async { [self] in
            while true {
                mutex.lock()
                guard let latest = pending else {
                    scheduled = false
                    mutex.unlock()
                    return
                }
                pending = nil
                mutex.unlock()
                let success = autoreleasepool { (try? vault.save(latest)) != nil }
                DispatchQueue.main.async { then(success) }
            }
        }
    }

    func lock() { queue.async { [self] in vault.lock() } }
    func finish() { queue.sync { vault.lock() } }
}

@MainActor final class Deck: ObservableObject {
    @Published private(set) var history = History()
    @Published private(set) var results: [Clip] = []
    @Published private(set) var selected: UUID?
    @Published private(set) var prefs: Preferences
    // Presentation only. Paste always uses the flags from its triggering
    // event, never a cached value from a previous gesture or focus session.
    @Published private var heldModifiers: NSEvent.ModifierFlags = []
    var plainModifierHeld: Bool { heldModifiers.contains(prefs.modifier.flag) }
    var plainCopyOnly: Bool { prefs.modifier != .option && heldModifiers.contains(.option) }
    func usesPlainText(for item: Clip) -> Bool {
        item.kind != .image && (plainModifierHeld || prefs.plainByDefault)
    }
    var showsPlainText: Bool {
        guard let item = chosen, usesPlainText(for:item) else { return false }
        return otherSelection.isEmpty || !selection.contains(where: { $0.kind == .image })
    }

    func updatePlainModifiers(_ flags: NSEvent.ModifierFlags) {
        let relevant: NSEvent.ModifierFlags = visible && (page == .library || page == .preview)
            ? flags.intersection([prefs.modifier.flag, .option]) : []
        if heldModifiers != relevant { heldModifiers = relevant }
    }

    @Published var otherSelection = Set<UUID>()
    @Published var pinboards: [Pinboard] = []
    @Published var currentBoard: Pinboard? { didSet { if !combiningFilters && oldValue != currentBoard { refresh(reset: true) } } }
    @Published var searchMode = false
    private var selectionStart: UUID?
    private var editingID: UUID?
    @Published var page: Page = .welcome
    @Published var query = "" { didSet { if !combiningFilters && oldValue != query { refresh(reset: true) } } }
    @Published var scope: Scope = .all { didSet { if !combiningFilters && oldValue != scope { refresh(reset: true) } } }
    @Published var imageHint = ""
    @Published var notice = ""
    @Published var error = ""
    @Published var busy = false
    @Published var permission = false
    @Published var remote = false
    @Published var storageFailure = false
    @Published var storage: HistoryStorage = .memory
    var encrypted: Bool { storage == .encrypted }
    var isLocal: Bool { storage == .local }
    @Published var vaultID: String?
    var hasKeychainPassword: Bool { encrypted && vaultID != nil && prefs.savedPasswordID == vaultID }
    @Published var requiresConsent = false
    private let keychain: VaultPasswordStore
    private var restoring = false
    private var combiningFilters = false
    private var needsPlainReload = false
    var settingsTab = 0
    @Published var locked = false
    @Published var hotkeyFailed = false
    @Published var temporaryShortcut: Shortcut?
    @Published var recordingShortcut = false
    @Published var shortcutVerified = false
    @Published var registrationError: String?
    var feedback: (String) -> Void = { _ in }
    @Published var service: PasteServiceRequest?
    var serviceActive: Bool { service != nil }
    var pasteAccess: (NSRunningApplication) -> PasteAccess = { EnhancedPaste.access(to:$0) }
    var pasteFocus: (NSRunningApplication) -> PasteFocus = { EnhancedPaste.focus(of:$0) }
    var pasteDelivery: (NSRunningApplication,Int) -> Bool = { EnhancedPaste.send(to:$0,stamp:$1) }
    @Published private(set) var enhancedAccess: PasteAccess = .none
    @Published private(set) var destinationChanged = false
    private var pendingDestination: NSRunningApplication?
    private var pendingPaste: Task<Void,Never>?
    @Published var panelHeight: CGFloat = 322
    @Published var searchFocus = 0

    private let capture: Capture?
    private let defaults: UserDefaults?
    private let disk: Disk?
    private var changeSession = 0
    private var screenOff = false
    private var nextTrim = Date.distantPast
    private var toastTask: Task<Void, Never>?
    private(set) var target: NSRunningApplication?
    private(set) var visible = false
    var dismiss: () -> Void = {}
    var resize: () -> Void = {}
    var updateIcon: () -> Void = {}
    var register: (Shortcut) -> Bool = { _ in false }

    init(capture: Capture?, vault: Vault?, defaults: UserDefaults?,
         keychain: VaultPasswordStore = KeychainPasswordStore()) {
        self.keychain = keychain
        self.capture = capture
        self.defaults = defaults
        self.disk = vault.map(Disk.init)
        prefs = defaults?.data(forKey: "preferences").flatMap { try? JSONDecoder().decode(Preferences.self, from: $0) } ?? Preferences()
        if let id = prefs.savedPasswordID, id.utf8.count != 32 || !id.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) {
            prefs.savedPasswordID = nil
        }
        UIStrings.use(prefs.language)
        // v1 had copy-only as its default. Migrate once, then respect the user's choice.
        if prefs.directRevision == nil {
            prefs.direct = true
            prefs.directRevision = 1
            if let data = try? JSONEncoder().encode(prefs) { defaults?.set(data, forKey:"preferences") }
        }
        panelHeight = CGFloat(min(460,max(230,prefs.panelHeight ?? 322)))
        capture?.handoff = prefs.handoff
        capture?.importFinderImages = prefs.finderImages == true
        capture?.imageStatus = { [weak self] hint in self?.imageHint = hint }
        capture?.didReadImage = { [weak self] clip in
            guard let self, self.isRecording, !Capture.excluded(clip.bundleID,extra:Set(self.prefs.excluded)) else { return }
            let followNewest = self.page == .library && self.otherSelection.isEmpty &&
                !self.searchMode && self.selected == self.results.first?.id
            self.history.add(clip,limit:self.prefs.limit,hours:self.prefs.hours,chronological:true)
            self.refresh(reset:!self.visible || followNewest)
            self.save()
        }
        page = initialPage
        if let vault {
            // Only inspect the fixed-size header at launch. Decode the archive off the UI thread.
            do {
                let format = try vault.inspect()
                if format != .missing { prepare(format) }
                else if prefs.allowPlainHistory == true { change(\.allowPlainHistory, nil) }
            } catch { blockStorage() }
        }
    }

    private var initialPage: Page {
        if storage == .unavailable { return .storageIssue }
        if isLocal && (restoring || needsPlainReload) { return .openLocal }
        if locked { return .unlock }
        return prefs.accepted ? .library : .welcome
    }

    var chosen: Clip? { results.first { $0.id == selected } }
    var ready: Bool { prefs.accepted && !locked && !busy && !screenOff && !needsPlainReload }
    var canEncrypt: Bool { disk != nil }
    var isRecording: Bool { ready && !prefs.paused && !permission && !page.passwordEntry && page != .confirmLocal }
    var exclusions: Set<String> { Set(prefs.excluded).union(Capture.defaultExclusions) }
    var targetAllowed: Bool {
        guard let app = target, let id = app.bundleIdentifier, !app.isTerminated else { return false }
        return PasteServiceRequest.acceptable(id, excluded: exclusions)
    }
    var enhancedReady: Bool {
        !serviceActive && prefs.enhancedEnabled && !destinationChanged && targetAllowed && enhancedAccess != .none
    }
    var actionLabel: String { (serviceActive && prefs.direct && targetAllowed) || enhancedReady ? L("粘贴", "Paste") : L("复制", "Copy") }
    var pasteTargetName: String { target?.localizedName ?? L("原应用", "original app") }

    func refreshAccess() {
        var value = PasteAccess.none
        if visible, ready, !serviceActive, prefs.enhancedEnabled, !destinationChanged, targetAllowed, let target {
            value = pasteAccess(target)
        }
        if enhancedAccess != value { enhancedAccess = value }
    }

    // Invalidate the old paste target immediately, even if dismissal waits for a drag.
    func frontChanged(to app: NSRunningApplication) {
        guard app != .current else { return }
        if let pendingDestination, pendingDestination.processIdentifier != app.processIdentifier {
            cancelPaste()
            if ready && !visible { feedback(L("应用已切换，已取消粘贴。", "App changed. Paste canceled.")) }
        }
        guard visible, let target, target.processIdentifier != app.processIdentifier else { return }
        if serviceActive { dismiss(); return }
        destinationChanged = true
        enhancedAccess = .none
    }

    var activeShortcut: Shortcut { temporaryShortcut ?? (hotkeyFailed ? .none : prefs.shortcut) }
    var shortcutLabel: String {
        activeShortcut == .none ? L("菜单栏图标", "Menu bar icon") : activeShortcut.title
    }

    func setLanguage(_ choice: InterfaceLanguage) {
        guard choice != prefs.language else { return }
        UIStrings.use(choice)
        recordingShortcut = false
        clearLocalizedMessages()
        change(\.languageID, choice == .system ? nil : choice.rawValue)
        if !query.isEmpty { refresh() }
    }

    func localeChanged() {
        guard UIStrings.use(prefs.language) else { return }
        clearLocalizedMessages()
        if !query.isEmpty { refresh() }
        updateIcon()
        objectWillChange.send()
    }

    private func clearLocalizedMessages() {
        toastTask?.cancel()
        notice = ""
        error = ""
        registrationError = nil
        imageHint = ""
    }

    func change<T>(_ key: WritableKeyPath<Preferences,T>, _ value: T) {
        let oldEnhanced = prefs.enhancedEnabled
        let oldIgnored = prefs.excluded
        prefs[keyPath: key] = value
        if oldEnhanced != prefs.enhancedEnabled || oldIgnored != prefs.excluded {
            cancelPaste()
            refreshAccess()
        }
        if let data = try? JSONEncoder().encode(prefs) { defaults?.set(data, forKey: "preferences") }
        capture?.handoff = prefs.handoff
        if let capture, capture.importFinderImages != (prefs.finderImages == true) {
            capture.skipCurrent()
            capture.importFinderImages = prefs.finderImages == true
        }
        if !prefs.handoff { remote = false }
        updateIcon()
    }

    func activate() {
        change(\.accepted, true)
        capture?.skipCurrent()
        go(.library)
        poll()
    }

    func setHeight(_ height: CGFloat, persist: Bool = false) {
        panelHeight = min(460,max(230,height.rounded()))
        if persist { change(\.panelHeight,Int(panelHeight)) }
        resize()
    }

    func bindAtLaunch() {
        temporaryShortcut = nil
        shortcutVerified = false
        hotkeyFailed = !register(prefs.shortcut)
        if hotkeyFailed {
            let reason = registrationError
            for fallback in [Shortcut.standard,.paste,.alt,.extra] where fallback != prefs.shortcut {
                if register(fallback) {
                    temporaryShortcut = fallback
                    break
                }
            }
            registrationError = reason
        }
        updateIcon()
    }

    func toggleRecording() {
        guard page == .settings else { return }
        error = ""
        notice = ""
        recordingShortcut.toggle()
    }

    func recordShortcut(_ event: NSEvent) {
        guard recordingShortcut, !event.isARepeat else { return }
        if event.keyCode == 53 { toggleRecording(); return }
        let shortcut = Shortcut(event:event)
        if let problem = shortcut.invalidReason { error = problem; return }
        setShortcut(shortcut)
    }

    func setShortcut(_ key: Shortcut) {
        if let problem = key.invalidReason { error = problem; return }
        if key != activeShortcut || hotkeyFailed {
            guard register(key) else {
                error = registrationError ?? L("快捷键已被占用。", "Shortcut already in use.")
                return
            }
            shortcutVerified = false
        }
        error = ""
        registrationError = nil
        recordingShortcut = false
        hotkeyFailed = false
        temporaryShortcut = nil
        change(\.shortcut, key)
        notify(key == .none ? L("已停用快捷键，可从菜单栏打开", "Shortcut off. Open from the menu bar.") : L("已保存 \(key.title)", "Shortcut saved · \(key.title)"))
    }

    func receivedShortcut(global: Bool = true) {
        if global { shortcutVerified = true }
        if recordingShortcut {
            recordingShortcut = false
            error = ""
            notify(L("已保留 \(shortcutLabel)", "Kept \(shortcutLabel)"))
            return
        }
        if visible && page == .settings && ready {
            resetSearch()
            go(.library)
            notify(L("\(shortcutLabel) 可用", "\(shortcutLabel) works"))
        } else {
            invokeShortcut()
        }
    }

    var invokeShortcut: () -> Void = {}

    func pause() {
        guard ready else { return }
        capture?.skipCurrent()
        remote = false
        change(\.paused, !prefs.paused)
        poll()
    }

    func exclude(_ id: String) {
        guard !id.isEmpty, !exclusions.contains(id) else { return }
        change(\.excluded, (prefs.excluded + [id]).sorted())
        notify(L("将忽略此应用的新内容", "New copies from this app will be ignored"))
    }

    func leavingApplication(_ id: String) {
        if Capture.excluded(id, extra: Set(prefs.excluded)) {
            capture?.skipCurrent()
            remote = false
        }
    }

    func poll() {
        guard ready, page != .erase(.chosen) else { return }
        if Date() >= nextTrim {
            trim()
            nextTrim = Date().addingTimeInterval(30)
        }
        guard let capture, !prefs.paused, !page.passwordEntry, page != .confirmLocal else { return }
        if let entry = capture.poll(excluding: Set(prefs.excluded), filterSecrets: prefs.filter) { record(entry) }
        if capture.needsPermission != permission {
            permission = capture.needsPermission
            updateIcon()
        }
        if remote != capture.hasRemoteCopy { remote = capture.hasRemoteCopy }
    }

    func receive() {
        guard isRecording, prefs.handoff, let capture else { return }
        if let entry = capture.receiveRemote(excluding: Set(prefs.excluded), filterSecrets: prefs.filter) {
            resetSearch()
            record(entry)
            selected = results.first?.id
        } else if !imageHint.isEmpty { resetSearch() }
        else { notify(L("接力内容不可用", "Handoff item unavailable")) }
        remote = capture.hasRemoteCopy
    }

    func record(_ clip: Clip) {
        history.add(clip, limit: prefs.limit, hours: prefs.hours)
        refresh(reset: !visible)
        save()
    }

    func trim() {
        if history.trim(limit: prefs.limit, hours: prefs.hours) {
            refresh()
            save()
        }
    }

    private func refresh(reset: Bool = false) {
        let oldIndex = reset ? 0 : (results.firstIndex { $0.id == selected } ?? 0)
        results = history.search(query, scope: scope)
        if let currentBoard { results.removeAll { $0.board != currentBoard } }
        if reset { otherSelection = []; selectionStart = nil }
        else if !otherSelection.isEmpty { otherSelection.formIntersection(results.map(\.id)) }
        if reset || !results.contains(where: { $0.id == selected }) {
            if !otherSelection.isEmpty, let remaining = results.first(where: { otherSelection.contains($0.id) }) {
                selected = remaining.id
                otherSelection.remove(remaining.id)
            } else {
                selected = results.isEmpty ? nil : results[reset ? 0 : min(oldIndex,results.count - 1)].id
            }
        }
        if page == .preview { otherSelection = [] }
        if results.isEmpty && page == .preview { go(.library) }
    }

    func resetSearch() { showBoard(nil) }

    func open(target: NSRunningApplication?) {
        cancelPaste()
        if !busy { changeSession &+= 1 }
        destinationChanged = false
        self.target = target
        visible = true
        guard !busy else { return }
        resetSearch()
        go(initialPage)
        trim()
        poll()
        selected = results.first?.id
    }

    func hide() {
        recordingShortcut = false
        if busy && page.passwordEntry { changeSession &+= 1 }
        if page.passwordEntry || page == .confirmLocal { capture?.skipCurrent() }
        visible = false
        updatePlainModifiers([])
        enhancedAccess = .none
        destinationChanged = false
        service = nil
        editingID = nil
        target = nil
        notice = ""
        error = ""
        resetSearch()
        if !busy { page = initialPage }
    }

    func go(_ destination: Page) {
        recordingShortcut = false
        error = ""
        notice = ""
        if destination == .settings {
            switch page {
            case .remember, .setup, .unlock, .confirmLocal, .erase: settingsTab = 1
            default: settingsTab = 0
            }
        }
        if destination.passwordEntry || page.passwordEntry || destination == .confirmLocal || page == .confirmLocal {
            capture?.skipCurrent()
            remote = false
        }
        page = destination
        if destination != .library && destination != .preview { updatePlainModifiers([]) }
        if destination == .library || destination == .settings { refreshAccess() }
        if destination == .library { searchFocus &+= 1 }
        resize()
    }

    func back() {
        if serviceActive { dismiss(); return }
        guard !busy else { return }
        switch page {
        case .welcome, .unlock, .storageIssue, .openLocal: dismiss()
        case .library:
            if !query.isEmpty { query = ""; searchMode = false } else { dismiss() }
        case .preview, .settings, .rename, .edit, .compose, .newBoard: go(.library)
        case .erase(.chosen): go(.library)
        case .setup, .remember, .confirmLocal, .erase: go(locked ? initialPage : .settings)
        }
    }

    func move(_ step: Int, extend: Bool = false) {
        guard !results.isEmpty else { return }
        let index = results.firstIndex { $0.id == selected } ?? 0
        choose(results[min(max(0,index + step),results.count - 1)], extend: extend)
    }

    func choose(_ item: Clip, extend: Bool = false, toggle: Bool = false) {
        if extend, let anchor = results.firstIndex(where: { $0.id == (selectionStart ?? selected) }),
           let idx = results.firstIndex(where: { $0.id == item.id }) {
            selectionStart = results[anchor].id
            otherSelection = Set(results[min(anchor,idx)...max(anchor,idx)].map(\.id))
            otherSelection.remove(item.id)
        } else if toggle, let selected {
            selectionStart = nil
            if self.selected == item.id {
                if let next = otherSelection.first { otherSelection.remove(next); self.selected = next }
                return
            }
            if otherSelection.remove(item.id) != nil { return }
            otherSelection.insert(selected)
        } else {
            selectionStart = nil
            otherSelection = []
        }
        selected = item.id
        searchMode = false
    }

    var selection: [Clip] { results.filter { $0.id == selected || otherSelection.contains($0.id) } }

    func selectAll() {
        otherSelection = Set(results.map(\.id))
        if let selected { otherSelection.remove(selected) }
    }

    func requestDeletion() {
        if otherSelection.isEmpty { deleteSelection() }
        else { go(.erase(.chosen)) }
    }

    func deleteSelection() {
        for clip in selection { history.remove(clip.id) }
        otherSelection = []
        refresh()
        save()
    }

    func showBoard(_ board: Pinboard?, scope filter: Scope = .all) {
        combiningFilters = true
        if searchMode { searchMode = false }
        if scope != filter { scope = filter }
        if currentBoard != board { currentBoard = board }
        if !query.isEmpty { query = "" }
        combiningFilters = false
        refresh(reset: true)
    }

    func cycleBoard(_ direction: Int) {
        let count = pinboards.count + 2
        let position = currentBoard.flatMap { pinboards.firstIndex(of:$0) }.map { $0 + 2 } ?? (scope == .pins ? 1 : 0)
        let next = (position + direction + count) % count
        showBoard(next < 2 ? nil : pinboards[next - 2], scope: next == 1 ? .pins : .all)
    }

    func assign(_ id: UUID, to board: Pinboard?) {
        guard ready, board == nil || pinboards.contains(where:{ $0 == board }) else { return }
        guard history.assign(id,to:board) else { notify(L("最多固定 20 条，共 24 MiB", "Pin limit · 20 items or 24 MiB")); return }
        refresh()
        save()
        let name = board?.name ?? Scope.pins.title
        notify(L("已添加到「\(name)」", "Added to \(name)"))
    }

    func dissolve(_ board: Pinboard) {
        for clip in history.items where clip.board == board { _ = history.assign(clip.id,to:nil) }
        pinboards.removeAll { $0 == board }
        if currentBoard == board { showBoard(nil,scope:.pins) }
        refresh()
        save()
    }

    var editing: Clip? { history.items.first { $0.id == editingID } }
    func begin(_ destination: Page, item: Clip? = nil) {
        if destination == .edit && (item == nil || item?.kind == .image) { return }
        if destination == .rename && item == nil { return }
        editingID = item?.id
        go(destination)
    }

    func commit(_ value: String, color: Int) {
        let name = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if page == .newBoard {
            guard !name.isEmpty, name.count <= 20, name.utf8.count <= 160, !pinboards.contains(where:{ $0.name == name }),
                  pinboards.count < 12 else { error = L("名称须唯一，最多 20 个字、12 个固定板。", "Use a unique name. Limit of 20 characters and 12 pinboards."); return }
            let board = Pinboard(name:name,color:color)
            if let editingID {
                guard history.assign(editingID,to:board) else { error = L("无法固定，请检查容量或记录是否过期。", "Can’t pin. Check available space or item expiry."); return }
                save()
            }
            pinboards.append(board)
            showBoard(board)
        } else if page == .rename, let editing {
            guard name.count <= 64, name.utf8.count <= 512 else { error = L("名称最多 64 个字。", "Use up to 64 characters."); return }
            history.rename(editing.id,to:name)
            refresh()
            save()
        } else {
            guard let clip = Capture.textClip(value,source:("org.example.ClipDeck","ClipDeck"),filterSecrets:prefs.filter)
            else { error = L("内容为空、超过 256 KB 或被隐私规则过滤。", "Text is empty, over 256 KB or blocked by privacy filters."); return }
            if page == .edit {
                guard let editing, history.edit(editing.id,text:value,kind:clip.kind) else { error = L("内容重复、记录过期或固定容量不足。", "Duplicate, expired item or pin limit reached."); return }
                trim()
                refresh()
                save()
            } else if page == .compose {
                if currentBoard != nil || scope == .pins {
                    var updated = history
                    updated.add(clip,limit:prefs.limit,hours:prefs.hours)
                    guard let first = updated.items.first, updated.assign(first.id,to:currentBoard) else {
                        error = L("固定容量不足，请取消部分固定。", "Pin limit reached. Unpin some items."); return
                    }
                    history = updated
                    showBoard(currentBoard,scope:currentBoard == nil ? .pins : .all)
                    save()
                } else { record(clip); resetSearch() }
            } else { error = L("记录已过期。", "Item expired."); return }
            selected = results.first?.id
        }
        editingID = nil
        go(.library)
    }

    func preview(_ item: Clip?) {
        guard let item else { return }
        choose(item)
        go(.preview)
    }

    func pin(_ item: Clip) {
        guard history.togglePin(item.id) else { notify(L("最多固定 20 条，共 24 MiB", "Pin limit · 20 items or 24 MiB")); return }
        history.trim(limit: prefs.limit, hours: prefs.hours)
        refresh()
        save()
    }

    func remove(_ item: Clip) {
        history.remove(item.id)
        refresh()
        save()
    }

    func pick(_ item: Clip?, copyOnly: Bool = false, combine: Bool = true, plainText: Bool? = nil,
              modifiers: NSEvent.ModifierFlags = []) {
        guard let item, ready, let capture, history.items.contains(where: { $0.id == item.id }) else { return }
        var payload = item
        if combine && page == .library && selected == item.id && !otherSelection.isEmpty {
            let chosen = selection
            guard chosen.allSatisfy({ $0.kind != .image }) else { notify(L("图片请逐张使用", "Select one image at a time")); return }
            let text = chosen.map(\.text).joined(separator:"\n")
            guard text.utf8.count <= 256 * 1024 else { notify(L("合并后超过 256 KB，请减少选择", "Over 256 KB. Select fewer items.")); return }
            payload = Clip(kind:.text,text:text,source:"ClipDeck",bundleID:"org.example.ClipDeck")
        }
        let requestedPlain = modifiers.contains(prefs.modifier.flag)
        let plain = plainText ?? (requestedPlain || (!copyOnly && prefs.plainByDefault))
        let optionCopy = modifiers.contains(.option) && prefs.modifier != .option
        let wantsPaste = prefs.enhancedEnabled && !serviceActive && !copyOnly && !optionCopy
        if let service, !copyOnly && !optionCopy {
            guard prefs.direct, targetAllowed else { dismiss(); feedback(L("应用不可用，已取消插入。", "App unavailable. Insertion canceled.")); return }
            service.select(payload,plain:plain)
            dismiss()
            return
        }
        let app = wantsPaste && enhancedReady ? target : nil
        let changed = destinationChanged
        let validTarget = targetAllowed
        guard capture.copy(payload,plainText:plain) else { notify(L("复制失败，请重试", "Copy failed. Try again.")); return }
        remote = false
        let stamp = capture.lastWriteCount
        let canSend = enhancedReady
        dismiss()
        guard wantsPaste else {
            if prefs.direct && !copyOnly && !optionCopy { feedback(L("已复制，按 ⌘V 粘贴", "Copied. Press ⌘V to paste.")) }
            return
        }
        guard let app, canSend, let stamp else {
            if changed { feedback(L("应用已切换，确认位置后按 ⌘V", "App changed. Check the cursor and press ⌘V.")) }
            else if !validTarget { feedback(L("已复制，请在目标位置按 ⌘V", "Copied. Press ⌘V where you want to paste.")) }
            else { feedback(L("未获粘贴权限，按 ⌘V 粘贴", "Paste access needed. Press ⌘V to paste.")) }
            return
        }
        schedulePaste(to:app, stamp:stamp)
    }

    private func cancelPaste() {
        pendingPaste?.cancel()
        pendingPaste = nil
        pendingDestination = nil
    }

    private func schedulePaste(to app: NSRunningApplication, stamp: Int) {
        cancelPaste()
        pendingDestination = app
        let session = changeSession
        let deadline = ContinuousClock.now + .milliseconds(850)
        pendingPaste = Task { @MainActor [weak self] in
            defer {
                if !Task.isCancelled {
                    self?.pendingPaste = nil
                    self?.pendingDestination = nil
                }
            }
            // Give the nonactivating panel a turn to release key focus.
            try? await Task.sleep(for:.milliseconds(65))
            while !Task.isCancelled, let self, self.ready, !self.visible,
                  self.changeSession == session, self.prefs.enhancedEnabled,
                  self.pendingDestination === app, !app.isTerminated,
                  let id = app.bundleIdentifier,
                  PasteServiceRequest.acceptable(id,excluded:self.exclusions) {
                guard self.capture?.stillOwnsWrite(stamp) == true else {
                    self.feedback(L("剪贴板已更改，已取消粘贴", "Clipboard changed. Paste canceled."))
                    return
                }
                let focus = self.pasteFocus(app)
                guard ContinuousClock.now < deadline else {
                    self.feedback(focus == .modifiers ? L("松开修饰键后按 ⌘V", "Release modifier keys, then press ⌘V.") : L("请回到原应用按 ⌘V", "Return to the original app and press ⌘V."))
                    return
                }
                switch focus {
                case .changed:
                    self.feedback(L("应用已切换，已取消粘贴。", "App changed. Paste canceled."))
                    return
                case .secure:
                    self.feedback(L("安全输入已开启，确认位置后按 ⌘V", "Secure input is on. Check the cursor and press ⌘V."))
                    return
                case .restoring, .modifiers:
                    try? await Task.sleep(for:.milliseconds(20))
                case .ready:
                    guard self.pasteAccess(app) != .none else {
                        self.feedback(L("未获粘贴权限，按 ⌘V 粘贴", "Paste access needed. Press ⌘V to paste."))
                        return
                    }
                    guard !Task.isCancelled, self.capture?.stillOwnsWrite(stamp) == true,
                          self.changeSession == session, self.ready, !self.visible else { return }
                    if !self.pasteDelivery(app,stamp) {
                        self.feedback(L("未能粘贴，确认位置后按 ⌘V", "Paste failed. Check the cursor and press ⌘V."))
                    }
                    return
                }
            }
        }
    }

    func notify(_ message: String) {
        notice = message
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_800_000_000)
            if !Task.isCancelled { self?.notice = "" }
        }
    }

    // Only explicit confirmation can create, convert to, or adopt a plaintext file.
    // An unknown file never starts a new recording session or triggers a rewrite.
    private func prepare(_ format: Vault.Format) {
        requiresConsent = false
        switch format {
        case .missing:
            blockStorage()
        case .plain:
            guard prefs.allowPlainHistory == true && prefs.accepted else {
                blockStorage(consent: true)
                return
            }
            storage = .local
            loadLocal()
        case .encrypted(let id):
            vaultID = id
            storage = .encrypted
            locked = true
            if prefs.allowPlainHistory == true { change(\.allowPlainHistory, nil) }
            go(.unlock)
        }
        updateIcon()
    }

    private func blockStorage(consent: Bool = false) {
        storage = .unavailable
        requiresConsent = consent
        restoring = false
        needsPlainReload = false
        locked = true
        capture?.skipCurrent()
        go(.storageIssue)
        updateIcon()
    }

    func retryStorage() {
        guard let disk, !busy, storage == .unavailable, !screenOff else { return }
        busy = true
        disk.perform({ try $0.inspect() }) { [weak self] result in
            guard let self else { return }
            self.busy = false
            switch result {
            case .success(let format): self.prepare(format)
            case .failure: self.blockStorage()
            }
        }
    }

    private func loadLocal() {
        guard let disk, !busy, isLocal else { return }
        if screenOff { needsPlainReload = true; return }
        needsPlainReload = false
        restoring = true
        busy = true
        let session = changeSession
        go(.openLocal)
        disk.perform({ try $0.openPlain() }) { [weak self] result in
            guard let self else { return }
            self.busy = false
            self.restoring = false
            if self.screenOff || session != self.changeSession {
                self.reloadAfterSleep()
                return
            }
            switch result {
            case .failure: self.blockStorage()
            case .success(let clips):
                self.requiresConsent = false
                self.locked = false
                self.storageFailure = false
                if self.prefs.allowPlainHistory != true { self.change(\.allowPlainHistory, true) }
                if !self.prefs.accepted { self.change(\.accepted, true) }
                self.restore(clips)
            }
        }
    }

    private func reloadAfterSleep() {
        needsPlainReload = true
        if !screenOff && !busy { loadLocal() }
    }

    private func restore(_ clips: [Clip]) {
        history.restore(clips, limit: prefs.limit, hours: prefs.hours)
        pinboards = Array(Set(history.items.compactMap(\.board))).sorted { $0.name < $1.name }
        if history.items.count < clips.count { save() }
        resetSearch()
        capture?.skipCurrent()
        go(.library)
        updateIcon()
    }

    func save() {
        guard (encrypted || isLocal), !locked, !busy, !screenOff, !needsPlainReload else { return }
        disk?.write(history.items) { [weak self] success in
            if self?.storageFailure != !success { self?.storageFailure = !success }
        }
    }

    private var removalError: String {
        L("钥匙串密码未移除，请在隐私与存储中重试。", "Password still in Keychain. Retry in Privacy & Storage.")
    }

    func confirmLocal() {
        guard page == .confirmLocal, !busy, !screenOff, let disk else { return }
        if storage == .unavailable && requiresConsent {
            storage = .local
            loadLocal()
            return
        }
        guard ready, !isLocal else { return }
        let convert = encrypted
        let clips = history.items
        let oldID = hasKeychainPassword ? vaultID : nil
        let session = changeSession
        busy = true
        error = ""
        disk.perform({ [keychain] vault -> Bool in
            if convert { try vault.convertToPlain(clips: clips) }
            else { try vault.createPlain(clips: clips) }
            if let oldID { return (try? keychain.remove(for: oldID)) != nil }
            return true
        }) { [weak self] result in
            guard let self else { return }
            self.busy = false
            self.capture?.skipCurrent()
            switch result {
            case .success(let removed):
                self.storage = .local
                self.vaultID = nil
                self.locked = false
                self.storageFailure = false
                self.change(\.allowPlainHistory, true)
                if oldID != nil && removed { self.change(\.savedPasswordID, nil) }
                if session != self.changeSession || self.screenOff { self.reloadAfterSleep() }
                else {
                    self.go(.settings)
                    if !removed { self.error = self.removalError }
                }
            case .failure(let failure):
                self.error = failure.localizedDescription
            }
            self.updateIcon()
        }
    }

    private struct OpenedVault {
        let clips: [Clip]
        let id: String
        let remembered: Bool
    }

    // Never return the Keychain password to the main queue, or put it in preferences.
    func authenticate(password: String, confirmation: String, remember: Bool = false, useKeychain: Bool = false) {
        guard !busy, !screenOff, let disk, storage != .unavailable, !needsPlainReload, locked || !encrypted else { return }
        let creating = !encrypted
        if useKeychain {
            guard locked, hasKeychainPassword else { return }
        } else {
            guard password.count >= 8, password.utf8.count <= 1024 else {
                error = L("密码至少 8 个字符，最多 1024 字节。", "Use at least 8 characters and at most 1024 bytes.")
                return
            }
            guard !creating || password.utf8.elementsEqual(confirmation.utf8) else {
                error = L("两次密码不一致。", "Passwords don’t match.")
                return
            }
        }
        error = ""
        busy = true
        let original = creating ? history.items.filter { $0.kind == .image || $0.text != password } : []
        let converting = isLocal
        let session = changeSession
        let expected = vaultID
        let shouldSave = remember && !useKeychain && prefs.savedPasswordID == nil
        disk.perform({ [keychain] vault -> OpenedVault in
            let secret: String
            if useKeychain {
                guard let expected, let saved = try keychain.load(for: expected) else { throw CocoaError(.fileReadUnknown) }
                secret = saved
            } else { secret = password }
            let clips: [Clip]
            if creating {
                if converting { try vault.convertToEncrypted(password: secret, clips: original) }
                else { try vault.create(password: secret, clips: original) }
                clips = original
            } else {
                clips = try vault.unlock(password: secret, expectedID: expected)
            }
            guard let id = vault.keychainID else { throw CocoaError(.fileReadCorruptFile) }
            let saved = shouldSave && (try? keychain.save(secret, for: id)) != nil
            return OpenedVault(clips: clips, id: id, remembered: saved)
        }) { [weak self] result in
            guard let self else { return }
            self.busy = false
            self.capture?.skipCurrent()
            switch result {
            case .success(let opened):
                self.storage = .encrypted
                self.vaultID = opened.id
                self.needsPlainReload = false
                if converting { self.change(\.allowPlainHistory, nil) }
                if opened.remembered { self.change(\.savedPasswordID, opened.id) }
                self.storageFailure = false
                if session != self.changeSession || self.screenOff {
                    self.lock()
                    return
                }
                self.locked = false
                if !self.prefs.accepted { self.change(\.accepted, true) }
                self.restore(opened.clips)
                if shouldSave && !opened.remembered {
                    self.go(.settings)
                    self.settingsTab = 1
                    self.error = L("历史已加密，密码未存入钥匙串。请保管好密码。", "History encrypted. Keychain save failed. Keep your password.")
                }
            case .failure(let failure):
                if session != self.changeSession || self.screenOff {
                    if converting && self.needsPlainReload { self.reloadAfterSleep() }
                    else { self.go(self.initialPage) }
                } else {
                    self.error = useKeychain
                        ? L("钥匙串解锁失败，请输入密码。", "Keychain unlock failed. Enter your password.")
                        : failure.localizedDescription
                }
            }
            self.updateIcon()
        }
    }

    func unlockWithKeychain() { authenticate(password: "", confirmation: "", useKeychain: true) }

    func rememberPassword(_ password: String) {
        guard ready, page == .remember, encrypted, let id = vaultID, let disk, prefs.savedPasswordID == nil else { return }
        busy = true
        error = ""
        let session = changeSession
        disk.perform({ [keychain] vault -> Bool in
            try vault.verifyPassword(password)
            return (try? keychain.save(password, for: id)) != nil
        }) { [weak self] result in
            guard let self else { return }
            self.busy = false
            self.capture?.skipCurrent()
            if case .success(true) = result { self.change(\.savedPasswordID, id) }
            guard session == self.changeSession && !self.screenOff else { self.go(self.initialPage); return }
            switch result {
            case .failure(let failure): self.error = failure.localizedDescription
            case .success(false): self.error = L("无法存入钥匙串。仍可用密码解锁。", "Couldn’t save to Keychain. You can still unlock with your password.")
            case .success(true): self.go(.settings)
            }
        }
    }

    func forgetPassword() {
        guard ready, let disk, let id = prefs.savedPasswordID else { return }
        busy = true
        error = ""
        disk.perform({ [keychain] _ in try keychain.remove(for: id) }) { [weak self] result in
            guard let self else { return }
            self.busy = false
            self.capture?.skipCurrent()
            switch result {
            case .success:
                self.change(\.savedPasswordID, nil)
                if self.page == .erase(.keychain) { self.go(.settings) }
            case .failure: self.error = self.removalError
            }
            if self.isLocal && self.needsPlainReload { self.reloadAfterSleep() }
        }
    }

    func lock() {
        cancelPaste()
        changeSession &+= 1
        disk?.lock()
        locked = encrypted || storage == .unavailable
        needsPlainReload = isLocal
        pinboards = []
        history.clear(includingPinned: true)
        resetSearch()
        remote = false
        capture?.skipCurrent()
        go(initialPage)
        updateIcon()
    }

    func protect() {
        screenOff = true
        dismiss()
        lock()
    }

    func resume() {
        screenOff = false
        capture?.skipCurrent()
        if isLocal && needsPlainReload && !busy { loadLocal() }
        updateIcon()
    }

    private func removeFile(keepingSession: Bool) {
        guard let disk, keepingSession ? (isLocal && ready) : encrypted else { return }
        let oldID = hasKeychainPassword ? vaultID : nil
        busy = true
        disk.perform({ [keychain] vault -> Bool in
            try vault.destroy()
            if let oldID { return (try? keychain.remove(for: oldID)) != nil }
            return true
        }) { [weak self] result in
            guard let self else { return }
            self.busy = false
            switch result {
            case .failure(let failure):
                self.error = failure.localizedDescription
                if self.isLocal && self.needsPlainReload { self.reloadAfterSleep() }
            case .success(let removed):
                self.storage = .memory
                self.needsPlainReload = false
                self.vaultID = nil
                if oldID != nil && removed { self.change(\.savedPasswordID, nil) }
                self.change(\.allowPlainHistory, nil)
                self.locked = false
                self.storageFailure = false
                if !keepingSession {
                    self.pinboards = []
                    self.history.clear(includingPinned: true)
                    self.resetSearch()
                }
                self.capture?.skipCurrent()
                self.go(self.prefs.accepted ? .library : .welcome)
                if !removed { self.go(.settings); self.settingsTab = 1; self.error = self.removalError }
                self.updateIcon()
            }
        }
    }

    func clear(_ choice: ClearChoice) {
        guard !busy else { return }
        if choice == .keychain { forgetPassword(); return }
        if choice != .chosen { capture?.cancelPictures() }
        if choice == .chosen {
            deleteSelection()
            go(.library)
        } else if choice == .vault || choice == .local {
            removeFile(keepingSession: choice == .local)
        } else {
            if choice == .all { pinboards = [] }
            history.clear(includingPinned: choice == .all)
            resetSearch()
            save()
            go(.library)
        }
    }

    func finish() { cancelPaste(); capture?.cancelPictures(); disk?.finish() }
}
