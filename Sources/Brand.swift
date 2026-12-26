import SwiftUI
import ImageIO

typealias ViewState<Value> = SwiftUI.State<Value>

extension Color {
    init(hex rgb: Int) {
        self.init(.sRGB, red: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
    }
    static let deck = Color(hex: 0x5360E8)
    static let lilac = Color(hex: 0x9B9CFF)
}

struct Mark: View {
    var side: CGFloat = 26
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: side * 0.18).fill(Color(hex: 0x8694ff))
                .frame(width: side * 0.65, height: side * 0.83).rotationEffect(.degrees(-17)).offset(x: -side * 0.115)
            RoundedRectangle(cornerRadius: side * 0.17)
                .fill(LinearGradient(colors: [Color(hex: 0x6563fa), Color(hex: 0x3648CE)], startPoint: .top, endPoint: .bottom))
                .overlay(alignment: .topLeading) {
                    VStack(alignment: .leading, spacing: side * 0.08) {
                        Capsule().fill(.white).frame(width: side * 0.36, height: side * 0.075)
                        Capsule().fill(.white.opacity(0.75)).frame(width: side * 0.23, height: side * 0.075)
                    }.padding(side * 0.15)
                }
                .overlay(RoundedRectangle(cornerRadius: side * 0.17).stroke(.white.opacity(0.54), lineWidth: side * 0.036))
                .frame(width: side * 0.68, height: side * 0.83).rotationEffect(.degrees(9)).offset(x: side * 0.10, y: side * 0.03)
        }.frame(width: side, height: side)
    }
}

