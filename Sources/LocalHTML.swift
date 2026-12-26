import AppKit
import libxml2

/// Parse bytes only. No browser, base URL, DTD loading, or resource fetching.
@MainActor
enum LocalHTML {
    static func attributed(_ data: Data) -> NSAttributedString? {
        guard !data.isEmpty, data.count <= 512 * 1024, !data.contains(0),
              String(data: data, encoding: .utf8) != nil else { return nil }
        let flags = HTML_PARSE_NONET.rawValue | HTML_PARSE_NODEFDTD.rawValue |
            HTML_PARSE_NOERROR.rawValue | HTML_PARSE_NOWARNING.rawValue | HTML_PARSE_IGNORE_ENC.rawValue
        guard let document = data.withUnsafeBytes({ bytes in
            htmlReadMemory(bytes.bindMemory(to: CChar.self).baseAddress, Int32(bytes.count), nil, "UTF-8", Int32(flags))
        }) else { return nil }
        defer { xmlFreeDoc(document) }
        guard let root = xmlDocGetRootElement(document) else { return nil }
        var reader = Reader()
        guard reader.visit(root, style: Style(), depth: 0), reader.output.length > 0 else { return nil }
        return reader.output
    }

    private struct Style {
        var traits: NSFontDescriptor.SymbolicTraits = []
        var underline = false
        var preformatted = false

        mutating func apply(_ tag: String, css: String) -> Bool {
            switch tag {
            case "strong", "b", "h1", "h2", "h3", "h4", "h5", "h6": traits.insert(.bold)
            case "em", "i": traits.insert(.italic)
            case "u", "ins": underline = true
            case "pre": preformatted = true
            default: break
            }
            for declaration in css.lowercased().split(separator: ";") {
                let parts = declaration.split(separator: ":", maxSplits: 1)
                guard parts.count == 2 else { continue }
                let key = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
                let value = parts[1].split(separator: "!").first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                switch key {
                case "display" where value == "none", "visibility" where ["hidden","collapse"].contains(value),
                     "content-visibility" where value == "hidden", "opacity" where Double(value) == 0:
                    return false
                case "font-weight":
                    if value == "bold" || (Int(value) ?? 0) >= 600 { traits.insert(.bold) }
                    else if value == "normal" || value == "400" { traits.remove(.bold) }
                case "font-style":
                    if value == "italic" || value == "oblique" { traits.insert(.italic) }
                    else if value == "normal" { traits.remove(.italic) }
                case "text-decoration", "text-decoration-line": underline = value.contains("underline")
                case "white-space": preformatted = value == "pre" || value == "pre-wrap"
                default: break
                }
            }
            return true
        }

        var attributes: [NSAttributedString.Key: Any] {
            let base = NSFont.systemFont(ofSize: 14)
            let font = NSFont(descriptor: base.fontDescriptor.withSymbolicTraits(traits), size: base.pointSize) ?? base
            var result: [NSAttributedString.Key: Any] = [.font: font]
            if underline { result[.underlineStyle] = NSUnderlineStyle.single.rawValue }
            return result
        }
    }

    private struct Reader {
        static let ignored: Set<String> = [
            "head", "title", "script", "style", "template", "noscript", "iframe", "frame", "object", "embed",
            "img", "svg", "math", "canvas", "audio", "video", "input", "textarea", "select", "button"
        ]
        static let blocks: Set<String> = [
            "p", "div", "section", "main", "article", "aside", "header", "footer", "blockquote", "pre",
            "h1", "h2", "h3", "h4", "h5", "h6", "li", "ul", "ol", "tr", "hr", "dl", "dt", "dd"
        ]
        let output = NSMutableAttributedString()
        var remaining = 256 * 1024
        var nodes = 16_384
        var pending = ""
        var startOfLine = true

        mutating func visit(_ node: xmlNodePtr, style: Style, depth: Int) -> Bool {
            guard nodes > 0, depth <= 64 else { return false }
            nodes -= 1
            if node.pointee.type == XML_TEXT_NODE, let content = node.pointee.content {
                return append(String(cString: content), style: style)
            }
            guard node.pointee.type == XML_ELEMENT_NODE, let name = node.pointee.name else { return true }
            let tag = String(cString: name).lowercased()
            guard !Self.ignored.contains(tag), xmlHasProp(node, "hidden") == nil else { return true }
            func property(_ key: String) -> String {
                guard let value = xmlGetProp(node, key) else { return "" }
                defer { xmlFree(value) }
                return String(cString: value)
            }
            var local = style
            guard property("aria-hidden").lowercased() != "true", local.apply(tag, css: property("style")) else { return true }
            if tag == "br" {
                pending = ""
                return emit("\n", style: local)
            }
            let block = Self.blocks.contains(tag)
            if block && !startOfLine { pending = "\n" }
            var child = node.pointee.children
            while let current = child {
                guard visit(current, style: local, depth: depth + 1) else { return false }
                child = current.pointee.next
            }
            if block && !startOfLine { pending = "\n" }
            else if ["th", "td"].contains(tag) && !startOfLine { pending = "\t" }
            return true
        }

        // Delay block separators until another visible run so only explicit breaks can end a clip.
        mutating func append(_ text: String, style: Style) -> Bool {
            if style.preformatted {
                let run = pending + text
                pending = ""
                return emit(run, style: style)
            }
            var run = ""
            for scalar in text.unicodeScalars {
                switch scalar.value {
                case 9, 10, 12, 13, 32:
                    if (!startOfLine || !run.isEmpty) && pending.isEmpty { pending = " " }
                default:
                    if !pending.isEmpty { run += pending; pending = "" }
                    run.unicodeScalars.append(scalar)
                }
            }
            return emit(run, style: style)
        }

        mutating func emit(_ run: String, style: Style) -> Bool {
            guard !run.isEmpty else { return true }
            remaining -= run.utf8.count
            guard remaining >= 0 else { return false }
            output.append(NSAttributedString(string: run, attributes: style.attributes))
            startOfLine = run.hasSuffix("\n")
            return true
        }
    }
}
