import CryptoKit
import Darwin
import Foundation

func runVaultTests() throws {
    let manager = FileManager.default
    let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try manager.createDirectory(at: root, withIntermediateDirectories: false,
                                attributes: [.posixPermissions: 0o700])
    defer { try? manager.removeItem(at: root) }
    let directory = root.appendingPathComponent("ClipDeck", isDirectory: true)
    let path = directory.appendingPathComponent("History.vault")
    let pending = directory.appendingPathComponent(".History.vault.pending")
    let vault = try Vault(directory: directory)

    func mustFail(_ operation: () throws -> Void, line: UInt = #line) {
        do {
            try operation()
            preconditionFailure("Expected vault operation to fail", line: line)
        } catch {
            precondition(!error.localizedDescription.isEmpty, line: line)
        }
    }

    func checkFile(_ expected: Data, line: UInt = #line) throws {
        let actual = try Data(contentsOf: path)
        let entries = try manager.contentsOfDirectory(atPath: directory.path)
        precondition(expected == actual && entries == [path.lastPathComponent], line: line)
    }

    func checkFormat(_ reader: Vault, _ expected: Vault.Format, line: UInt = #line) throws {
        let actual = try reader.inspect()
        precondition(actual == expected, line: line)
    }

    func checkPermissions() throws {
        for (url, mode) in [(directory, 0o700), (path, 0o600)] {
            let attributes = try manager.attributesOfItem(atPath: url.path)
            precondition(attributes[.posixPermissions] as? Int == mode)
            // Some temporary directories return false for the URL property
            // even when the backup exclusion has been written to the file.
            let resources = try url.resourceValues(forKeys: [.isExcludedFromBackupKey])
            precondition(resources.isExcludedFromBackup == true ||
                         getxattr(url.path, "com.apple.metadata:com_apple_backup_excludeItem", nil, 0, 0, 0) > 0)
        }
    }

    let password = "临时口令🔐test\u{0}tail"
    var note = Clip(kind: .text, text: "Private words for vault testing",
                    source: "TestSource", bundleID: "local.tests.SecretSource")
    note.pinned = true
    let image = Data((0...255).map(UInt8.init))
    let picture = Clip(kind: .image, text: "图片", image: image, source: "测试", bundleID: "local.tests")
    let values = [note, picture]

    precondition(!vault.exists)
    try checkFormat(vault, .missing)
    mustFail { _ = try vault.openPlain() }
    mustFail { try vault.verifyPassword(password) }
    mustFail { try vault.convertToPlain(clips: values) }
    mustFail { try vault.convertToEncrypted(password: password, clips: values) }
    mustFail { try vault.save(values) }
    mustFail { try vault.create(password: String(repeating: "字", count: 7), clips: []) }
    mustFail { try vault.create(password: String(repeating: "字", count: 342), clips: []) }
    precondition(!manager.fileExists(atPath: directory.path))

    try vault.create(password: password, clips: values)
    precondition(vault.exists)
    let id = vault.keychainID!
    precondition(id.count == 32)
    try checkFormat(vault, .encrypted(id))
    let first = try Data(contentsOf: path)
    try vault.verifyPassword(password)
    mustFail { try vault.verifyPassword("wrong-password") }
    mustFail { try vault.verifyPassword("short") }
    precondition(vault.keychainID == id)
    try checkPermissions()
    try checkFile(first)
    for string in [note.text, note.source, note.bundleID, password, "bplist00"] {
        precondition(first.range(of: Data(string.utf8)) == nil)
    }
    precondition(first.range(of: image) == nil)
    // Simulate a failed staging write and a crash before the atomic rename.
    try manager.createDirectory(at: pending, withIntermediateDirectories: false)
    mustFail { try vault.save([]) }
    try manager.removeItem(at: pending)
    try checkFile(first)
    try first.prefix(128).write(to: pending)
    try vault.save(values)
    let second = try Data(contentsOf: path)
    precondition(first != second) // Each save gets its own nonce.
    precondition(vault.keychainID == id)
    try checkPermissions()
    vault.lock()
    precondition(vault.keychainID == nil)
    try checkFormat(vault, .encrypted(id))
    mustFail { try vault.verifyPassword(password) }
    mustFail { try vault.convertToPlain(clips: values) }
    mustFail { try vault.createPlain(clips: values) }
    mustFail { _ = try vault.openPlain() }
    mustFail { _ = try vault.unlock(password: password, expectedID: "different-vault") }
    mustFail { try vault.save([]) }
    mustFail { try vault.create(password: "new-password", clips: []) }
    try checkFile(second)
    let restored = try vault.unlock(password: password, expectedID: id)
    precondition(restored == values)
    mustFail { _ = try vault.unlock(password: "临时口令🔐test\u{0}fail") }
    mustFail { try vault.save([]) }
    try checkFile(second)

    _ = try vault.unlock(password: password)
    var large = picture
    large.image = Data(repeating: 1, count: 1024 * 1024)
    let tooLarge = (0..<65).map { _ in var copy = large; copy.id = UUID(); return copy }
    mustFail { try vault.save(tooLarge) }
    try checkFile(second)
    let another = try Vault(directory: directory)
    let loaded = try another.unlock(password: password)
    precondition(loaded == values)
    try another.save([note])
    let third = try Data(contentsOf: path)
    mustFail { try vault.verifyPassword(password) }
    mustFail { try vault.convertToPlain(clips: values) }
    mustFail { try vault.save([]) }
    mustFail { try vault.destroy() }
    try checkFile(third)
    let latest = try vault.unlock(password: password)
    precondition(latest == [note])
    another.lock()

    // Corrupt the version, salt, ciphertext and tag independently.
    for index in [0, 12, third.count / 2, third.count - 1] {
        var changed = third
        changed[index] ^= 1
        try changed.write(to: path)
        mustFail { _ = try vault.unlock(password: password) }
        mustFail { try vault.save(values) }
        try checkFile(changed)
    }
    try third.prefix(20).write(to: path)
    mustFail { _ = try vault.unlock(password: password) }
    let oversized = try FileHandle(forWritingTo: path)
    try oversized.truncate(atOffset: 64 * 1024 * 1024 + 1)
    try oversized.close()
    mustFail { _ = try vault.unlock(password: password) }
    mustFail { try vault.destroy() } // The file changed while this instance was locked.
    mustFail { _ = try vault.inspect() } // Explicitly inspect this damaged revision before reset.
    try first.prefix(128).write(to: pending)
    try vault.destroy()
    precondition(!vault.exists && !manager.fileExists(atPath: pending.path))

    let target = root.appendingPathComponent("untouched")
    try first.write(to: target)
    try manager.createSymbolicLink(at: path, withDestinationURL: target)
    mustFail { _ = try vault.inspect() }
    mustFail { _ = try vault.openPlain() }
    mustFail { _ = try vault.unlock(password: password) }
    mustFail { try vault.create(password: password, clips: []) }
    mustFail { try vault.destroy() }
    let untouched = try Data(contentsOf: target)
    precondition(untouched == first)
    try manager.removeItem(at: path)

    let alias = root.appendingPathComponent("alias", isDirectory: true)
    try manager.createSymbolicLink(at: alias, withDestinationURL: directory)
    let linked = try Vault(directory: alias)
    mustFail { _ = try linked.inspect() }
    mustFail { try linked.create(password: password, clips: values) }
    precondition(!vault.exists)

    let maximum = String(repeating: "🔐", count: 256)
    try vault.create(password: maximum, clips: [])
    vault.lock()
    let empty = try vault.unlock(password: maximum)
    precondition(empty.isEmpty)
    try vault.destroy()
    try vault.destroy()
    mustFail { try vault.save(values) }
    precondition(!vault.exists)

    // A fixed encrypted v1 archive built independently of Vault's current writer.
    let legacy = Data(base64Encoded: """
        Q2xpcERlY2sBAAECAwQFBgcICQoLDA0OD+a8JY2ytpjnpRg6zpHWBihO2zYFNH3vfzVgyTsNhT42
        uiM6Q58hbVJTUPx5MjXR/VlaDRFrgfcrETU5oF2TnKIcJY39zAUfhGSpKd2PFU689IXnua/6o4zG
        dL4VegaLsxfZHf45LaZOUe2dxBVl99JW1GMzXivEA5dErHLFevITAX0cTt9qOXk1Gaao2WCR6jJl
        fuMB3xUrOGbEI6zhYLcoYRrZb97TTIS4zVjAqWyegsOMjaQPoOCXwaHMRk6ORTm6sTc5GqCxpk9G
        qCT0XKNepWMc3veUvA5JW9NDiRafBFxgdBlWfQ==
        """, options: .ignoreUnknownCharacters)!
    let oldID = "000102030405060708090a0b0c0d0e0f"
    try legacy.write(to: path)
    try checkFormat(vault, .encrypted(oldID))
    let oldClips = try vault.unlock(password: "test-old-v1", expectedID: oldID)
    precondition(oldClips.count == 1 && oldClips[0].text == "Legacy clipboard" && oldClips[0].pinned)
    precondition(vault.keychainID == oldID)
    try checkFile(legacy)
    try vault.destroy()

    var rich = note
    rich.title = "测试名称"
    rich.board = Pinboard(name: "Pinned", color: 0x88ccff)
    rich.rtf = Data(#"{\rtf1 plain}"#.utf8)
    let local = [rich, large]
    try vault.createPlain(clips: local)
    try checkFormat(vault, .plain)
    try checkPermissions()
    precondition(vault.keychainID == nil)
    let bytes = try Data(contentsOf: path)
    let plainMagic = Data("ClipDeckPlain\u{1}".utf8)
    precondition(bytes.starts(with: plainMagic) && bytes.range(of: Data("bplist00".utf8)) != nil)
    precondition(bytes.range(of: large.image!) != nil && bytes.count < large.image!.count + 8192)
    mustFail { try vault.verifyPassword(password) }
    mustFail { try vault.convertToPlain(clips: []) }
    mustFail { try vault.convertToEncrypted(password: "short", clips: []) }
    mustFail { try vault.save(tooLarge) }
    mustFail { try vault.save([rich, rich]) }
    mustFail { try vault.create(password: password, clips: []) }
    try checkFile(bytes)
    vault.lock()
    mustFail { try vault.save([]) }
    mustFail { _ = try vault.unlock(password: password) }
    mustFail { try vault.convertToEncrypted(password: password, clips: local) }
    try manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path)
    try manager.setAttributes([.posixPermissions: 0o644], ofItemAtPath: path.path)
    let plainClips = try vault.openPlain()
    precondition(plainClips == local)
    try checkPermissions()
    let hardLink = root.appendingPathComponent("second-link")
    try manager.linkItem(at: path, to: hardLink)
    mustFail { _ = try another.inspect() }
    mustFail { try vault.save([]) }
    mustFail { try vault.destroy() }
    try manager.removeItem(at: hardLink)
    let directoryLock = open(directory.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
    precondition(directoryLock >= 0 && flock(directoryLock, LOCK_EX | LOCK_NB) == 0)
    mustFail { _ = try another.inspect() }
    mustFail { try vault.save([]) }
    close(directoryLock)
    try checkFile(bytes)

    // Failed conversions leave the source file and its live session usable.
    try manager.createDirectory(at: pending, withIntermediateDirectories: false)
    mustFail { try vault.convertToEncrypted(password: password, clips: []) }
    try manager.removeItem(at: pending)
    try checkFile(bytes)
    try vault.save([])
    let emptyPlain = try another.openPlain()
    precondition(emptyPlain.isEmpty)
    try vault.save(local)
    let reopened = try another.openPlain()
    precondition(reopened == local)
    try vault.convertToEncrypted(password: password, clips: reopened)
    let convertedID = vault.keychainID!
    precondition(convertedID != id && convertedID != oldID)
    let ciphertext = try Data(contentsOf: path)
    precondition(ciphertext.range(of: large.image!) == nil && ciphertext.range(of: Data(rich.text.utf8)) == nil)
    mustFail { try another.save([]) }
    mustFail { try another.convertToEncrypted(password: password, clips: []) }
    mustFail { try another.destroy() }
    mustFail { _ = try another.openPlain() }
    try checkFile(ciphertext)
    try checkPermissions()
    try manager.createDirectory(at: pending, withIntermediateDirectories: false)
    mustFail { try vault.convertToPlain(clips: []) }
    try manager.removeItem(at: pending)
    try checkFile(ciphertext)
    try vault.verifyPassword(password)

    // A staged plaintext left behind by a crash must never win over ciphertext.
    let locked = try Vault(directory: directory)
    try bytes.write(to: pending)
    try checkFormat(locked, .encrypted(convertedID))
    try checkFile(ciphertext)
    let converted = try vault.unlock(password: password, expectedID: convertedID)
    precondition(converted == local)
    try vault.convertToPlain(clips: converted)
    precondition(vault.keychainID == nil)
    try checkFormat(vault, .plain)
    try checkPermissions()
    mustFail { _ = try locked.unlock(password: password, expectedID: convertedID) }
    mustFail { try locked.destroy() }
    let returned = try another.openPlain()
    precondition(returned == local)

    // Even with a matching plain checksum, a malformed history must fail closed.
    let encoder = PropertyListEncoder()
    encoder.outputFormat = .binary
    let duplicate = try encoder.encode([rich, rich])
    let invalid = plainMagic + SHA256.hash(data: duplicate) + duplicate
    var damaged = bytes
    damaged[damaged.count / 2] ^= 1
    var future = bytes
    future[plainMagic.count - 1] = 2
    for bad in [invalid, damaged, future, bytes.prefix(16), duplicate, Data()] {
        try bad.write(to: path)
        if bad == invalid || bad == damaged { try checkFormat(vault, .plain) }
        else { mustFail { _ = try vault.inspect() } }
        mustFail { _ = try vault.openPlain() }
        mustFail { try vault.save([]) }
        mustFail { try vault.createPlain(clips: []) }
        try checkFile(bad)
    }
    try vault.destroy()
    try bytes.write(to: pending)
    try checkFormat(vault, .missing)
    precondition(!vault.exists && !manager.fileExists(atPath: pending.path))
}
