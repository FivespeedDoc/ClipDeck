import AppKit
import Darwin

@MainActor
func runLocalImageFileTests() throws {
    let files = FileManager.default
    // /var and /tmp are symlinks. Use a physical path for the positive cases.
    guard let physical = realpath(files.temporaryDirectory.path, nil) else { throw CocoaError(.fileReadUnknown) }
    defer { free(physical) }
    let root = URL(filePath: String(cString: physical), directoryHint: .isDirectory)
        .appending(path: UUID().uuidString, directoryHint: .isDirectory)
    try files.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: root) }

    func item(_ string: String, as type: NSPasteboard.PasteboardType = .fileURL) -> NSPasteboardItem {
        let result = NSPasteboardItem()
        precondition(result.setString(string, forType: type))
        return result
    }
    let policy = IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES
    let previous = getiopolicy_np(policy, IOPOL_SCOPE_THREAD)
    let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")!
    let file = root.appending(path: "图片 #1 100%.PnG", directoryHint: .notDirectory)
    try png.write(to: file)
    let url = file.absoluteString
    let copy = item(url)
    precondition(LocalImageFile.supports(copy))
    let image = LocalImageFile.load(copy)
    precondition(image?.data == png && image?.type == .png)
    precondition(getiopolicy_np(policy, IOPOL_SCOPE_THREAD) == previous)
    precondition(LocalImageFile.load(item(url.replacingOccurrences(of: "file:///", with: "file://localhost/")))?.data == png)
    for type in [NSPasteboard.PasteboardType.string, .URL] {
        precondition(!LocalImageFile.supports(item(url, as: type)))
        precondition(LocalImageFile.load(item(url, as: type)) == nil)
    }

    for ext in ["png", "jpg", "JPEG", "Heic", "HEIF", "webp", "gif", "tiff", "bmp"] {
        let missing = item(root.absoluteString + "missing." + ext)
        precondition(LocalImageFile.supports(missing))
        precondition(LocalImageFile.load(missing) == nil)
    }
    for other in [
        url + ".svg", url + ".pdf", url + ".txt", url + ".tif", url + "?id=1", url + "#fragment",
        url + "%00.png", url + "/another%2Fname.png", root.absoluteString + "../escape.png",
        url.replacingOccurrences(of: "file:///", with: "file://server.invalid/"),
        url.replacingOccurrences(of: "file:///", with: "file://user@localhost/"),
        "https://example.invalid/image.png", "file:relative.png", "file:////server.invalid/test.png",
        "file:///" + String(repeating: "a", count: 4096) + ".png"
    ] {
        precondition(!LocalImageFile.supports(item(other)))
        precondition(LocalImageFile.load(item(other)) == nil)
    }

    let link = root.appending(path: "symlink.png", directoryHint: .notDirectory)
    try files.createSymbolicLink(at: link, withDestinationURL: file)
    precondition(LocalImageFile.load(item(link.absoluteString)) == nil)
    let parent = root.appending(path: "parent", directoryHint: .notDirectory)
    try files.createSymbolicLink(at: parent, withDestinationURL: root)
    precondition(LocalImageFile.load(item(parent.appending(path: file.lastPathComponent).absoluteString)) == nil)
    let directory = root.appending(path: "folder.png", directoryHint: .notDirectory)
    try files.createDirectory(at: directory, withIntermediateDirectories: false)
    precondition(LocalImageFile.load(item(directory.absoluteString)) == nil)
    let pipe = root.appending(path: "pipe.png", directoryHint: .notDirectory)
    precondition(mkfifo(pipe.path, 0o600) == 0)
    precondition(LocalImageFile.load(item(pipe.absoluteString)) == nil)
    try files.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
    precondition(LocalImageFile.load(copy) == nil)

    let sparse = root.appending(path: "size.png", directoryHint: .notDirectory)
    try Data().write(to: sparse)
    let sized = item(sparse.absoluteString)
    precondition(LocalImageFile.load(sized) == nil)
    let handle = try FileHandle(forWritingTo: sparse)
    defer { try? handle.close() }
    let limit = 32 * 1024 * 1024
    try handle.truncate(atOffset: UInt64(limit))
    precondition(LocalImageFile.load(sized)?.data.count == limit)
    try handle.truncate(atOffset: UInt64(limit + 1))
    precondition(LocalImageFile.load(sized) == nil)
    precondition(getiopolicy_np(policy, IOPOL_SCOPE_THREAD) == previous)
}
