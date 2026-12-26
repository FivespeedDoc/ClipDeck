import Foundation
import os

enum InterfaceLanguage: String, CaseIterable {
    case system, simplified = "zh-Hans", traditional = "zh-Hant", english = "en"

    // Language names stay recognizable even after an accidental switch.
    var title: String {
        switch self {
        case .system: return L("跟随系统", "Follow System")
        case .simplified: return "简体中文"
        case .traditional: return "繁體中文"
        case .english: return "English"
        }
    }
}

enum UIStrings {
    static let supported = ["en", "zh-Hans", "zh-Hant"]

    static func language(for preferences: [String]) -> String {
        Bundle.preferredLocalizations(from: supported, forPreferences: preferences).first ?? "en"
    }

    // Vault errors can be read on a background queue. Swap a single immutable
    // snapshot without changing AppleLanguages or any system-wide preference.
    private struct Configuration: Equatable {
        let language: String
        let locale: Locale

        init(_ choice: InterfaceLanguage) {
            language = choice == .system ? UIStrings.language(for: Locale.preferredLanguages) : choice.rawValue
            locale = Locale(identifier: language + (Locale.current.region.map { "_\($0.identifier)" } ?? ""))
        }
    }
    private static let configuration = OSAllocatedUnfairLock(initialState: Configuration(.system))
    private static let traditional = Bundle.main.url(forResource: "zh-Hant", withExtension: "lproj").flatMap(Bundle.init(url:))

    @discardableResult static func use(_ choice: InterfaceLanguage) -> Bool {
        let next = Configuration(choice)
        return configuration.withLock { current in
            guard current != next else { return false }
            current = next
            return true
        }
    }

    static var language: String { configuration.withLock { $0.language } }
    static var isChinese: Bool { language.hasPrefix("zh") }
    static var locale: Locale { configuration.withLock { $0.locale } }
    static let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.8.2"

    static func literal(_ text: String) -> String {
        guard language == "zh-Hant", !text.isEmpty else { return text }
        return traditional?.localizedString(forKey: text, value: text, table: "Traditional") ?? text
    }
}

// Localize only UI literals. Interpolated app names, board names and other
// user data are appended verbatim, even when they match a translation key.
struct ChineseUI: ExpressibleByStringInterpolation {
    let value: String
    init(stringLiteral value: String) { self.value = UIStrings.literal(value) }
    init(stringInterpolation: StringInterpolation) { value = stringInterpolation.value }

    struct StringInterpolation: StringInterpolationProtocol {
        var value = ""
        init(literalCapacity: Int, interpolationCount: Int) { value.reserveCapacity(literalCapacity) }
        mutating func appendLiteral(_ literal: String) { value += UIStrings.literal(literal) }
        mutating func appendInterpolation<T>(_ item: T) { value += String(describing: item) }
    }
}

func L(_ chinese: @autoclosure () -> ChineseUI, _ english: @autoclosure () -> String) -> String {
    UIStrings.isChinese ? chinese().value : english()
}
