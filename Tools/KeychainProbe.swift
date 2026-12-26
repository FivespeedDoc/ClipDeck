import AppKit
import Security

/// Run only as the separately bundled diagnostic app. Report no credentials or IDs.
@main enum KeychainProbe {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 350, height: 126),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "KeychainProbe"
        let label = NSTextField(wrappingLabelWithString: "添加 …\n读取 …\n删除 …")
        label.font = .monospacedSystemFont(ofSize: 16, weight: .medium)
        label.frame = NSRect(x: 24, y: 12, width: 304, height: 90)
        window.contentView?.addSubview(label)
        window.center()
        window.makeKeyAndOrderFront(nil)
        app.activate()
        DispatchQueue.global(qos: .userInitiated).async {
            run { text in DispatchQueue.main.async { label.stringValue = text } }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { app.terminate(nil) }
        withExtendedLifetime(window) { app.run() }
    }

    private static func status(_ operation: () throws -> OSStatus) -> OSStatus {
        do { return try operation() }
        catch let failure as KeychainPasswordStore.Failure { return failure.status }
        catch { return errSecInternalError }
    }

    private static func run(_ report: (String) -> Void) {
        guard let appID = Bundle.main.bundleIdentifier, appID == "org.example.ClipDeckKeychainProbe" else {
            report("添加 \(errSecParam)\n读取 跳过\n删除 跳过")
            return
        }
        let store = KeychainPasswordStore()
        let id = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let password = UUID().uuidString
        let add = status {
            try store.insert(password, for: id)
            return errSecSuccess
        }
        guard add == errSecSuccess else {
            report("添加 \(add)\n读取 跳过\n删除 跳过")
            return
        }
        report("添加 \(add)\n读取 …\n删除 …")
        let read = status {
            guard let saved = try store.load(for: id) else { return errSecItemNotFound }
            return saved.utf8.elementsEqual(password.utf8) ? errSecSuccess : errSecDecode
        }
        report("添加 \(add)\n读取 \(read)\n删除 …")
        let delete = status {
            try store.remove(for: id)
            return try store.load(for: id) == nil ? errSecSuccess : errSecDuplicateItem
        }
        var result = "添加 \(add)\n读取 \(read)\n删除 \(delete)"
        if delete != errSecSuccess {
            // Even if an optional search attribute failed, clean up only this
            // run's successful insert under the probe's own service.
            let query: [CFString: Any] = [
                kSecClass: kSecClassGenericPassword, kSecAttrAccount: id,
                kSecAttrService: appID + ".vault-password"
            ]
            result += "  清理 \(SecItemDelete(query as CFDictionary))"
        }
        report(result)
    }
}
