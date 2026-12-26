import AppKit
import UniformTypeIdentifiers

/// Some pasteboard writers publish a file promise or an HTML link alongside
/// the actual pixels. Only request declared raster data, never a promised file.
struct ClipboardImage {
    typealias Format = NSPasteboard.PasteboardType
    let bytes: Data
    let type: Format
    let source: Capture.Application
    let date: Date

    enum Outcome {
        case success(Clip)
        case invalid
        case animated
    }

    func decode() -> Outcome {
        if ImageCodec.isAnimated(bytes,type:type) { return .animated }
        guard let result = ImageCodec.decode(bytes,type:type) else { return .invalid }
        var clip = Clip(kind:.image,text:result.size,image:result.data,source:source.name,bundleID:source.id)
        clip.createdAt = date
        return .success(clip)
    }

    static let archiveTypes = [Format("com.apple.webarchive"), Format("Apple Web Archive pasteboard type")]
    private static let mime: [String:Format] = [
        "image/png":.png, "image/jpeg":Format(UTType.jpeg.identifier), "image/gif":Format(UTType.gif.identifier),
        "image/bmp":Format(UTType.bmp.identifier), "image/tiff":.tiff, "image/webp":Format(UTType.webP.identifier),
        "image/heic":Format(UTType.heic.identifier), "image/heif":Format(UTType.heif.identifier)
    ]

    // No WebKit, NSKeyedUnarchiver, or resource requests. Only a main image
    // or a single inline image in a small, image-only fragment is considered.
    static func webArchive(_ data: Data) -> (Data,Format)? {
        guard data.count <= ImageCodec.inputLimit, data.starts(with:"bplist00".utf8),
              let dict = try? PropertyListSerialization.propertyList(from:data,options:[],format:nil) as? [String:Any],
              let main = dict["WebMainResource"] as? [String:Any] else { return nil }
        func resource(_ values:[String:Any]) -> (Data,Format)? {
            guard let mime = values["WebResourceMIMEType"] as? String, let type = Self.mime[mime.lowercased()],
                  let bytes = values["WebResourceData"] as? Data, !bytes.isEmpty else { return nil }
            return (bytes,type)
        }
        if let picture = resource(main) { return picture }
        guard main["WebResourceMIMEType"] as? String == "text/html",
              let fragment = main["WebResourceData"] as? Data, fragment.count <= 64 * 1024,
              let markup = String(data:fragment,encoding:.utf8),
              let children = dict["WebSubresources"] as? [[String:Any]], children.count == 1,
              let url = children[0]["WebResourceURL"] as? String, !url.isEmpty,
              let source = singleImageSource(markup), source == url else { return nil }
        return resource(children[0])
    }

    private static func singleImageSource(_ markup: String) -> String? {
        let value = markup.trimmingCharacters(in:.whitespacesAndNewlines)
        guard value.prefix(5).lowercased() == "<img ", value.last == ">",
              !value.dropFirst().contains("<"), !value.dropLast().contains(">"),
              let marker = value.range(of:" src=",options:.caseInsensitive),
              marker.upperBound < value.endIndex else { return nil }
        let tail = value[marker.upperBound...]
        guard let quote = tail.first, quote == "\"" || quote == "'",
              let end = tail.dropFirst().firstIndex(of:quote) else { return nil }
        return String(tail[tail.index(after:tail.startIndex)..<end])
    }

    static func embedded(_ data: Data) -> (Data,Format)? {
        guard data.count <= 8 * 1024 * 1024,
              let markup = String(data:data,encoding:.utf8),
              let src = singleImageSource(markup), src.prefix(5).lowercased() == "data:",
              let comma = src.prefix(40).firstIndex(of:",") else { return nil }
        let header = src[..<comma].lowercased()
        guard header.hasSuffix(";base64"), let type = mime[String(header.dropFirst(5).dropLast(7))],
              let bytes = Data(base64Encoded:String(src[src.index(after:comma)...])), !bytes.isEmpty else { return nil }
        return (bytes,type)
    }
}

/// At most one decode in progress and one waiting image. Clipboard reads and
/// privacy checks stay on the main actor, ImageIO work stays off it.
@MainActor final class PictureQueue {
    private let queue = DispatchQueue(label:"local.clipdeck.images",qos:.userInitiated)
    private struct Request {
        let image: ClipboardImage
        let completion: (ClipboardImage.Outcome) -> Void
    }
    private var running = false
    private var waiting: Request?

    func submit(_ image:ClipboardImage, completion:@escaping (ClipboardImage.Outcome) -> Void) {
        let work = Request(image:image,completion:completion)
        if running { waiting = work; return }
        start(work)
    }
    func discardWaiting() { waiting = nil }
    private func start(_ work:Request) {
        running = true
        let image = work.image
        queue.async { [weak self] in
            let result = autoreleasepool { image.decode() }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.running = false
                if let next = self.waiting {
                    self.waiting = nil
                    self.start(next)
                }
                work.completion(result)
            }
        }
    }
}

/// A TIFF is frequently tens of megabytes. Construct it only for an editor
/// which actually requests it. The lossless PNG is always immediately available.
final class ImagePasteboardProvider: NSObject, NSPasteboardItemDataProvider {
    let png: Data
    init(_ png: Data) { self.png = png }
    func pasteboard(_ pasteboard:NSPasteboard?, item:NSPasteboardItem, provideDataForType type:NSPasteboard.PasteboardType) {
        guard type == .tiff, let tiff = autoreleasepool(invoking: { ImageCodec.tiff(png) }) else { return }
        item.setData(tiff,forType:type)
    }
}
