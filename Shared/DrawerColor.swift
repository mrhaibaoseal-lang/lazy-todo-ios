import SwiftUI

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
