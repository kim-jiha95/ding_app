import SwiftUI

enum DingTheme {
    static let primary = Color(hex: "#FF4D6D")
    static let primarySoft = Color(hex: "#FF8FA3")
    static let dark = Color(hex: "#0D1117")
    static let darkSoft = Color(hex: "#1F2937")
    static let card = Color(hex: "#F7F8FC")
    static let line = Color(hex: "#E5E7EB")
    static let text = Color(hex: "#111827")
    static let subtext = Color(hex: "#6B7280")
    static let success = Color(hex: "#22C55E")
}

struct PrimaryCTAButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(DingTheme.primary.opacity(configuration.isPressed ? 0.85 : 1))
            .clipShape(RoundedRectangle(cornerRadius: 18))
    }
}

struct DarkCTAButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(DingTheme.dark.opacity(configuration.isPressed ? 0.85 : 1))
            .clipShape(RoundedRectangle(cornerRadius: 18))
    }
}
