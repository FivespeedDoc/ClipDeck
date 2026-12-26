import AppKit
import Carbon.HIToolbox

private func deckSample(_ text: String, _ kind: ClipKind = .text) -> Clip {
    Clip(kind: kind, text: text, source: "Sample Editor", bundleID: "org.example.editor")
}

private func testHistory() {
    var history = History()
    var first = deckSample("Alpha 中文")
    first.createdAt = Date().addingTimeInterval(-300)
    let web = deckSample("https://example.org/alpha", .link)
    let color = deckSample("#fad", .color)
    for entry in [first, web, color] { history.add(entry, limit: 3, hours: 1) }
    precondition(history.items == [color, web, first])
    precondition(history.togglePin(first.id))
    var repeatCopy = deckSample(first.text)
    repeatCopy.source = "Another App"
    repeatCopy.bundleID = "org.example.another"
    history.add(repeatCopy, limit: 3, hours: 1)
    repeatCopy.id = first.id
    repeatCopy.pinned = true
    precondition(history.items == [repeatCopy, color, web])
    precondition(history.search("  aLpHa\tAPP 中文 文本 ", scope: .all) == [repeatCopy])
    precondition(history.search("alpha", scope: .link) == [web])
    precondition(history.search("editor", scope: .text).isEmpty)
    precondition(history.search("", scope: .pins) == [repeatCopy])
    precondition(history.search("", scope: .color) == [color])
    let extra = deckSample("extra")
    history.add(extra, limit: 2, hours: 1)
    precondition(history.items == [extra, repeatCopy])
    history.clear(includingPinned: false)
    precondition(history.items == [repeatCopy])
    history.clear(includingPinned: true)
    precondition(history.items.isEmpty && !history.togglePin(first.id))

    // Canonically equivalent strings need not have the same clipboard bytes.
    let composed = deckSample("é")
    let decomposed = deckSample("e\u{301}")
    precondition(!composed.sameValue(as: decomposed))
    precondition(!composed.sameValue(as: deckSample("é", .link)))
    var photo = deckSample("1 × 1", .image)
    photo.image = Data([1])
    var other = photo
    other.id = UUID()
    other.image = Data([2])
    for entry in [photo, other, photo] { history.add(entry, limit: 3, hours: 1) }
    precondition(history.search("", scope: .image) == [photo, other])

    let now = Date(timeIntervalSinceReferenceDate: 700_000_000)
    var edge = deckSample("at cutoff")
    edge.createdAt = now.addingTimeInterval(-3600)
    var recent = deckSample("just inside")
    recent.createdAt = edge.createdAt.addingTimeInterval(1)
    repeatCopy.createdAt = now.addingTimeInterval(-86400)
    history.restore([recent, edge, repeatCopy], limit: 3, hours: 1, now: now)
    precondition(history.items == [recent, repeatCopy])
    precondition(!history.trim(limit: 3, hours: 1, now: now))
    precondition(history.trim(limit: 3, hours: 1, now: now.addingTimeInterval(1)))
    precondition(history.items == [repeatCopy] && history.togglePin(first.id))
    precondition(history.trim(limit: 3, hours: 1, now: now) && history.items.isEmpty)

    let pins = (0...History.pinLimit).map { deckSample("item \($0)") }
    history.restore(pins, limit: pins.count, hours: 1)
    for item in pins.dropLast() { precondition(history.togglePin(item.id)) }
    precondition(!history.togglePin(pins.last!.id))
    precondition(history.togglePin(pins[0].id) && history.togglePin(pins.last!.id))
    // Account for UTF-8 label bytes, and reserve capacity for pins even at the end.
    photo.image = Data(count: History.budget / 2 - photo.text.utf8.count)
    other.image = photo.image
    history.restore([photo, other, extra], limit: 3, hours: 1)
    precondition(history.items == [photo, other])
    precondition(history.togglePin(other.id) && !history.togglePin(photo.id))
    history.add(extra, limit: 3, hours: 1)
    precondition(history.items.map(\.id) == [extra.id, other.id])
    precondition(!history.togglePin(extra.id))
}

