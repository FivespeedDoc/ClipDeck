import Foundation

@MainActor func runLocalizationTests() throws {
    for (preferences, expected) in [(["en-GB"], "en"), (["zh-CN"], "zh-Hans"),
                                     (["zh-Hant-HK", "en"], "zh-Hant"), (["zh-TW"], "zh-Hant"),
                                     (["de-DE", "zh-Hans", "en"], "zh-Hans"), (["fr"], "en")] {
        precondition(UIStrings.language(for: preferences) == expected)
    }
    let localized = ["en":"Settings", "zh-Hans":"设置", "zh-Hant":"設定"]
    precondition(L("设置", "Settings") == localized[UIStrings.language])
    let menuName = Bundle.main.localizedString(forKey:"从 ClipDeck 插入",value:nil,table:"ServicesMenu")
    let menuNames = ["en":"Insert from ClipDeck","zh-Hans":"从 ClipDeck 插入","zh-Hant":"從 ClipDeck 插入"]
    precondition(menuName == menuNames[UIStrings.language])
    let name = "设置"
    precondition(L("\(name)", "\(name)") == name)
    let none = try JSONDecoder().decode(Shortcut.self, from:Data("\"停用\"".utf8))
    let saved = try JSONEncoder().encode(none)
    precondition(none == .none && String(decoding:saved,as:UTF8.self) == "\"停用\"")
    precondition(none.title == (UIStrings.isChinese ? "停用" : "Off"))
    precondition(Shortcut(code:49,flags:Shortcut.paste.flags).title == ("⇧⌘" + L("空格", "Space")))
    let deck = Deck(capture:nil,vault:nil,defaults:nil)
    precondition(deck.actionLabel == L("复制", "Copy"))
    let item = Clip(kind:.text, text:"用户内容", source:"通用剪贴板", bundleID:"")
    var history = History()
    history.add(item,limit:50,hours:24)
    precondition(history.search(item.displaySource,scope:.all) == [item])
    precondition(history.search("text",scope:.text) == [item])
    precondition(history.items.first?.source == "通用剪贴板")
    for kind in ClipKind.allCases {
        let value = Clip(kind:kind,text:"Example",source:"设置",bundleID:"app.test")
        precondition(value.displaySource == "设置")
        precondition(kind.searchTerms.contains(kind.title.lowercased()))
        for scope in [Scope.text,.image,.color,.link] {
            precondition(scope.includes(value) == (scope.title == kind.title))
        }
    }
    try testLanguageSwitching()
    print("PASS localization, filtering, live switching and shortcut compatibility ·", UIStrings.language)
}

@MainActor private func testLanguageSwitching() throws {
    let systemLanguage = UIStrings.language
    let suite = "local.clipdeck.test.language.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName:suite)!
    defer { defaults.removePersistentDomain(forName:suite); UIStrings.use(.system) }
    let deck = Deck(capture:nil,vault:nil,defaults:defaults)
    precondition(deck.prefs.language == .system)
    deck.activate()
    deck.open(target:nil)
    deck.change(\.enhanced,true)
    deck.change(\.shortcut,.ctrl)
    let item = Clip(kind:.text,text:"原文 · 用户内容",source:"设置",bundleID:"app.example")
    deck.record(item)
    deck.query = "用户"
    deck.go(.settings)
    deck.notice = "old language"
    var tooltip = ""
    deck.updateIcon = { tooltip = L("设置", "Settings") }
    let choices: [(InterfaceLanguage,String,String)] = [(.simplified,"设置","跟随系统"),
        (.traditional,"設定","跟隨系統"),(.english,"Settings","Follow System")]
    for (choice,label,systemTitle) in choices {
        deck.setLanguage(choice)
        precondition(deck.prefs.language == choice && UIStrings.language == choice.rawValue)
        precondition(InterfaceLanguage.system.title == systemTitle && label == tooltip && deck.notice.isEmpty)
        precondition(deck.chosen == item && deck.query == "用户" && deck.history.items == [item])
        precondition(deck.page == .settings && deck.visible && deck.prefs.enhancedEnabled)
        precondition(UIStrings.locale.language.languageCode?.identifier == (choice == .english ? "en" : "zh"))
        precondition(deck.prefs.shortcut == .ctrl && deck.prefs.handoff)
        let reopened = Deck(capture:nil,vault:nil,defaults:defaults)
        precondition(reopened.prefs.language == choice && L("设置", "Settings") == label)
    }
    deck.setLanguage(.system)
    precondition(UIStrings.language == systemLanguage && deck.prefs.languageID == nil)
    precondition(defaults.persistentDomain(forName:suite)?["AppleLanguages"] == nil)
    var future = deck.prefs
    future.languageID = "future-language"
    defaults.set(try JSONEncoder().encode(future),forKey:"preferences")
    let recovered = Deck(capture:nil,vault:nil,defaults:defaults)
    precondition(recovered.prefs.language == .system && recovered.prefs.shortcut == .ctrl)
}
