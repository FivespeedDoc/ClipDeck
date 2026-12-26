import AppKit

/// Store only locally regenerated styling. A second representation is never a
/// source of undisclosed text, embedded objects, link destinations or metadata.
@MainActor enum RichText {
    nonisolated static let limit = 512 * 1024

    private static func decodeRTF(_ data: Data) -> NSAttributedString? {
        guard data.count <= limit, data.starts(with: #"{\rtf"#.utf8), !data.contains(0) else { return nil }
        let raw = String(decoding:data,as:UTF8.self).lowercased()
        // Reject objects, embedded files and external references before parsing.
        guard !["\\object","\\objdata","\\pict","\\attachment","\\filetbl","\\nextgraphic",
                "\\bin","includepicture","includetext","\\datastore"].contains(where:raw.contains)
        else { return nil }
        return NSAttributedString(rtf:data,documentAttributes:nil)
    }

    static func read(_ item: NSPasteboardItem, matching text: String?) -> NSAttributedString? {
        for type in [NSPasteboard.PasteboardType.rtf, .html] where item.types.contains(type) {
            guard let data = item.data(forType:type), data.count <= limit,
                  let rich = type == .rtf ? decodeRTF(data) : LocalHTML.attributed(data),
                  !rich.string.contains("\u{fffc}"), !rich.string.utf8.contains(0),
                  rich.string.utf8.count <= 256 * 1024 else { continue }
            if let text, !rich.string.utf8.elementsEqual(text.utf8) { continue }
            return rich
        }
        return nil
    }

    static func sanitized(_ rich: NSAttributedString) -> Data? {
        let range = NSRange(location:0,length:rich.length)
        guard range.length > 0 else { return nil }
        let safe = NSMutableAttributedString(string:rich.string)
        var runs = 0
        rich.enumerateAttributes(in:range) { source, span, stop in
            runs += 1
            if runs > 4096 { stop.pointee = true; return }
            var attrs: [NSAttributedString.Key:Any] = [:]
            if let font = source[.font] as? NSFont, font.pointSize.isFinite, (6...144).contains(font.pointSize) {
                if font.fontName.hasPrefix(".") {
                    // Private system font names are not portable when exported as RTF.
                    let traits = font.fontDescriptor.symbolicTraits.intersection([.bold,.italic])
                    let base = NSFontDescriptor(name:"Helvetica",size:font.pointSize)
                    attrs[.font] = NSFont(descriptor:base.withSymbolicTraits(traits),size:font.pointSize)
                } else { attrs[.font] = font }
            }
            for key in [NSAttributedString.Key.foregroundColor,.backgroundColor] {
                if let color = (source[key] as? NSColor)?.usingColorSpace(.sRGB) {
                    attrs[key] = color.withAlphaComponent(1)
                }
            }
            for key in [NSAttributedString.Key.underlineStyle,.strikethroughStyle] {
                if let value = source[key] as? NSNumber, value.intValue != 0 {
                    attrs[key] = NSUnderlineStyle.single.rawValue
                }
            }
            safe.setAttributes(attrs,range:span)
        }
        guard runs <= 4096,
              let rtf = safe.rtf(from:range,documentAttributes:[.documentType:NSAttributedString.DocumentType.rtf]),
              rtf.count <= limit,
              let decoded = NSAttributedString(rtf:rtf,documentAttributes:nil),
              decoded.string.utf8.elementsEqual(rich.string.utf8) else { return nil }
        return rtf
    }
}
