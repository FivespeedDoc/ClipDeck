import Foundation

enum ClipKind: String, Codable, CaseIterable {
    case text, link, image, color

    // Search stays bilingual even after a change to the Mac's preferred language.
    var searchTerms: String {
        switch self {
        case .text: return "text 文本 文字"
        case .link: return "link 链接 連結"
        case .image: return "image 图片 圖片"
        case .color: return "color 颜色 顏色"
        }
    }

    var title: String {
        switch self {
        case .text: return L("文本", "Text")
        case .link: return L("链接", "Link")
        case .image: return L("图片", "Image")
        case .color: return L("颜色", "Color")
        }
    }
}

struct Pinboard: Codable, Hashable, Identifiable {
    var id = UUID()
    let name: String
    let color: Int
}

struct Clip: Codable, Identifiable, Equatable {
    var id = UUID()
    var createdAt = Date()
    var kind: ClipKind
    var text: String
    var image: Data?
    var rtf: Data?
    var source: String
    var bundleID: String
    var pinned = false
    var board: Pinboard?
    var title: String?

    init(kind: ClipKind, text: String, image: Data? = nil, source: String, bundleID: String) {
        self.kind = kind
        self.text = text
        self.image = image
        self.source = source
        self.bundleID = bundleID
    }

    var byteCount: Int { text.utf8.count + (image?.count ?? 0) + (rtf?.count ?? 0) }
    func sameValue(as other: Self) -> Bool {
        kind == other.kind && text.utf8.elementsEqual(other.text.utf8) && image == other.image && rtf == other.rtf
    }
}

enum Scope: String, CaseIterable {
    case all, pins, text, link, image, color

    var title: String {
        switch self {
        case .all: return L("全部", "All")
        case .pins: return L("已固定", "Pinned")
        case .text: return ClipKind.text.title
        case .link: return ClipKind.link.title
        case .image: return ClipKind.image.title
        case .color: return ClipKind.color.title
        }
    }

    func includes(_ item: Clip) -> Bool {
        switch self {
        case .all: return true
        case .pins: return item.pinned
        default: return rawValue == item.kind.rawValue
        }
    }
}

struct History {
    private(set) var items: [Clip] = []
    static let budget = 48 * 1024 * 1024
    static let pinLimit = 20

    mutating func restore(_ values: [Clip], limit: Int, hours: Int, now: Date = Date()) {
        items = values
        trim(limit: limit, hours: hours, now: now)
    }

    @discardableResult
    mutating func trim(limit: Int, hours: Int, now: Date = Date()) -> Bool {
        let count = items.count
        let cutoff = now.addingTimeInterval(-Double(hours) * 3600)
        var slots = limit
        var available = Self.budget
        for item in items where item.pinned {
            slots -= 1
            available -= item.byteCount
        }
        items.removeAll { item in
            if item.pinned { return false }
            guard item.createdAt > cutoff, slots > 0, item.byteCount <= available else { return true }
            slots -= 1
            available -= item.byteCount
            return false
        }
        return count != items.count
    }

    mutating func add(_ clip: Clip, limit: Int, hours: Int, chronological: Bool = false) {
        var next = clip
        if let index = items.firstIndex(where: { $0.sameValue(as: clip) }) {
            if chronological && items[index].createdAt > clip.createdAt { return }
            let old = items.remove(at: index)
            next.id = old.id
            next.pinned = old.pinned
            next.board = old.board
            next.title = old.title
        }
        // Decoding a screenshot can finish after a subsequent text copy.
        let position = chronological ? (items.firstIndex { $0.createdAt <= next.createdAt } ?? items.count) : 0
        items.insert(next, at:position)
        trim(limit: limit, hours: hours)
    }

    mutating func togglePin(_ id: UUID) -> Bool {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return false }
        if !items[i].pinned {
            let pins = items.filter(\.pinned)
            guard pins.count < Self.pinLimit,
                  pins.reduce(items[i].byteCount, { $0 + $1.byteCount }) <= Self.budget / 2 else { return false }
        }
        items[i].pinned.toggle()
        if !items[i].pinned { items[i].board = nil }
        return true
    }

    mutating func assign(_ id: UUID, to board: Pinboard?) -> Bool {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return false }
        guard items[i].pinned || togglePin(id) else { return false }
        items[i].board = board
        return true
    }

    mutating func rename(_ id: UUID, to title: String) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].title = title.isEmpty ? nil : title
    }

    mutating func edit(_ id: UUID, text: String, kind: ClipKind) -> Bool {
        guard let i = items.firstIndex(where: { $0.id == id }), items[i].image == nil,
              !items.contains(where: { $0.id != id && $0.text == text && $0.image == nil }) else { return false }
        let pins = items.filter { $0.pinned && $0.id != id }
        guard !items[i].pinned || pins.reduce(text.utf8.count, { $0 + $1.byteCount }) <= Self.budget / 2 else { return false }
        var item = items.remove(at: i)
        item.rtf = nil
        item.text = text
        item.kind = kind
        item.createdAt = Date()
        items.insert(item,at: 0)
        return true
    }

    mutating func remove(_ id: UUID) { items.removeAll { $0.id == id } }
    mutating func clear(includingPinned: Bool) { items.removeAll { includingPinned || !$0.pinned } }

    func search(_ query: String, scope: Scope) -> [Clip] {
        if query.isEmpty && scope == .all { return items }
        let tokens = query.prefix(256).split(whereSeparator: \.isWhitespace).map(String.init)
        if tokens.isEmpty { return scope == .all ? items : items.filter(scope.includes) }

        // Common source names and kind labels recur across hundreds of items.
        // Cache only during this search, and never retain item text in an index.
        var metadata = [String: [Int: Bool]]()
        func matches(_ field: String, _ index: Int) -> Bool {
            if let hit = metadata[field]?[index] { return hit }
            let hit = field.localizedCaseInsensitiveContains(tokens[index])
            metadata[field, default: [:]][index] = hit
            return hit
        }
        return items.filter { item in
            guard scope.includes(item) else { return false }
            let display = item.displaySource
            return tokens.indices.allSatisfy { i in
                matches(display, i) ||
                (display != item.source && matches(item.source, i)) ||
                matches(item.kind.searchTerms, i) ||
                item.title?.localizedCaseInsensitiveContains(tokens[i]) == true ||
                item.board.map { matches($0.name, i) } == true ||
                item.text.localizedCaseInsensitiveContains(tokens[i])
            }
        }
    }
}
