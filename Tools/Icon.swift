import AppKit
import SwiftUI

@main enum Icon {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        let output = URL(fileURLWithPath: CommandLine.arguments[1])
        let tags = ["icp4","ic11","icp5","ic12","ic07","ic13","ic08","ic14","ic09","ic10"]
        var payload = Data()
        var index = 0
        func chunk(_ tag: String, _ bytes: Data) -> Data {
            var size = UInt32(8 + bytes.count).bigEndian
            return Data(tag.utf8) + withUnsafeBytes(of: &size) { Data($0) } + bytes
        }
        for edge in [16,32,128,256,512] {
            for scale in [1,2] {
                let icon = ZStack {
                    RoundedRectangle(cornerRadius: 180, style: .continuous)
                        .fill(LinearGradient(colors: [.white, Color(hex: 0xE2E6FF)],startPoint: .top,endPoint: .bottom))
                        .frame(width: 830,height: 830)
                        .shadow(color: Color.black.opacity(0.21),radius: 16,y: 14)
                    Mark(side: 626)
                }.frame(width: 1024,height: 1024)
                let renderer = ImageRenderer(content: icon)
                renderer.scale = Double(edge * scale) / 1024
                guard let bitmap = renderer.cgImage else { fatalError("Icon rendering failed") }
                let data = NSBitmapImageRep(cgImage: bitmap).representation(using: .png, properties: [:])!
                payload += chunk(tags[index],data)
                index += 1
            }
        }
        try chunk("icns",payload).write(to: output)
        precondition(NSImage(contentsOf: output) != nil)
    }
}
