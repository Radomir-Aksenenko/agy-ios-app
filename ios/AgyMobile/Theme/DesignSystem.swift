import SwiftUI
import UIKit

enum AgyTheme {
    static let accent = Color(red: 0.31, green: 0.49, blue: 1.0)
    static let accentSoft = Color(red: 0.31, green: 0.49, blue: 1.0).opacity(0.14)
    static let success = Color(red: 0.19, green: 0.78, blue: 0.48)
    static let warning = Color(red: 0.96, green: 0.67, blue: 0.21)
    static let danger = Color(red: 0.94, green: 0.32, blue: 0.36)

    static let bgPrimary = Color(uiColor: .systemBackground)
    static let bgSecondary = Color(uiColor: .secondarySystemBackground)
    static let bgTertiary = Color(uiColor: .tertiarySystemBackground)
    static let border = Color(uiColor: .separator).opacity(0.45)

    static let userBubble = Color(red: 0.22, green: 0.41, blue: 0.96)
    static let codeBackground = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.08, green: 0.09, blue: 0.13, alpha: 1)
            : UIColor(red: 0.95, green: 0.96, blue: 0.98, alpha: 1)
    })

    static func hapticLight() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    static func hapticMedium() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    static func hapticSuccess() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
}

struct PillBadge: View {
    let text: String
    var color: Color = AgyTheme.accent
    var icon: String? = nil

    var body: some View {
        HStack(spacing: 4) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
            }
            Text(text)
                .font(.caption2.weight(.semibold))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(color.opacity(0.14), in: Capsule())
    }
}

func formatByteCount(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
}