// Only detached in-memory items are exposed. Writing to any board is a test failure.
@MainActor private final class DeckTestBoard: CaptureBoard {
    var changeCount = 0
    var readingBlocked = false
    var source = "org.example.editor"
    private var item = NSPasteboardItem()
    private(set) var reads = 0
    var types: [NSPasteboard.PasteboardType]? { item.types }
    var pasteboardItems: [NSPasteboardItem]? { reads += 1; return [item] }
    func publish(_ text: String) {
        item = NSPasteboardItem()
        precondition(item.setString(text, forType: .string))
        changeCount += 1
    }
    func prepareForNewContents(with options: NSPasteboard.ContentsOptions) -> Int { preconditionFailure() }
    func writeObjects(_ objects: [NSPasteboardWriting]) -> Bool { preconditionFailure() }
}

@MainActor private func testDeckCapture() {
    let board = DeckTestBoard()
    let capture = Capture(port: board) { (board.source, "Mock source") }
    let deck = Deck(capture: capture, vault: nil, defaults: nil)
    func copy(_ value: String) {
        board.publish(value)
        deck.poll()
    }
    precondition(!deck.isRecording && deck.prefs.direct && deck.page == .welcome)
    copy("before consent")
    deck.activate()
    precondition(deck.isRecording && deck.page == .library && board.reads == 0)
    deck.pause()
    copy("during pause")
    precondition(!deck.isRecording && deck.prefs.paused)
    deck.pause()
    deck.poll()
    precondition(deck.isRecording && board.reads == 0)
    deck.exclude("")
    deck.exclude("com.apple.Passwords")
    deck.exclude("org.example.private")
    deck.exclude("org.example.private")
    precondition(deck.prefs.excluded == ["org.example.private"])
    for id in ["com.apple.Passwords", "org.example.private", "org.example.private.helper"] {
        board.source = id
        copy("excluded")
    }
    board.source = "org.example.editor"
    board.readingBlocked = true
    copy("access denied")
    precondition(deck.permission && !deck.isRecording)
    board.readingBlocked = false
    deck.poll()
    precondition(board.reads == 0 && deck.results.isEmpty && deck.isRecording)
    deck.go(.setup)
    copy("not to be recorded")
    deck.go(.library)
    deck.poll()
    precondition(deck.history.items.isEmpty)
    board.publish("private and immediately switched")
    deck.leavingApplication("com.apple.Passwords.helper")
    deck.poll()
    precondition(deck.history.items.isEmpty)
    precondition(!PasteServiceRequest.acceptable("com.apple.Passwords.helper", excluded: deck.exclusions))
    copy("Alpha")
    let first = deck.chosen!
    deck.pin(first)
    // Open immediately after copying, before the next polling timer fires.
    board.publish("Beta")
    deck.open(target: nil)
    let second = deck.chosen!
    precondition(second.text == "Beta")
    copy("Gamma")
    precondition(deck.chosen == second)
    deck.move(100)
    precondition(deck.selected == first.id)
    deck.move(-100)
    precondition(deck.chosen?.text == "Gamma")
    deck.move(2, extend: true)
    precondition(deck.selection.map(\.text) == ["Gamma", "Beta", "Alpha"])
    deck.move(-1, extend: true)
    precondition(deck.selection.map(\.text) == ["Gamma", "Beta"])
    deck.choose(first, toggle: true)
    precondition(deck.selection.count == 3)
    deck.preview(second)
    precondition(deck.selection == [second])
    deck.go(.library)
    deck.selectAll()
    deck.requestDeletion()
    precondition(deck.page == .erase(.chosen))
    deck.back()
    precondition(deck.history.items.count == 3)
    deck.scope = .pins
    precondition(deck.chosen?.pinned == true && deck.results.count == 1 && deck.otherSelection.isEmpty)
    deck.preview(deck.chosen)
    precondition(deck.page == .preview)
    deck.query = "missing"
    precondition(deck.chosen == nil && deck.page == .library)
    deck.resetSearch()
    deck.remove(second)
    precondition(deck.results.map(\.text) == ["Gamma", "Alpha"])
    deck.clear(.unpinned)
    precondition(deck.results.map(\.id) == [first.id])
    deck.begin(.newBoard, item: deck.chosen)
    deck.commit("  Reading  ", color: 1)
    let reading = deck.currentBoard!
    precondition(reading.name == "Reading" && deck.chosen?.board == reading)
    deck.begin(.compose)
    deck.commit("Draft article", color: 0)
    precondition(deck.results.count == 2 && deck.chosen?.board == reading)
    deck.begin(.edit, item: deck.chosen)
    deck.commit("Alpha", color: 0)
    precondition(deck.page == .edit && !deck.error.isEmpty && deck.chosen?.text == "Draft article")
    deck.commit("https://example.org/article", color: 0)
    precondition(deck.chosen?.kind == .link && deck.chosen?.pinned == true)
    deck.dissolve(reading)
    precondition(deck.pinboards.isEmpty && deck.results.allSatisfy { $0.pinned && $0.board == nil })
    deck.selectAll()
    deck.deleteSelection()
    precondition(deck.history.items.isEmpty && deck.selection.isEmpty)
    deck.resetSearch()
    copy("to clear")
    deck.pin(deck.chosen!)
    deck.clear(.all)
    precondition(deck.selected == nil && deck.history.items.isEmpty)
    copy("in memory")
    deck.pin(deck.chosen!)
    deck.hide()
    deck.open(target: nil)
    precondition(deck.history.items.count == 1 && deck.chosen?.pinned == true && deck.chosen?.text == "in memory")
    deck.query = "memory"
    deck.protect()
    copy("screen locked")
    deck.resume()
    deck.poll()
    precondition(deck.isRecording && deck.query.isEmpty && deck.results.isEmpty && deck.history.items.isEmpty)
}

