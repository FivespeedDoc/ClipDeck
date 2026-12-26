import CommonCrypto
import CryptoKit
import Darwin
import Foundation
import Security

/// Call on the controller's serial storage queue. Only the derived key survives unlock.
final class Vault {
    enum Format: Equatable {
        case missing, plain, encrypted(String)
    }

    private enum Failure: LocalizedError {
        case password, locked, invalid, damaged, version, large, exists, changed, access, busy, crypto, write, delete

        var errorDescription: String? {
            switch self {
            case .password: return L("密码至少 8 个字符，最多 1024 字节。", "Use at least 8 characters and at most 1024 bytes.")
            case .locked: return L("请先解锁历史。", "Unlock your history first.")
            case .invalid: return L("密码错误或加密库已损坏。", "Wrong password or damaged vault.")
            case .damaged: return L("历史文件已损坏。", "The history file is damaged.")
            case .version: return L("历史文件格式不兼容，请检查版本。", "Incompatible history file. Check your ClipDeck version.")
            case .large: return L("历史文件超过 64 MiB。", "History file exceeds 64 MiB.")
            case .exists: return L("历史文件已存在，请先打开。", "History file already exists. Open it first.")
            case .changed: return L("历史文件已更改，请重新打开。", "History file changed. Reopen it.")
            case .access: return L("无法访问历史文件，请检查文件权限。", "Can’t access history. Check file permissions.")
            case .busy: return L("历史文件正忙，请稍后再试。", "History file busy. Try again later.")
            case .crypto: return L("无法生成密钥。", "Can’t create an encryption key.")
            case .write: return L("保存失败，请检查磁盘空间和权限。", "Can’t save. Check disk space and permissions.")
            case .delete: return L("删除失败，请检查文件权限。", "Can’t delete history. Check file permissions.")
            }
        }
    }

    // v1: magic + 16-byte salt (both authenticated), then the CryptoKit combined
    // AES-GCM box (12-byte nonce, encrypted binary plist, 16-byte tag).
    // The version fixes the KDF parameters. No work factor comes from disk.
    private static let magic = Data("ClipDeck\u{1}".utf8)
    private static let saltSize = 16
    private static let headerSize = magic.count + saltSize
    private static let overhead = headerSize + 12 + 16
    // Plain v1: a distinct magic, SHA-256 of the binary plist, then the plist.
    // This checksum detects accidental corruption. It provides no authentication.
    private static let plainMagic = Data("ClipDeckPlain\u{1}".utf8)
    private static let plainHeaderSize = plainMagic.count + SHA256.Digest.byteCount
    private static let plistMagic = Data("bplist00".utf8)
    private static let maxBytes = 64 * 1024 * 1024
    private static let maxItems = 500 // Largest history limit available in Settings.
    private static let filename = "History.vault"
    private static let staging = ".History.vault.pending"

    private enum Protection {
        case plain
        case encrypted(key: SymmetricKey, header: Data)
    }

    private struct Session {
        let protection: Protection
        let revision: Revision
    }

    /// Refuse stale writes after another instance saves, removes or replaces the file.
    private struct Revision: Equatable {
        let device: dev_t
        let inode: ino_t
        let size: off_t
        let modifiedSeconds: time_t
        let modifiedNanos: Int

        init(_ info: stat) {
            device = info.st_dev
            inode = info.st_ino
            size = info.st_size
            modifiedSeconds = info.st_mtimespec.tv_sec
            modifiedNanos = info.st_mtimespec.tv_nsec
        }
    }

    private let directory: URL
    // A failed unlock must not silently retarget a pending delete confirmation.
    // Remember only explicitly inspected revisions and successful sessions.
    private var observedRevision: Revision?
    private var session: Session? {
        didSet { if let session { observedRevision = session.revision } }
    }

