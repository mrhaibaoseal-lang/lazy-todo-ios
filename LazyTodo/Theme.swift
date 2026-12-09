import SwiftUI

enum Theme {
    static let bg = Color(red: 0.03, green: 0.03, blue: 0.04)
    static let card = Color(red: 0.11, green: 0.11, blue: 0.12)
    static let card2 = Color(red: 0.17, green: 0.17, blue: 0.18)
    static let accent = Color(red: 0.388, green: 0.4, blue: 0.945)   // #6366F1
    static let secondary = Color.white.opacity(0.6)
    static let tertiary = Color.white.opacity(0.38)

    /// 週條：週一到週日各一個顏色。
    static let weekColors: [Color] = [
        .red, .orange, .yellow, .green, .teal, .blue, .purple
    ]
}

enum DrawerColor: String, CaseIterable {
    case red, orange, yellow, green, teal, blue, purple, pink, gray

    var color: Color {
        switch self {
        case .red: return Color(red: 1.0, green: 0.27, blue: 0.23)
        case .orange: return Color(red: 1.0, green: 0.62, blue: 0.04)
        case .yellow: return Color(red: 1.0, green: 0.84, blue: 0.04)
        case .green: return Color(red: 0.19, green: 0.82, blue: 0.35)
        case .teal: return Color(red: 0.25, green: 0.78, blue: 0.88)
        case .blue: return Color(red: 0.04, green: 0.52, blue: 1.0)
        case .purple: return Color(red: 0.75, green: 0.35, blue: 0.95)
        case .pink: return Color(red: 1.0, green: 0.22, blue: 0.37)
        case .gray: return Color(red: 0.6, green: 0.6, blue: 0.64)
        }
    }

    static func color(for key: String?) -> Color {
        DrawerColor(rawValue: key ?? "")?.color ?? DrawerColor.gray.color
    }
}

extension Drawer {
    var tint: Color { DrawerColor.color(for: colorKey) }
}

extension Optional where Wrapped == Drawer {
    var tint: Color { self?.tint ?? DrawerColor.gray.color }
    var displayName: String { self?.name ?? "未分類" }
    var displayIcon: String { self?.icon ?? "tray" }
}

enum DateText {
    private static func formatter(_ f: String) -> DateFormatter {
        let d = DateFormatter()
        d.locale = Locale(identifier: "zh_Hant_TW")
        d.dateFormat = f
        return d
    }

    static func md(_ date: Date) -> String { formatter("M/d").string(from: date) }
    static func mdE(_ date: Date) -> String { formatter("M月d日 EEE").string(from: date) }
    static func time(_ date: Date) -> String { formatter("HH:mm").string(from: date) }

    static func relative(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return "今天" }
        if cal.isDateInYesterday(date) { return "昨天" }
        if cal.isDateInTomorrow(date) { return "明天" }
        return md(date)
    }

    /// 筆記清單分段：今天／昨天／本週／更早
    static func section(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return "今天" }
        if cal.isDateInYesterday(date) { return "昨天" }
        if cal.isDate(date, equalTo: Date(), toGranularity: .weekOfYear) { return "本週" }
        return "更早"
    }
}

struct CardBackground: ViewModifier {
    var tint: Color = .clear
    func body(content: Content) -> some View {
        content
            .background(
                ZStack {
                    Theme.card
                    LinearGradient(colors: [tint.opacity(0.22), .clear], startPoint: .topLeading, endPoint: .center)
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

extension View {
    func cardStyle(tint: Color = .clear) -> some View { modifier(CardBackground(tint: tint)) }
}

extension View {
    /// 玻璃質感（半透明＋模糊＋細邊框）。
    func glass<S: Shape>(_ shape: S) -> some View {
        self
            .background(.ultraThinMaterial, in: shape)
            .overlay(shape.stroke(Color.white.opacity(0.14), lineWidth: 0.5))
    }
}

extension Note {
    var coverTint: Color {
        if let k = coverColorKey { return DrawerColor.color(for: k) }
        return drawer.tint
    }
}