@MainActor private func testShortcutPreferences() throws {
    let suite = "org.example.clipdeck.tests." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    func launch() -> Deck { Deck(capture: nil, vault: nil, defaults: defaults) }

    let fresh = launch()
    var attempts: [Shortcut] = []
    fresh.register = { key in
        attempts.append(key)
        return key == .standard
    }
    fresh.bindAtLaunch()
    precondition(fresh.prefs.direct && fresh.prefs.shortcut == .paste && attempts == [.paste, .standard])
    precondition(fresh.hotkeyFailed && fresh.activeShortcut == .standard && fresh.shortcutLabel == "⌃⇧V")
    fresh.register = { _ in false }
    fresh.bindAtLaunch()
    precondition(fresh.hotkeyFailed && fresh.activeShortcut == .none && fresh.temporaryShortcut == nil)
    fresh.register = { $0 == .paste }
    fresh.bindAtLaunch()
    precondition(!fresh.hotkeyFailed && fresh.activeShortcut == .paste)

    // This v1 payload predates directRevision and stores shortcuts as display strings.
    let legacy = """
    {"accepted":true,"paused":true,"handoff":false,"filter":true,"direct":false,
     "limit":200,"hours":48,"shortcut":"⌃⌥V","excluded":["org.example.private"]}
    """
    defaults.set(Data(legacy.utf8), forKey: "preferences")
    let migrated = launch()
    precondition(migrated.prefs.direct && migrated.prefs.shortcut == .alt && migrated.prefs.paused)
    let saved = try JSONDecoder().decode(Preferences.self, from: defaults.data(forKey: "preferences")!)
    precondition(saved.direct && saved.directRevision == 1 && saved.excluded == ["org.example.private"])
    migrated.change(\.direct, false)
    let custom = Shortcut(code: UInt32(kVK_ANSI_K), flags: UInt32(controlKey | optionKey))
    migrated.register = { $0 == custom }
    migrated.setShortcut(custom)
    let reopened = launch()
    precondition(!reopened.prefs.direct && reopened.prefs.shortcut == custom && reopened.shortcutLabel == "⌃⌥K")
    reopened.register = { $0 == .alt }
    reopened.bindAtLaunch()
    precondition(reopened.hotkeyFailed && reopened.activeShortcut == .alt && reopened.prefs.shortcut == custom)
    reopened.setShortcut(.ctrl)
    precondition(!reopened.error.isEmpty && reopened.activeShortcut == .alt)
    let retry = launch()
    precondition(retry.prefs.shortcut == custom && !retry.prefs.direct)
    retry.register = { $0 == custom || $0 == .none }
    retry.bindAtLaunch()
    precondition(!retry.hotkeyFailed && retry.activeShortcut == custom)
    retry.setShortcut(.none)
    precondition(launch().prefs.shortcut == .none)
}

