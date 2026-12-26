import AppKit
import Carbon.HIToolbox

struct Shortcut: Hashable, Codable {
    let code: UInt32
    let flags: UInt32

    static let standard = Shortcut(code:9,flags:UInt32(controlKey | shiftKey))
    static let alt = Shortcut(code:9,flags:UInt32(controlKey | optionKey))
    static let paste = Shortcut(code:9,flags:UInt32(shiftKey | cmdKey))
    static let ctrl = Shortcut(code:9,flags:UInt32(controlKey | cmdKey))
    static let extra = Shortcut(code:9,flags:UInt32(controlKey | shiftKey | cmdKey))
    static let none = Shortcut(code:.max,flags:0)
    static let presets: [Shortcut] = [.paste,.standard,.alt,.ctrl,.extra,.none]
    static let modifiers: [(NSEvent.ModifierFlags,Int,String)] = [
        (.control,controlKey,"⌃"),(.option,optionKey,"⌥"),(.shift,shiftKey,"⇧"),(.command,cmdKey,"⌘")
    ]
    static let mask = UInt32(controlKey | shiftKey | optionKey | cmdKey)
    static let keys: [UInt32:String] = [
        0:"A",1:"S",2:"D",3:"F",4:"H",5:"G",6:"Z",7:"X",8:"C",9:"V",11:"B",
        12:"Q",13:"W",14:"E",15:"R",16:"Y",17:"T",18:"1",19:"2",20:"3",21:"4",22:"6",
        23:"5",24:"=",25:"9",26:"7",27:"-",28:"8",29:"0",30:"]",31:"O",32:"U",33:"[",
        34:"I",35:"P",36:"↩",37:"L",38:"J",39:"'",40:"K",41:";",42:"\\",43:",",44:"/",
        45:"N",46:"M",47:".",48:"⇥",49:"空格",50:"`",51:"⌫",65:"小数点",67:"小键盘 *",
        69:"小键盘 +",75:"小键盘 /",76:"小键盘 ↩",78:"小键盘 -",81:"小键盘 =",
        82:"小键盘 0",83:"小键盘 1",84:"小键盘 2",85:"小键盘 3",86:"小键盘 4",87:"小键盘 5",
        88:"小键盘 6",89:"小键盘 7",91:"小键盘 8",92:"小键盘 9",115:"Home",116:"PgUp",
        117:"⌦",119:"End",121:"PgDn",123:"←",124:"→",125:"↓",126:"↑",
        122:"F1",120:"F2",99:"F3",118:"F4",96:"F5",97:"F6",98:"F7",100:"F8",101:"F9",
        109:"F10",103:"F11",111:"F12",105:"F13",107:"F14",113:"F15",106:"F16",64:"F17",79:"F18",80:"F19",90:"F20"
    ]

    init(code: UInt32, flags: UInt32) { self.code = code; self.flags = flags }
    init(event: NSEvent) {
        let flags = Self.modifiers.reduce(UInt32(0)) { result,pair in
            event.modifierFlags.contains(pair.0) ? result | UInt32(pair.1) : result
        }
        self.init(code: UInt32(event.keyCode), flags: flags)
    }

    var rawValue: String {
        if self == .none { return "停用" }
        return Self.modifiers.filter { flags & UInt32($0.1) != 0 }.map { $0.2 }.joined() + (Self.keys[code] ?? "?")
    }

    // rawValue is part of the saved preset format. Only localize the label.
    var title: String {
        if self == .none { return L("停用", "Off") }
        let prefix = Self.modifiers.filter { flags & UInt32($0.1) != 0 }.map { $0.2 }.joined()
        switch code {
        case 49: return prefix + L("空格", "Space")
        case 65: return prefix + L("小数点", "Decimal")
        default:
            guard let key = Self.keys[code], key.hasPrefix("小键盘 ") else { return rawValue }
            return prefix + L("小键盘 ", "Keypad ") + key.dropFirst(4)
        }
    }

    var invalidReason: String? {
        if self == .none { return nil }
        guard let name = Self.keys[code], flags & ~Self.mask == 0 else { return L("请换一个键。", "Choose a different key.") }
        let function = name.hasPrefix("F") && Int(name.dropFirst()) != nil
        guard function || flags & UInt32(cmdKey | controlKey | optionKey) != 0 else {
            return L("请按住 ⌘、⌃ 或 ⌥，或单按 F1–F20。", "Hold ⌘, ⌃ or ⌥, or use F1–F20 alone.")
        }
        if flags == UInt32(cmdKey) && [0,6,7,8,9,12,13,4,46,48,49].contains(code) {
            return L("常用快捷键，请再加一个修饰键。", "Common shortcut. Add another modifier.")
        }
        return nil
    }

