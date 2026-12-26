import AppKit
import Darwin
import UniformTypeIdentifiers

/// Capture checks the source and item count, then validates and re-encodes the
/// returned bytes in the same image pipeline as an inline pasteboard image.
@MainActor
enum LocalImageFile {
    private static let limit = 32 * 1024 * 1024
    private static let formats: [String: UTType] = [
        "png": .png, "jpg": .jpeg, "jpeg": .jpeg, "heic": .heic, "heif": .heif,
        "webp": .webP, "gif": .gif, "tiff": .tiff, "bmp": .bmp
    ]

    static func supports(_ item: NSPasteboardItem) -> Bool {
        candidate(item) != nil
    }

    static func load(_ item: NSPasteboardItem) -> (data: Data, type: NSPasteboard.PasteboardType)? {
        guard let file = candidate(item), let data = read(file.path) else { return nil }
        return (data, .init(file.type.identifier))
    }

    // Parse only the typed file URL. Avoid filesystem lookups while deciding
    // whether an item qualifies, including URL APIs that infer directory status.
    private static func candidate(_ item: NSPasteboardItem) -> (path: String, type: UTType)? {
        guard item.types.contains(.fileURL),
              let bytes = item.data(forType: .fileURL), bytes.count <= 4096,
              let value = String(data: bytes, encoding: .utf8),
              let url = URLComponents(string: value, encodingInvalidCharacters: false),
              url.scheme?.lowercased() == "file", ["", "localhost"].contains(url.host?.lowercased() ?? ""),
              url.user == nil, url.password == nil, url.port == nil, url.query == nil, url.fragment == nil,
              !url.percentEncodedPath.lowercased().contains("%2f"),
              let path = url.percentEncodedPath.removingPercentEncoding, path.hasPrefix("/"),
              path.utf8.count < PATH_MAX, !path.utf8.contains(0) else { return nil }
        let parts = path.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
        guard parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
              let name = parts.last, let type = formats[(String(name) as NSString).pathExtension.lowercased()]
        else { return nil }
        return (path, type)
    }

    private static func read(_ path: String) -> Data? {
        // Keep the prohibition in force through open and read even if a cloud
        // provider evicts the local copy between the two operations.
        let policy = IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES
        let previous = getiopolicy_np(policy, IOPOL_SCOPE_THREAD)
        guard previous >= 0,
              setiopolicy_np(policy, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF) == 0 else { return nil }
        defer { setiopolicy_np(policy, IOPOL_SCOPE_THREAD, previous) }

        guard localMount(path) else { return nil }
        let flags = O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC | O_NOCTTY
        let probe = open(path, flags | O_EVTONLY)
        guard probe >= 0 else { return nil }
        defer { close(probe) }
        guard let expected = metadata(probe) else { return nil }

        // Respect the sandbox grant for this specific copy. Never request
        // additional access or follow aliases to get around a denied open.
        let fd = open(path, flags | O_RDONLY)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        guard let file = metadata(fd), file.st_dev == expected.st_dev, file.st_ino == expected.st_ino,
              file.st_size == expected.st_size else { return nil }
        var data = Data(count: Int(file.st_size))
        let count = data.withUnsafeMutableBytes { buffer in
            Darwin.read(fd, buffer.baseAddress, buffer.count)
        }
        var end = stat()
        guard count == data.count, fstat(fd, &end) == 0, end.st_size == file.st_size,
              end.st_mtimespec.tv_sec == file.st_mtimespec.tv_sec,
              end.st_mtimespec.tv_nsec == file.st_mtimespec.tv_nsec else { return nil }
        return data
    }

    private static func metadata(_ fd: Int32) -> stat? {
        var volume = statfs()
        var file = stat()
        guard fstatfs(fd, &volume) == 0, volume.f_flags & UInt32(MNT_LOCAL) != 0,
              fstat(fd, &file) == 0, file.st_mode & S_IFMT == S_IFREG,
              file.st_mode & (S_IRUSR | S_IRGRP | S_IROTH) != 0,
              file.st_flags & UInt32(SF_DATALESS | SF_RESTRICTED) == 0,
              file.st_size > 0, file.st_size <= limit else { return nil }
        return file
    }

    // Consult the kernel's cached mount table before touching a path. A
    // descriptor-level check above also covers mounts changed during lookup.
    private static func localMount(_ path: String) -> Bool {
        var mounts: UnsafeMutablePointer<statfs>?
        let count = getmntinfo_r_np(&mounts, MNT_NOWAIT)
        guard count > 0, let mounts else { return false }
        defer { free(mounts) }
        func normalized(_ path: String) -> String {
            let lower = path.lowercased()
            let data = "/system/volumes/data"
            return lower.hasPrefix(data + "/") ? String(lower.dropFirst(data.count)) : lower
        }
        let target = normalized(path)
        for var mount in UnsafeBufferPointer(start: mounts, count: Int(count))
            where mount.f_flags & UInt32(MNT_LOCAL | MNT_AUTOMOUNTED) != UInt32(MNT_LOCAL) {
            let name = withUnsafeBytes(of: &mount.f_mntonname) { bytes in
                String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
            }
            let root = normalized(name)
            if root.isEmpty || root == "/" || target == root || target.hasPrefix(root + "/") { return false }
        }
        return true
    }
}