@MainActor private func waitForStorage(_ deck: Deck, line: UInt = #line) {
    let deadline = Date().addingTimeInterval(10)
    while deck.busy && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    precondition(!deck.busy, "Timed out waiting for storage", line: line)
}

@MainActor private func testDeckVault() throws {
    let suite = "org.example.clipdeck.tests." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let manager = FileManager.default
    let dir = manager.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
    defer { try? manager.removeItem(at: dir) }
    let vault = try Vault(directory: dir)
    let password = "mock-pass-" + UUID().uuidString
    let marker = "mock-clipboard-" + UUID().uuidString
    let deck = Deck(capture: nil, vault: vault, defaults: defaults)
    precondition(deck.prefs.direct && deck.canEncrypt && !vault.exists)
    deck.activate()
    deck.record(deckSample(marker))
    deck.begin(.newBoard, item: deck.chosen)
    deck.commit("ConfidentialBoard", color: 2)
    let board = deck.currentBoard!
    deck.begin(.rename, item: deck.chosen)
    deck.commit("ConfidentialTitle", color: 0)
    deck.resetSearch()
    deck.record(deckSample(marker))
    deck.query = "confidentialboard confidentialtitle"
    precondition(deck.results.count == 1 && deck.chosen?.pinned == true && deck.chosen?.board == board)
    deck.authenticate(password: "short", confirmation: "short")
    precondition(!deck.busy && !deck.error.isEmpty && !vault.exists)
    deck.authenticate(password: password, confirmation: "mismatch")
    precondition(!deck.busy && !deck.error.isEmpty && !vault.exists)
    deck.authenticate(password: password, confirmation: password)
    precondition(deck.busy && !deck.ready)
    waitForStorage(deck)
    precondition(deck.encrypted && deck.ready && vault.exists && deck.error.isEmpty)
    for n in 1...12 { deck.record(deckSample("burst \(n)")) }
    let expected = deck.history.items
    deck.query = marker
    deck.lock()
    precondition(deck.locked && !deck.ready && deck.page == .unlock && deck.query.isEmpty)
    precondition(deck.pinboards.isEmpty && deck.currentBoard == nil)
    precondition(deck.history.items.isEmpty && deck.results.isEmpty && deck.selected == nil)
    deck.finish()

    let reopened = Deck(capture: nil, vault: try Vault(directory: dir), defaults: defaults)
    defer { reopened.finish() }
    precondition(reopened.prefs.accepted && reopened.prefs.direct && reopened.locked && reopened.page == .unlock)
    reopened.authenticate(password: password + "-wrong", confirmation: "")
    waitForStorage(reopened)
    precondition(reopened.locked && !reopened.error.isEmpty && reopened.history.items.isEmpty)
    // A lock while the disk worker is authenticating must invalidate the pending result.
    reopened.authenticate(password: password, confirmation: "")
    reopened.protect()
    reopened.resume()
    waitForStorage(reopened)
    precondition(reopened.locked && reopened.results.isEmpty && !reopened.isRecording)
    reopened.authenticate(password: password, confirmation: "")
    waitForStorage(reopened)
    precondition(reopened.ready && reopened.page == .library && reopened.results == expected)
    precondition(reopened.pinboards == [board] && reopened.results.last?.title == "ConfidentialTitle")
    precondition(reopened.results.last?.pinned == true && reopened.results.last?.text == marker)
    reopened.pause()
    let domain = defaults.persistentDomain(forName: suite)!
    let encoded = domain["preferences"] as! Data
    let saved = try JSONDecoder().decode(Preferences.self, from: encoded)
    precondition(saved.paused && saved.accepted && saved.direct && domain.count == 1)
    for value in [marker, password, "Sample Editor", "org.example.editor", "burst 12", board.name, "ConfidentialTitle"] {
        precondition(encoded.range(of: Data(value.utf8)) == nil)
    }
    reopened.clear(.vault)
    waitForStorage(reopened)
    precondition(!vault.exists && !reopened.encrypted && !reopened.locked && reopened.error.isEmpty)
    precondition(reopened.pinboards.isEmpty && reopened.currentBoard == nil)
    precondition(reopened.history.items.isEmpty && reopened.results.isEmpty && reopened.selected == nil)
}

