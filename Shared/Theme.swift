import SwiftUI
import UIKit
import ChoreCore

// The web board's colours: enamel-blue station sign, yellow lettering. Used by the app and the widget.
extension Color {
    private static func pair(dark: UInt32, light: UInt32) -> Color {
        func color(_ hex: UInt32) -> UIColor {
            UIColor(red: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
        }
        return Color(uiColor: UIColor { color($0.userInterfaceStyle == .light ? light : dark) })
    }

    /// Behind everything.
    static let wall = pair(dark: 0x061534, light: 0xE9EFFB)
    /// Panels and rows.
    static let board = pair(dark: 0x0A2B6E, light: 0xFFFFFF)
    /// Panel borders and the current week.
    static let frame = pair(dark: 0x1D4AA8, light: 0xC5D5F6)
    /// Main text.
    static let paper = pair(dark: 0xF6F1DE, light: 0x0A1F4D)
    static let muted = pair(dark: 0xA9BDE6, light: 0x4E5C87)
    static let hairline = Color.paper.opacity(0.18)
    /// Headings, links and your own name.
    static let accent = pair(dark: 0xFFC61E, light: 0x1D4AA8)
    static let coral = pair(dark: 0xFF7A59, light: 0xB93A17)
    static let go = pair(dark: 0x5BE39A, light: 0x14793F)

    // Fills with dark lettering on them look the same in both themes, like the sign itself.
    static let signal = pair(dark: 0xFFC61E, light: 0xFFC61E)
    static let coralFill = pair(dark: 0xFF7A59, light: 0xFF9A80)
    static let goFill = pair(dark: 0x5BE39A, light: 0x6FE3A5)
    static let avatar = pair(dark: 0x1D4AA8, light: 0x1D4AA8)
    static let ink = pair(dark: 0x06173F, light: 0x06173F)
    static let flapLetter = pair(dark: 0xF6F1DE, light: 0xF6F1DE)
}

extension Font {
    static func sign(_ size: CGFloat, relativeTo style: Font.TextStyle = .title2) -> Font {
        .custom("BarlowCondensed-Bold", size: size, relativeTo: style)
    }
}

extension Day {
    var long: String { date.formatted(.dateTime.weekday(.wide).day().month(.wide)) }
    var short: String { date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) }
}

extension FirebaseProject {
    /// The same project as index4.html in the Trash-Removal repo.
    static let household = FirebaseProject(projectID: "trash-removal-27506", apiKey: "AIzaSyATlbBQsg6u4uLAfkq3vT9BOVpsLxz8wno")
}

extension ChoreService {
    /// The app and the widget each keep their own anonymous sign-in.
    static func household() -> ChoreService {
        let auth = AnonymousAuth(project: .household, savedRefreshToken: UserDefaults.standard.string(forKey: "refreshToken")) {
            UserDefaults.standard.set($0, forKey: "refreshToken")
        }
        return ChoreService(db: Firestore(project: .household, auth: auth))
    }
}
