import AppKit
import Carbon.HIToolbox

/// A single explicit choice. A service never returns previous selections,
/// history metadata, input from the requester or promised data providers.
@MainActor final class PasteServiceRequest {
    private var selection: (clip: Clip, plain: Bool)?
    private var finished = false
    var hasSelection: Bool { selection != nil }

    static func acceptable(_ bundle: String, excluded: Set<String>) -> Bool {
        let blocked = ["com.apple.loginwindow","com.apple.securityagent","com.apple.authorizationhost",
                       "com.apple.systempreferences","com.apple.screensaver.engine","org.example.clipdeck"]
        return !bundle.isEmpty && !blocked.contains(bundle.lowercased()) &&
            !Capture.excluded(bundle,extra:excluded)
    }

    func select(_ clip: Clip, plain: Bool) {
        guard !finished, selection == nil else { return }
        selection = (clip,plain)
    }

    func write(to board: CaptureBoard) -> Bool {
        guard !finished else { return false }
        finished = true
        defer { selection = nil }
        guard let (clip,plain) = selection else { return false }
        if let real = board as? NSPasteboard,
           [NSPasteboard.Name.general,.find,.font,.ruler,.drag].contains(real.name) { return false }

        let item = NSPasteboardItem()
        if clip.kind == .image {
            // This private board lives only for the request. Materialize the
            // fallback before returning to the client instead of retaining it.
            guard let png = clip.image, png.count <= ImageCodec.pngLimit,
                  let tiff = ImageCodec.tiff(png),
                  item.setData(tiff,forType:.tiff), item.setData(png,forType:.png) else { return false }
        } else {
            guard !clip.text.isEmpty, clip.text.utf8.count <= 256 * 1024 else { return false }
            if !plain, let rtf = clip.rtf, rtf.count <= RichText.limit {
                _ = item.setData(rtf,forType:.rtf)
            }
            guard item.setString(clip.text,forType:.string) else { return false }
        }
        let stamp = board.prepareForNewContents(with:.currentHostOnly)
        return board.changeCount == stamp && board.writeObjects([item]) && board.changeCount == stamp
    }
}

/// The editor initiates a synchronous macOS Service. Only that editor can
/// decide whether its current responder can insert the type offered here.
@MainActor final class HistoryService: NSObject {
    private let deck: Deck
    private let panel: ClipPanel
    private var handling = false

    init(deck: Deck, panel: ClipPanel) {
        self.deck = deck
        self.panel = panel
    }

    @objc(insertFromHistory:userData:error:)
    func insertFromHistory(_ board: NSPasteboard, userData: String?,
                           error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard !handling, !deck.serviceActive, NSApp.modalWindow == nil,
              !deck.visible || deck.page == .library || deck.page == .preview,
              deck.ready, deck.prefs.direct, !IsSecureEventInputEnabled(),
              let app = NSWorkspace.shared.frontmostApplication,
              let id = app.bundleIdentifier, app != .current, !app.isTerminated,
              PasteServiceRequest.acceptable(id,excluded:deck.exclusions),
              ![NSPasteboard.Name.general,.find,.font,.ruler,.drag].contains(board.name) else {
            error.pointee = L("请解锁 ClipDeck 并启用系统服务，再从编辑器插入。", "Unlock ClipDeck and enable Services, then try again in an editor.") as NSString
            return
        }
        // A floating history panel can still be open behind a Services request.
        // Reopen it in an unmistakable service session, bound to this caller.
        if deck.visible { panel.hide() }
        handling = true
        defer { handling = false }
        let request = PasteServiceRequest()
        let deadline = ContinuousClock.now + .seconds(75)
        deck.service = request
        panel.show(target:app)
        defer {
            if deck.service === request {
                panel.hide()
                deck.service = nil
            }
        }
        guard panel.isVisible, deck.service === request, deck.targetAllowed else { return }

        // Services are synchronous. A bounded AppKit modal session lets the
        // user search, preview, cancel or explicitly choose an item. Never
        // synthesize keys, inspect other windows or reactivate a prior app.
        let timer = Timer(timeInterval:0.25,repeats:true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.deck.service === request else { return }
                let front = NSWorkspace.shared.frontmostApplication
                if ContinuousClock.now >= deadline || !self.deck.ready ||
                    !self.deck.prefs.direct || !self.deck.targetAllowed ||
                    (front != app && front != .current) || IsSecureEventInputEnabled() {
                    self.panel.hide()
                }
            }
        }
        RunLoop.main.add(timer,forMode:.modalPanel)
        defer { timer.invalidate() }
        NSApp.runModal(for:panel)
        guard request.hasSelection, deck.ready, deck.prefs.direct,
              ContinuousClock.now < deadline, !app.isTerminated,
              PasteServiceRequest.acceptable(id,excluded:deck.exclusions),
              !IsSecureEventInputEnabled() else { return }
        let front = NSWorkspace.shared.frontmostApplication
        guard front == app || front == .current else { return }
        if !request.write(to:board) {
            error.pointee = L("插入失败，请复制或拖放。", "Couldn’t insert. Copy or drag the item instead.") as NSString
        }
    }
}