@MainActor func runDeckTests() throws {
    testHistory()
    testDeckCapture()
    try testShortcutPreferences()
    try testDeckVault()
    try testStorageModes()
}

// Never invoke the login keychain from unit tests.
private final class FakeKeychain: VaultPasswordStore {
    var entries: [String: String] = [:]
    var reads = 0
    var deny = false
    func save(_ password: String, for id: String) throws {
        if deny { throw CocoaError(.fileWriteNoPermission) }
        entries[id] = password
    }
    func load(for id: String) throws -> String? {
        reads += 1
        if deny { throw CocoaError(.fileReadNoPermission) }
        return entries[id]
    }
    func remove(for id: String) throws {
        if deny { throw CocoaError(.fileWriteNoPermission) }
        entries[id] = nil
    }
}

@MainActor private func testStorageModes() throws {
    let suite = "org.example.clipdeck.storage." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    let files = FileManager.default
    let directory = files.temporaryDirectory.appendingPathComponent(suite)
    let keychain = FakeKeychain()
    let url = directory.appendingPathComponent("History.vault")
    defer { defaults.removePersistentDomain(forName: suite); try? files.removeItem(at: directory) }
    func launch() throws -> Deck {
        Deck(capture: nil, vault: try Vault(directory: directory), defaults: defaults, keychain: keychain)
    }
    let deck = try launch()
    deck.activate()
    deck.open(target: nil)
    let marker = "history-" + UUID().uuidString
    let secret = "test-" + UUID().uuidString
    deck.record(deckSample(marker))
    deck.pin(deck.chosen!)
    deck.go(.settings)
    deck.confirmLocal() // no warning shown
    precondition(!deck.busy && !files.fileExists(atPath: url.path))
    deck.go(.confirmLocal)
    precondition(!deck.isRecording)
    deck.back()
    precondition(deck.page == .settings && deck.settingsTab == 1 && deck.storage == .memory)
    precondition(!files.fileExists(atPath: url.path))
    deck.go(.confirmLocal)
    deck.confirmLocal()
    waitForStorage(deck)
    precondition(deck.isLocal && deck.ready && deck.prefs.allowPlainHistory == true && deck.error.isEmpty)
    for i in 1...35 { deck.record(deckSample("sync-\(i)")) }
    let expected = deck.history.items
    deck.protect()
    precondition(!deck.ready && deck.history.items.isEmpty)
    deck.resume()
    waitForStorage(deck)
    precondition(deck.isLocal && deck.ready && deck.results == expected)
    deck.finish()
    let file = try Data(contentsOf: url)
    precondition(file.range(of: Data(marker.utf8)) != nil)
    let reopened = try launch()
    waitForStorage(reopened)
    precondition(reopened.ready && reopened.results == expected && keychain.reads == 0)
    reopened.go(.setup)
    reopened.authenticate(password: secret, confirmation: secret, remember: true)
    waitForStorage(reopened)
    precondition(reopened.encrypted && reopened.hasKeychainPassword && reopened.prefs.allowPlainHistory != true)
    precondition(keychain.entries[reopened.vaultID!] == secret && reopened.results == expected)
    let encrypted = try Data(contentsOf: url)
    let preferences = defaults.data(forKey: "preferences")!
    for token in [secret, marker] {
        precondition(encrypted.range(of: Data(token.utf8)) == nil && preferences.range(of: Data(token.utf8)) == nil)
    }
    reopened.finish()
    let protected = try launch()
    precondition(protected.locked && protected.hasKeychainPassword && keychain.reads == 0)
    keychain.deny = true
    protected.unlockWithKeychain()
    waitForStorage(protected)
    precondition(protected.locked && protected.results.isEmpty && !protected.error.isEmpty)
    keychain.deny = false
    protected.unlockWithKeychain()
    protected.protect()
    protected.resume()
    waitForStorage(protected)
    precondition(protected.locked && !protected.ready && protected.history.items.isEmpty)
    protected.unlockWithKeychain()
    waitForStorage(protected)
    precondition(protected.ready && protected.results == expected && keychain.reads == 3)
    protected.go(.erase(.keychain))
    protected.clear(.keychain)
    waitForStorage(protected)
    precondition(!protected.hasKeychainPassword && keychain.entries.isEmpty && protected.encrypted)
    protected.go(.remember)
    protected.rememberPassword(secret + "x")
    waitForStorage(protected)
    precondition(!protected.error.isEmpty && protected.ready && keychain.entries.isEmpty)
    protected.rememberPassword(secret)
    waitForStorage(protected)
    precondition(protected.hasKeychainPassword && protected.page == .settings)
    protected.go(.confirmLocal)
    protected.back()
    precondition(protected.encrypted && protected.hasKeychainPassword)
    protected.go(.confirmLocal)
    protected.confirmLocal()
    waitForStorage(protected)
    precondition(protected.isLocal && keychain.entries.isEmpty && protected.prefs.savedPasswordID == nil)
    protected.finish()
    // Without explicit consent a file alone cannot trigger plaintext recording.
    var pref = protected.prefs
    pref.allowPlainHistory = nil
    defaults.set(try JSONEncoder().encode(pref), forKey: "preferences")
    let unconfirmed = try launch()
    precondition(unconfirmed.page == .storageIssue && !unconfirmed.ready && unconfirmed.requiresConsent)
    unconfirmed.go(.confirmLocal)
    unconfirmed.back()
    precondition(unconfirmed.page == .storageIssue && unconfirmed.history.items.isEmpty)
    unconfirmed.go(.confirmLocal)
    unconfirmed.confirmLocal()
    waitForStorage(unconfirmed)
    precondition(unconfirmed.isLocal && unconfirmed.ready && unconfirmed.history.items == expected)
    unconfirmed.clear(.local)
    waitForStorage(unconfirmed)
    precondition(!files.fileExists(atPath: url.path) && unconfirmed.storage == .memory && unconfirmed.history.items == expected)
    keychain.deny = true
    unconfirmed.go(.setup)
    unconfirmed.authenticate(password: secret, confirmation: secret, remember: true)
    waitForStorage(unconfirmed)
    precondition(unconfirmed.encrypted && !unconfirmed.hasKeychainPassword && !unconfirmed.error.isEmpty)
    unconfirmed.lock()
    unconfirmed.authenticate(password: secret, confirmation: "")
    waitForStorage(unconfirmed)
    precondition(unconfirmed.ready && unconfirmed.results == expected && keychain.entries.isEmpty)
    unconfirmed.finish()
    let damaged = Data("corrupt".utf8)
    try damaged.write(to: url)
    let failed = try launch()
    failed.retryStorage()
    waitForStorage(failed)
    let remaining = try Data(contentsOf: url)
    precondition(!failed.ready && failed.page == .storageIssue && !failed.requiresConsent && remaining == damaged)
    failed.finish()
    print("PASS memory/local/encrypted transitions, consent, sleep, Keychain, failure recovery")
}
