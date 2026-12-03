import SwiftUI
import DueCore
#if os(macOS)
import AppKit
#else
import UIKit
#endif

extension Color {
    init(light: UInt32, dark: UInt32) {
        func c(_ v: UInt32) -> Color { Color(red: Double((v >> 16) & 255) / 255, green: Double((v >> 8) & 255) / 255, blue: Double(v & 255) / 255) }
        #if os(macOS)
        self.init(nsColor: NSColor(name: nil) { a in
            a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(c(dark)) : NSColor(c(light))
        })
        #else
        self.init(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(c(dark)) : UIColor(c(light)) })
        #endif
    }
}

enum Theme {
    static let window = Color(light: 0xF6F7F9, dark: 0x0E1014)
    static let card = Color(light: 0xFFFFFF, dark: 0x16181E)
    static let chip = Color(light: 0xF1F2F5, dark: 0x21242C)
    static let line = Color(light: 0xE6E8EE, dark: 0x262A34)
    static let ink = Color(light: 0x111827, dark: 0xF3F4F6)
    static let muted = Color(light: 0x6B7280, dark: 0x9AA1AF)
    static let faint = Color(light: 0xA0A6B2, dark: 0x6B7280)
    static let accent = Color(light: 0x73BFFF, dark: 0x73BFFF)   // the capture bar's focus glow
    static let ok = Color(light: 0x22C98A, dark: 0x22C98A)
    static let hot = Color(light: 0xF0457A, dark: 0xF0457A)
    // The capture bar and the phone tab bar: light in light mode, the original dark pill in dark mode.
    static let bar = Color(light: 0xFFFFFF, dark: 0x2A2D36)
    static let barText = Color(light: 0x111827, dark: 0xFFFFFF)
    static let barMuted = Color(light: 0x8A90A0, dark: 0x9A9DA6)
    static let barChip = Color(light: 0xF1F2F5, dark: 0x3A3D46)
    static let barLine = Color(light: 0xDADDE5, dark: 0x4A4D57)
    static let sendOn = Color(light: 0x111827, dark: 0xFFFFFF)
    static let sendGlyph = Color(light: 0xFFFFFF, dark: 0x000000)
    static let hour: CGFloat = 38
    static let firstHour = 8
}

extension Theme {
    /// Color slots a category can use; the first three are the original CS2680, Recruiting and Personal colors.
    static let palette: [Color] = [
        Color(light: 0x29A8F3, dark: 0x4BB9F7), Color(light: 0x7059F0, dark: 0x8E7CF5), Color(light: 0xF2A23A, dark: 0xF5B054),
        Color(light: 0x22B07D, dark: 0x3CCB95), Color(light: 0xE5558A, dark: 0xF07AA6), Color(light: 0x16A3B8, dark: 0x3CC2D6),
        Color(light: 0xE0524A, dark: 0xF07770), Color(light: 0x6B7280, dark: 0x9CA3AF),
    ]
    static func color(slot: Int) -> Color { palette[((slot % palette.count) + palette.count) % palette.count] }
}

extension DueCore.Category {
    /// The color the user gave this category; a name that is no longer in the list is grey.
    var color: Color {
        guard let spec = CategoryRegistry.shared.specs.first(where: { $0.name == rawValue }) else { return Theme.palette[7] }
        return Theme.color(slot: spec.colorIndex)
    }
}

struct CardStyle: ViewModifier {
    func body(content: Content) -> some View {
        // The shadow belongs to the background shape alone. On the whole view it is recomputed from the content (text included)
        // every frame the content moves, which is what made list and category animations stutter.
        content
            .background { RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Theme.card).shadow(color: .black.opacity(0.05), radius: 12, y: 4) }
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Theme.line, lineWidth: 1))
    }
}
extension View { func card() -> some View { modifier(CardStyle()) } }

/// Motion is restrained and optional (Apple HIG): springs for movement, nothing decorative, and none at all under Reduce Motion.
enum Motion {
    static var reduce: Bool {
        #if os(macOS)
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        #else
        UIAccessibility.isReduceMotionEnabled
        #endif
    }
    static var pop: Animation? { reduce ? nil : .snappy(duration: 0.3, extraBounce: 0.08) }
    static var soft: Animation? { reduce ? nil : .smooth(duration: 0.35) }
    static var list: Animation? { reduce ? nil : .spring(duration: 0.42, bounce: 0.16) }
}

struct Pressable: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(Motion.pop, value: configuration.isPressed)
    }
}

enum Fmt {
    static func time(_ d: Date) -> String { formatTime(d) }
    static func dayLabel(_ d: Date, now: Date = Date()) -> String {
        let cal = Calendar.current
        if cal.isDate(d, inSameDayAs: now) { return "Today" }
        if let t = cal.date(byAdding: .day, value: 1, to: now), cal.isDate(d, inSameDayAs: t) { return "Tomorrow" }
        return d.formatted(.dateTime.weekday(.wide))
    }
    static func md(_ d: Date) -> String { d.formatted(.dateTime.month(.abbreviated).day()) }
}
