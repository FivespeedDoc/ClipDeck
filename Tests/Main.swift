import AppKit

@main enum Tests {
    @MainActor static func main() throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        try runLocalizationTests()
        if CommandLine.arguments.contains("--render") {
            try render()
            return
        }
        runImageCodecTests()
        try runLocalImageFileTests()
        print("PASS image formats, animation & size checks, local files")
        try runCaptureTests()
        try runClipboardImageTests()
        print("PASS capture")
        try runDeckTests()
        print("PASS history, filtering, lifecycle and encrypted controller")
        runPanelTests()
        print("PASS panel navigation, selection and shortcut conflicts")
        runPasteTests()
        print("PASS ordinary copies and isolated service requests for text, RTF and images, cancellation and write failures")
        runEnhancedPasteTests()
        print("PASS opt-in paste routing and safe cancellation (simulated events)")
        try runVaultTests()
        print("PASS vault")
    }
}
