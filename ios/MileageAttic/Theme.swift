import SwiftUI

// Matches the web app's vintage-editorial palette (static/index.html :root).
extension Color {
    static let cream = Color(red: 0xFB / 255, green: 0xF8 / 255, blue: 0xE9 / 255)
    static let ink = Color(red: 0x11 / 255, green: 0x11 / 255, blue: 0x11 / 255)
    static let atticOrange = Color(red: 0xF2 / 255, green: 0xB8 / 255, blue: 0x4B / 255)
    static let atticGreen = Color(red: 0x7E / 255, green: 0xD9 / 255, blue: 0x57 / 255)
    static let rule = Color(red: 0xE5 / 255, green: 0xE2 / 255, blue: 0xD0 / 255)
}

extension Font {
    static func display(_ size: CGFloat) -> Font { .system(size: size, weight: .black) }
    static func mono(_ size: CGFloat) -> Font { .system(size: size, design: .monospaced) }
}

/// Ink border with a hard offset shadow, like the web app's cards.
struct ChunkyCard: ViewModifier {
    var fill: Color = .white
    var shadow: CGFloat = 5

    func body(content: Content) -> some View {
        content
            .background(fill)
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.ink, lineWidth: 2))
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(Color.ink)
                    .offset(x: shadow, y: shadow)
            )
    }
}

extension View {
    func chunkyCard(fill: Color = .white, shadow: CGFloat = 5) -> some View {
        modifier(ChunkyCard(fill: fill, shadow: shadow))
    }
}

struct PillButtonStyle: ButtonStyle {
    var fill: Color = .atticOrange

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        configuration.label
            .font(.system(size: 16, weight: .heavy))
            .textCase(.uppercase)
            .foregroundStyle(Color.ink)
            .padding(.vertical, 14)
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity)
            .background(fill)
            .overlay(Capsule().stroke(Color.ink, lineWidth: 2))
            .clipShape(Capsule())
            .background(Capsule().fill(Color.ink).offset(x: pressed ? 1 : 4, y: pressed ? 1 : 4))
            .offset(x: pressed ? 3 : 0, y: pressed ? 3 : 0)
    }
}

/// Checkerboard strip used as a divider on the web page.
struct Checkerboard: View {
    var body: some View {
        Canvas { ctx, size in
            let s: CGFloat = 8
            var x: CGFloat = 0
            var col = 0
            while x < size.width {
                for row in 0..<2 where (row + col) % 2 == 0 {
                    ctx.fill(Path(CGRect(x: x, y: CGFloat(row) * s, width: s, height: s)), with: .color(.ink))
                }
                x += s
                col += 1
            }
        }
        .frame(height: 16)
    }
}

struct FieldLabel: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.mono(11))
            .textCase(.uppercase)
            .foregroundStyle(Color.ink.opacity(0.7))
    }
}

struct ChunkyField: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.system(size: 16, weight: .medium))
            .padding(12)
            .background(Color.white)
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.ink, lineWidth: 2))
    }
}

extension View {
    func chunkyField() -> some View { modifier(ChunkyField()) }
}