    /// A custom directory must be dedicated to this vault. It is made private on use.
    init(directory: URL? = nil) throws {
        if let directory {
            guard directory.isFileURL else { throw Failure.access }
            self.directory = directory
        } else {
            guard let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                                       in: .userDomainMask).first else { throw Failure.access }
            self.directory = base.appendingPathComponent("ClipDeck", isDirectory: true)
        }
    }

    var exists: Bool {
        var info = stat()
        // Permission errors must not make the controller treat an existing vault as new.
        return lstat(directory.appendingPathComponent(Self.filename).path, &info) == 0 || errno != ENOENT
    }

    /// The random salt identifies the vault across saves without changing encrypted v1.
    private static func account(_ header: Data) -> String {
        header.suffix(saltSize).map { String(format: "%02x", $0) }.joined()
    }

    var keychainID: String? {
        guard case .encrypted(_, let header) = session?.protection else { return nil }
        return Self.account(header)
    }

    /// Only route to a reader here. The header is untrusted until the reader succeeds.
    func inspect() throws -> Format {
        guard let (prefix, revision) = try read(headerOnly: true) else { return .missing }
        if prefix.starts(with: Self.magic) {
            guard revision.size > Self.overhead else { throw Failure.damaged }
            return .encrypted(Self.account(prefix.prefix(Self.headerSize)))
        }
        if prefix.starts(with: Self.plainMagic) {
            guard prefix.dropFirst(Self.plainHeaderSize).starts(with: Self.plistMagic) else { throw Failure.damaged }
            return .plain
        }
        throw Failure.version
    }

    func create(password: String, clips: [Clip]) throws {
        guard !exists else { throw Failure.exists }
        try store(clips, using: newEncryption(password), replacing: nil)
    }

    func createPlain(clips: [Clip]) throws {
        guard !exists else { throw Failure.exists }
        try store(clips, using: .plain, replacing: nil)
    }

    // A conversion requires a live session in the source mode. Preserve that
    // session on every failure, including a race with a save from another app.
    func convertToEncrypted(password: String, clips: [Clip]) throws {
        guard let session, case .plain = session.protection else { throw Failure.locked }
        try store(clips, using: newEncryption(password), replacing: session.revision)
    }

    func convertToPlain(clips: [Clip]) throws {
        guard let session, case .encrypted = session.protection else { throw Failure.locked }
        try store(clips, using: .plain, replacing: session.revision)
    }

    private func newEncryption(_ password: String) throws -> Protection {
        try validate(password)
        var salt = Data(count: Self.saltSize)
        let status = salt.withUnsafeMutableBytes {
            SecRandomCopyBytes(kSecRandomDefault, $0.count, $0.baseAddress!)
        }
        guard status == errSecSuccess else { throw Failure.crypto }
        return .encrypted(key: try deriveKey(password, salt: salt), header: Self.magic + salt)
    }

    func unlock(password: String, expectedID: String? = nil) throws -> [Clip] {
        lock()
        try validate(password)
        guard let (bytes, revision) = try read() else { throw Failure.access }
        guard bytes.count > Self.overhead else { throw Failure.invalid }
        guard bytes.starts(with: Self.magic) else { throw Failure.version }
        // A retained Data slice would keep the whole archive alive until lock().
        let header = bytes.subdata(in: 0..<Self.headerSize)
        if let expectedID, Self.account(header) != expectedID { throw Failure.changed }
        let key = try deriveKey(password, salt: header.suffix(Self.saltSize))
        let clips: [Clip]
        do {
            let box = try AES.GCM.SealedBox(combined: bytes.dropFirst(Self.headerSize))
            var plaintext = try AES.GCM.open(box, using: key, authenticating: header)
            defer { plaintext.resetBytes(in: plaintext.indices) }
            clips = try decode(plaintext)
        } catch { throw Failure.invalid }
        try verifyRevision(revision)
        session = Session(protection: .encrypted(key: key, header: header), revision: revision)
        return clips
    }

    /// Confirm a password before saving it to Keychain, without ending the session.
    func verifyPassword(_ password: String) throws {
        guard let session, case .encrypted(let key, let header) = session.protection else { throw Failure.locked }
        try validate(password)
        guard try deriveKey(password, salt: header.suffix(Self.saltSize)) == key else { throw Failure.invalid }
        try verifyRevision(session.revision)
    }

    func openPlain() throws -> [Clip] {
        lock()
        guard let (bytes, revision) = try read() else { throw Failure.access }
        guard bytes.starts(with: Self.plainMagic) else { throw Failure.version }
        let plaintext = bytes.dropFirst(Self.plainHeaderSize)
        let checksum = bytes.prefix(Self.plainHeaderSize).dropFirst(Self.plainMagic.count)
        guard plaintext.starts(with: Self.plistMagic),
              checksum.elementsEqual(SHA256.hash(data: plaintext)) else { throw Failure.damaged }
        let clips = try decode(plaintext)
        try verifyRevision(revision)
        session = Session(protection: .plain, revision: revision)
        return clips
    }

    func save(_ clips: [Clip]) throws {
        guard let session else { throw Failure.locked }
        try store(clips, using: session.protection, replacing: session.revision)
    }

    func lock() { session = nil }

    /// Explicit reset is available even when the passphrase was forgotten.
    func destroy() throws {
        if exists || FileManager.default.fileExists(atPath: directory.appendingPathComponent(Self.staging).path) {
            try withDirectory { dir in
                try discardStaging(in: dir)
                guard let existing = try revision(in: dir) else { return }
                if let previous = session?.revision ?? observedRevision, previous != existing { throw Failure.changed }
                guard unlinkat(dir, Self.filename, 0) == 0 else { throw Failure.delete }
            }
        }
        lock()
        observedRevision = nil
    }

    private func validate(_ password: String) throws {
        guard password.utf8.count <= 1024, password.count >= 8 else { throw Failure.password }
    }

    private func deriveKey(_ password: String, salt: Data) throws -> SymmetricKey {
        try withUnsafeTemporaryAllocation(of: UInt8.self, capacity: 32) { buffer in
            defer { _ = memset_s(buffer.baseAddress, buffer.count, 0, buffer.count) }
            let status = password.withCString { chars in
                salt.withUnsafeBytes { raw in
                    CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), chars, password.utf8.count,
                                          raw.bindMemory(to: UInt8.self).baseAddress, raw.count,
                                          CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 600_000,
                                          buffer.baseAddress, buffer.count)
                }
            }
            guard status == kCCSuccess else { throw Failure.crypto }
            return SymmetricKey(data: UnsafeRawBufferPointer(buffer))
        }
    }

    private func read(headerOnly: Bool = false) throws -> (Data, Revision)? {
        var directoryInfo = stat()
        if lstat(directory.path, &directoryInfo) != 0 && errno == ENOENT { return nil }
        return try withDirectory { dir in
            // A crash during a conversion can leave plaintext next to an intact
            // encrypted vault. Never promote a pending file, even on first launch.
            try discardStaging(in: dir)
            guard let expected = try revision(in: dir) else { return nil }
            if headerOnly { observedRevision = expected }
            guard expected.size <= Self.maxBytes else { throw Failure.large }
            guard expected.size > 0 else { throw Failure.damaged }
            let fd = openat(dir, Self.filename, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard fd >= 0 else { throw Failure.access }
            let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            defer { try? file.close() }
            var info = stat()
            guard fstat(fd, &info) == 0, Revision(info) == expected else { throw Failure.changed }
            if info.st_mode & 0o777 != 0o600 {
                guard fchmod(fd, 0o600) == 0 else { throw Failure.access }
            }
            let headerBytes = max(Self.headerSize, Self.plainHeaderSize + Self.plistMagic.count)
            let count = headerOnly ? min(Int(expected.size), headerBytes) : Int(expected.size)
            guard let data = try? file.read(upToCount: count), data.count == count else { throw Failure.damaged }
            guard try revision(in: dir) == expected else { throw Failure.changed }
            return (data, expected)
        }
    }

    // A binary plist can refer to the same large object many times. Enforce
    // limits as each item is decoded, before expanding a whole array in memory.
    private struct Limits {
        private var available = History.budget
        private var pinned = History.budget / 2
        private var pins = History.pinLimit
        private var bytes = maxBytes - overhead
        private var ids = Set<UUID>()
        private var boards = [UUID: Pinboard]()

        mutating func accept(_ clip: Clip) throws {
            guard ids.count < maxItems, ids.insert(clip.id).inserted,
                  (.distantPast ... Date.distantFuture).contains(clip.createdAt),
                  (clip.kind == .image) == (clip.image != nil) else { throw Failure.damaged }
            if let board = clip.board {
                guard clip.pinned, boards[board.id] == nil || boards[board.id] == board else { throw Failure.damaged }
                boards[board.id] = board
            }
            available -= clip.byteCount
            bytes -= clip.byteCount + clip.source.utf8.count + clip.bundleID.utf8.count
            bytes -= (clip.title?.utf8.count ?? 0) + (clip.board?.name.utf8.count ?? 0)
            if clip.pinned {
                pins -= 1
                pinned -= clip.byteCount
            }
            guard available >= 0, pins >= 0, pinned >= 0, bytes >= 0 else { throw Failure.damaged }
        }
    }

    private struct Archive: Decodable {
        var clips = [Clip]()

        init(from decoder: Decoder) throws {
            var list = try decoder.unkeyedContainer()
            var limits = Limits()
            while !list.isAtEnd {
                let clip = try list.decode(Clip.self)
                try limits.accept(clip)
                clips.append(clip)
            }
        }
    }

    private func decode(_ plaintext: Data) throws -> [Clip] {
        do { return try PropertyListDecoder().decode(Archive.self, from: plaintext).clips }
        catch { throw Failure.damaged }
    }

    private func store(_ clips: [Clip], using protection: Protection, replacing previous: Revision?) throws {
        var limits = Limits()
        for clip in clips { try limits.accept(clip) }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        guard var plaintext = try? encoder.encode(clips) else { throw Failure.write }
        defer { plaintext.resetBytes(in: plaintext.indices) }
        guard plaintext.count <= Self.maxBytes - Self.overhead else { throw Failure.large }
        let revision: Revision
        switch protection {
        case .plain:
            let header = Self.plainMagic + SHA256.hash(data: plaintext)
            revision = try commit(header: header, payload: plaintext, replacing: previous)
        case .encrypted(let key, let header):
            guard let box = try? AES.GCM.seal(plaintext, using: key, authenticating: header),
                  let encrypted = box.combined else { throw Failure.write }
            revision = try commit(header: header, payload: encrypted, replacing: previous)
        }
        session = Session(protection: protection, revision: revision)
    }

    private func commit(header: Data, payload: Data, replacing previous: Revision?) throws -> Revision {
        try withDirectory(create: previous == nil) { dir in
            guard try revision(in: dir) == previous else { throw Failure.changed }
            try excludeFromBackup(directory)
            try discardStaging(in: dir)
            let temporary = Self.staging
            let fd = openat(dir, temporary, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC | O_NOFOLLOW, 0o600)
            guard fd >= 0 else { throw Failure.write }
            let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            var committed = false
            defer {
                if !committed {
                    try? file.close()
                    unlinkat(dir, temporary, 0)
                }
            }
            guard fchmod(fd, 0o600) == 0 else { throw Failure.access }
            var info = stat()
            do {
                try excludeFromBackup(directory.appendingPathComponent(temporary))
                try file.write(contentsOf: header)
                try file.write(contentsOf: payload)
                try file.synchronize()
                guard fstat(fd, &info) == 0, info.st_size == header.count + payload.count else {
                    throw Failure.write
                }
                try file.close()
            } catch { throw Failure.write }
            guard try revision(in: dir, name: temporary) == Revision(info),
                  try revision(in: dir) == previous else { throw Failure.changed }
            // The only commit point. A new vault may never replace an existing file.
            let flags = previous == nil ? UInt32(RENAME_EXCL) : 0
            guard renameatx_np(dir, temporary, dir, Self.filename, flags) == 0 else { throw Failure.write }
            committed = true
            return Revision(info)
        }
    }

    // The directory lock makes the staging name exclusive to this writer.
    private func discardStaging(in dir: Int32) throws {
        if unlinkat(dir, Self.staging, 0) != 0 && errno != ENOENT { throw Failure.write }
    }

    private func withDirectory<T>(create: Bool = false, _ action: (Int32) throws -> T) throws -> T {
        if create {
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                       attributes: [.posixPermissions: 0o700])
            } catch { throw Failure.access }
        }
        let dir = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard dir >= 0 else { throw Failure.access }
        defer { close(dir) }
        var info = stat()
        guard fstat(dir, &info) == 0, info.st_uid == geteuid() else { throw Failure.access }
        guard flock(dir, LOCK_EX | LOCK_NB) == 0 else { throw Failure.busy }
        if info.st_mode & 0o777 != 0o700 {
            guard fchmod(dir, 0o700) == 0 else { throw Failure.access }
        }
        return try action(dir)
    }

    // Decoding and key derivation happen outside the directory lock.
    private func verifyRevision(_ expected: Revision) throws {
        try withDirectory { dir in
            guard try revision(in: dir) == expected else { throw Failure.changed }
        }
    }

    private func revision(in dir: Int32, name: String = Vault.filename) throws -> Revision? {
        var info = stat()
        guard fstatat(dir, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
            if errno == ENOENT { return nil }
            throw Failure.access
        }
        guard info.st_mode & S_IFMT == S_IFREG, info.st_uid == geteuid(), info.st_nlink == 1 else {
            throw Failure.access
        }
        return Revision(info)
    }

    private func excludeFromBackup(_ url: URL) throws {
        var item = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        do { try item.setResourceValues(values) }
        catch { throw Failure.write }
    }
}