    func conflictsWithSystem() -> Bool {
        guard self != .none else { return false }
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr,
              let entries = list?.takeRetainedValue() as? [[String:Any]] else { return false }
        return entries.contains { entry in
            guard entry[kHISymbolicHotKeyEnabled] as? Bool == true,
                  let key = entry[kHISymbolicHotKeyCode] as? NSNumber,
                  let mods = entry[kHISymbolicHotKeyModifiers] as? NSNumber else { return false }
            return key.uint32Value == code && mods.uint32Value & Self.mask == flags
        }
    }

    // Preserve the v1 string representation of presets and migrate in place.
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let label = try? container.decode(String.self),
           let preset = Self.presets.first(where:{ $0.rawValue == label }) {
            self = preset
        } else if let values = try? container.decode([UInt32].self), values.count == 2 {
            let restored = Shortcut(code:values[0],flags:values[1])
            self = restored.invalidReason == nil ? restored : .paste
        } else { self = .paste }
    }
    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        if Self.presets.contains(self) { try container.encode(rawValue) }
        else { try container.encode([code,flags]) }
    }
}

// Register on the Carbon dispatcher, receive only this app's hotkey events.
// No keyboard event tap, no Input Monitoring, no access to typed text.
final class ShortcutBinding {
    private var token: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var generation: UInt32 = 0
    private static let signature: UInt32 = 0x43444b31
    private(set) var current = Shortcut.none
    private(set) var failure: String?
    private var lastPress: TimeInterval?
    var action: (() -> Void)?

    init() {
        var kinds = [kEventHotKeyPressed,kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard),eventKind: UInt32($0))
        }
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, pointer in
            guard let event, let pointer else { return OSStatus(eventNotHandledErr) }
            let binding = Unmanaged<ShortcutBinding>.fromOpaque(pointer).takeUnretainedValue()
            var id = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                    nil, MemoryLayout.size(ofValue: id), nil, &id) == noErr,
                  id.signature == ShortcutBinding.signature, id.id == binding.generation, binding.token != nil
            else { return OSStatus(eventNotHandledErr) }
            if GetEventKind(event) == UInt32(kEventHotKeyPressed) {
                let now = ProcessInfo.processInfo.systemUptime
                // A missed release must not disable subsequent invocations.
                let shouldFire = binding.lastPress.map { now - $0 > 1.25 } ?? true
                binding.lastPress = now
                if shouldFire { binding.action?() }
            } else { binding.lastPress = nil }
            return noErr
        }, 2, &kinds, Unmanaged.passUnretained(self).toOpaque(), &handler)
        if status != noErr { failure = L("快捷键初始化失败（\(status)）。", "Shortcut setup failed (\(status)).") }
    }

    #if CLIPDECK_PROBE
    // Exercise the actual Carbon route inside the isolated test process only.
    func checkDelivery() -> Bool {
        guard token != nil else { return false }
        let saved = action
        defer { action = saved; lastPress = nil }
        var count = 0
        action = { count += 1 }
        var id = EventHotKeyID(signature: Self.signature, id: generation)
        for kind in [kEventHotKeyPressed, kEventHotKeyPressed, kEventHotKeyReleased, kEventHotKeyPressed, kEventHotKeyReleased] {
            var ref: EventRef?
            guard CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kind), GetCurrentEventTime(),
                              EventAttributes(kEventAttributeNone), &ref) == noErr, let ref else { return false }
            defer { ReleaseEvent(ref) }
            guard SetEventParameter(ref, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                    MemoryLayout<EventHotKeyID>.size, &id) == noErr,
                  SendEventToEventTarget(ref, GetEventDispatcherTarget()) == noErr else { return false }
        }
        return count == 2
    }
    #endif

    func bind(_ key: Shortcut) -> Bool {
        if let problem = key.invalidReason { failure = problem; return false }
        if key == current { failure = nil; return true }
        var updated: EventHotKeyRef?
        let id = EventHotKeyID(signature: Self.signature, id: generation &+ 1)
        if key != .none {
            guard handler != nil else { failure = L("快捷键不可用，请重启 ClipDeck。", "Shortcuts unavailable. Restart ClipDeck."); return false }
            guard !key.conflictsWithSystem() else { failure = L("\(key.title) 已被 macOS 占用。", "macOS already uses \(key.title)."); return false }
            let status = RegisterEventHotKey(key.code, key.flags, id, GetEventDispatcherTarget(),
                                             OptionBits(kEventHotKeyExclusive), &updated)
            guard status == noErr, updated != nil else {
                failure = status == OSStatus(eventHotKeyExistsErr) ?
                    L("\(key.title) 已被其他应用占用。", "Another app uses \(key.title).") : L("无法使用 \(key.title)（\(status)）。", "Can’t use \(key.title) (\(status)).")
                return false
            }
        }
        if let token { UnregisterEventHotKey(token) }
        token = updated
        generation = id.id
        current = key
        lastPress = nil
        failure = nil
        return true
    }

    deinit {
        if let token { UnregisterEventHotKey(token) }
        if let handler { RemoveEventHandler(handler) }
    }
}
