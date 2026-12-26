import AppKit
import ImageIO
import UniformTypeIdentifiers

func runImageCodecTests() {
    typealias Format = NSPasteboard.PasteboardType
    precondition(Set(ImageCodec.formats).count == ImageCodec.formats.count)
    precondition(ImageCodec.formats.first == .png)
    precondition(ImageCodec.inputLimit(for: .png) == 32 * 1024 * 1024)
    precondition(ImageCodec.inputLimit(for: .tiff) == 96 * 1024 * 1024)
    precondition(ImageCodec.inputLimit(for: Format("NeXT TIFF v4.0 pasteboard type")) == ImageCodec.inputLimit(for: .tiff))

    let aliases: [(UTType, String)] = [
        (.png, "image/png"), (.jpeg, "public.jpg"), (.tiff, "NeXT TIFF v4.0 pasteboard type"),
        (.bmp, "image/bmp"), (.gif, "image/gif")
    ]
    for (type, alias) in aliases {
        let input = rasterFixture(type)!
        for name in [type.identifier, alias] {
            let format = Format(name)
            precondition(ImageCodec.formats.contains(format) && !ImageCodec.isAnimated(input, type: format))
            let png = ImageCodec.decode(input, type: format)!
            precondition(png.size == "8 × 4")
            checkRaster(png.data, type: .png)
        }
        precondition(ImageCodec.decode(input, type: .string) == nil)
        precondition(ImageCodec.decode(input, type: type == .png ? .tiff : .png) == nil)
        precondition(ImageCodec.decode(input.prefix(8), type: Format(type.identifier)) == nil)
    }

    // Test real frame counts, including APNG advertised as an ordinary PNG.
    for type in [UTType.gif, .png, .tiff] {
        let input = rasterFixture(type, frames: 2)!
        let format = Format(type.identifier)
        precondition(ImageCodec.isAnimated(input, type: format))
        precondition(ImageCodec.decode(input, type: format) == nil)
    }
    // ImageIO reads WebP but doesn't create it. These 3 × 2 lossless samples
    // contain one red frame and two alternating red and blue frames, respectively.
    let webP = Data(base64Encoded: "UklGRhwAAABXRUJQVlA4TA8AAAAvAkAAAAcQ/Y/+ByKi/wEA")!
    let animated = Data(base64Encoded:
        "UklGRoQAAABXRUJQVlA4WAoAAAACAAAAAgAAAQAAQU5JTQYAAAD/////AABBTk1GKAAAAAAAAAAAAAIAAAEAAGQAAABWUDhM" +
        "DwAAAC8CQAAABxD9j/4HIqL/AQBBTk1GKAAAAAAAAAAAAAIAAAEAAGQAAABWUDhMDwAAAC8CQAAABxDR//4HIqL/AQA=")!
    for name in [UTType.webP.identifier, "image/webp", "public.webp"] {
        let format = Format(name)
        precondition(ImageCodec.decode(webP, type: format)?.size == "3 × 2")
        precondition(ImageCodec.isAnimated(animated, type: format))
        precondition(ImageCodec.decode(animated, type: format) == nil)
    }

    let png = ImageCodec.decode(rasterFixture(.png)!, type: .png)!.data
    let tiff = ImageCodec.tiff(png)!
    checkRaster(tiff, type: .tiff)
    for data in [png, tiff, ImageCodec.decode(tiff, type: .tiff)!.data] {
        let samples = pixels(data)
        precondition(samples.first == 128 && samples[3] == 128)
        precondition(samples[samples.count - 2] == 255 && samples.last == 255)
    }
    precondition(ImageCodec.tiff(tiff) == nil)
    precondition(ImageCodec.tiff(rasterFixture(.png, frames: 2)!) == nil)
    for orientation in 1...8 {
        let input = rasterFixture(.tiff, orientation: orientation)!
        let result = ImageCodec.decode(input, type: .tiff)!
        precondition(result.size == (orientation > 4 ? "4 × 8" : "8 × 4"))
        let samples = pixels(result.data)
        precondition(samples[3] == ([1, 4, 5, 6].contains(orientation) ? 128 : 255))
    }

    // Some headless environments lack a usable HEVC encoder.
    if let heic = rasterFixture(.heic, width: 64, height: 64) {
        for name in [UTType.heic.identifier, UTType.heif.identifier, "image/heic", "image/heif"] {
            precondition(ImageCodec.decode(heic, type: Format(name))?.size == "64 × 64")
        }
    } else {
        print("Image codec: system HEIC encoder unavailable, skipped HEIC round trip.")
    }
}

private func rasterFixture(_ type: UTType, width: Int = 8, height: Int = 4,
                           frames: Int = 1, orientation: Int = 1) -> Data? {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let data = NSMutableData()
    guard let writer = CGImageDestinationCreateWithData(data, type.identifier as CFString, frames, nil) else { return nil }
    let properties: [CFString: Any] = [
        kCGImagePropertyOrientation: orientation,
        kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFArtist: "InlineArtist"],
        kCGImagePropertyExifDictionary: [kCGImagePropertyExifLensModel: "InlineLens"],
        kCGImagePropertyPNGDictionary: [kCGImagePropertyPNGComment: "InlineComment"],
        kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 42, kCGImagePropertyGPSLatitudeRef: "N"]
    ]
    for frame in 0..<frames {
        context.setFillColor(red: 1, green: CGFloat(frame), blue: 0, alpha: 0.5)
        context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
        context.fill(CGRect(x: width / 2, y: 0, width: width / 2, height: height))
        CGImageDestinationAddImage(writer, context.makeImage()!, properties as CFDictionary)
    }
    guard CGImageDestinationFinalize(writer) else { return nil }
    return data as Data
}

private func checkRaster(_ data: Data, type: UTType) {
    let source = CGImageSourceCreateWithData(data as CFData, nil)!
    precondition(CGImageSourceGetType(source) as String? == type.identifier)
    precondition(CGImageSourceGetCount(source) == 1)
    let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)! as! [CFString: Any]
    // ImageIO synthesizes an EXIF dictionary with dimensions and color space.
    let exif = info[kCGImagePropertyExifDictionary] as? [CFString: Any]
    precondition(info[kCGImagePropertyGPSDictionary] == nil && exif?[kCGImagePropertyExifLensModel] == nil)
    precondition(data.range(of: Data("InlineArtist".utf8)) == nil)
    precondition(data.range(of: Data("InlineComment".utf8)) == nil)
}

private func pixels(_ data: Data) -> [UInt8] {
    let source = CGImageSourceCreateWithData(data as CFData, nil)!
    let image = CGImageSourceCreateImageAtIndex(source, 0, nil)!
    let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                            bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return Array(UnsafeBufferPointer(start: context.data!.assumingMemoryBound(to: UInt8.self),
                                     count: image.width * image.height * 4))
}
