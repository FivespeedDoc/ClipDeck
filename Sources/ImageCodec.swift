import AppKit
import ImageIO
import UniformTypeIdentifiers

enum ImageCodec {
    typealias Format = NSPasteboard.PasteboardType

    static let inputLimit = 32 * 1024 * 1024
    static let pngLimit = 20 * 1024 * 1024
    // An uncompressed 6K screenshot can occupy more than 75 MiB.
    private static let tiffLimit = 96 * 1024 * 1024

    // Map only explicit raster representations. Never treat a file URL, PDF,
    // arbitrary data or a generic image promise as an inline bitmap.
    private static let representations: [(Format, UTType)] = {
        let names: [(UTType, [String])] = [
            (.png, ["image/png", "image/x-png", "Apple PNG pasteboard type"]),
            (.jpeg, ["public.jpg", "image/jpeg", "image/jpg", "image/pjpeg", "Apple JPEG pasteboard type"]),
            (.heic, ["image/heic"]),
            (.heif, ["image/heif"]),
            (.webP, ["public.webp", "com.google.webp", "image/webp"]),
            (.gif, ["public.gif", "image/gif"]),
            (.bmp, ["public.bmp", "image/bmp", "image/x-bmp", "image/x-ms-bmp"]),
            (.tiff, ["public.tif", "image/tiff", "image/tif", "image/x-tiff",
                     "NeXT TIFF v4.0 pasteboard type", "NSTIFFPboardType"])
        ]
        return names.flatMap { type, aliases in
            ([type.identifier] + aliases).map { (Format($0), type) }
        }
    }()
    static let formats = representations.map(\.0)
    private static let types = Dictionary(uniqueKeysWithValues: representations)

    static func inputLimit(for type: Format) -> Int {
        types[type] == .tiff ? tiffLimit : inputLimit
    }

    static func isAnimated(_ data: Data, type: Format) -> Bool {
        guard let source = source(data, type: type) else { return false }
        return CGImageSourceGetCount(source) > 1
    }

    static func decode(_ data: Data, type: Format) -> (data: Data, size: String)? {
        guard let image = bitmap(data, type: type),
              let png = encode(image, as: .png, limit: pngLimit) else { return nil }
        return (png, "\(image.width) × \(image.height)")
    }

    // Called only when a paste target actually requests the TIFF representation.
    static func tiff(_ png: Data) -> Data? {
        guard png.count <= pngLimit, let image = bitmap(png, type: .png) else { return nil }
        return encode(image, as: .tiff, limit: tiffLimit)
    }

    private static func source(_ data: Data, type: Format) -> CGImageSource? {
        guard let kind = types[type], data.count <= inputLimit(for: type) else { return nil }
        switch kind {
        case .png: guard data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) else { return nil }
        case .jpeg: guard data.starts(with: [255, 216, 255]) else { return nil }
        case .tiff:
            guard data.starts(with: [73, 73, 42, 0]) || data.starts(with: [77, 77, 0, 42]) else { return nil }
        case .heic, .heif: guard data.dropFirst(4).starts(with: "ftyp".utf8) else { return nil }
        case .webP:
            guard data.starts(with: "RIFF".utf8), data.dropFirst(8).starts(with: "WEBP".utf8) else { return nil }
        case .gif: guard data.starts(with: "GIF87a".utf8) || data.starts(with: "GIF89a".utf8) else { return nil }
        case .bmp: guard data.starts(with: "BM".utf8) else { return nil }
        default: return nil
        }

        // ImageIO may identify the same HEIF container as public.heic or public.heif.
        let allowed = kind == .heic || kind == .heif
            ? [UTType.heic.identifier, UTType.heif.identifier] : [kind.identifier]
        var options: [CFString: Any] = [kCGImageSourceShouldCache: false]
        if #available(macOS 27, *) { options[kCGImageSourceAllowableTypes] = allowed }
        guard let source = CGImageSourceCreateWithData(data as CFData, options as CFDictionary),
              let actual = CGImageSourceGetType(source) as String?, allowed.contains(actual) else { return nil }
        return source
    }

    private static func bitmap(_ data: Data, type: Format) -> CGImage? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = source(data, type: type), CGImageSourceGetCount(source) == 1,
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
              let w = info[kCGImagePropertyPixelWidth] as? Int,
              let h = info[kCGImagePropertyPixelHeight] as? Int,
              (1...8192).contains(w), (1...8192).contains(h), w * h <= 24_000_000 else { return nil }

        let orientation = info[kCGImagePropertyOrientation] as? Int ?? 1
        let image: CGImage?
        if orientation == 1, (info[kCGImagePropertyDepth] as? Int ?? 8) <= 8,
           info[kCGImagePropertyColorModel] as? String == kCGImagePropertyColorModelRGB as String {
            // Avoid a second pixel buffer and preserve unpremultiplied PNG alpha.
            image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        } else {
            let transform: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: max(w, h),
                kCGImageSourceShouldCacheImmediately: true
            ]
            image = CGImageSourceCreateThumbnailAtIndex(source, 0, transform as CFDictionary)
        }
        let swap = (5...8).contains(orientation)
        guard let image, CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
              image.width == (swap ? h : w), image.height == (swap ? w : h) else { return nil }
        return image
    }

    private static func encode(_ image: CGImage, as type: UTType, limit: Int) -> Data? {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil)
        else { return nil }
        // Add only the raster. Copying the source could also copy EXIF, GPS and comments.
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination), output.length <= limit else { return nil }
        return Data(referencing: output)
    }
}
