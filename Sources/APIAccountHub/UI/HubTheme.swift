import AppKit
import SwiftUI

enum HubTheme {
    static let accent = Color(red: 0.16, green: 0.36, blue: 0.78)
    static let accentLight = Color(red: 0.36, green: 0.57, blue: 0.91)
    static let canvas = Color(red: 0.95, green: 0.97, blue: 0.99)
    static let sidebar = Color(red: 0.98, green: 0.99, blue: 1.00)
    static let surface = Color.white
    static let separator = Color(red: 0.84, green: 0.88, blue: 0.94)

    static let brandGradient = LinearGradient(
        colors: [
            Color(red: 0.13, green: 0.34, blue: 0.74),
            Color(red: 0.31, green: 0.57, blue: 0.90)
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let heroGradient = LinearGradient(
        colors: [
            Color(red: 0.12, green: 0.29, blue: 0.62),
            Color(red: 0.18, green: 0.43, blue: 0.79),
            Color(red: 0.37, green: 0.63, blue: 0.91)
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    @MainActor
    static func scaledFont(
        size: CGFloat,
        weight: Font.Weight = .regular,
        design: Font.Design = .default
    ) -> HubScaledFontModifier {
        HubScaledFontModifier(size: size, weight: weight, design: design)
    }
}

struct HubScaledFontModifier: ViewModifier {
    @ScaledMetric private var size: CGFloat
    private let weight: Font.Weight
    private let design: Font.Design

    init(size: CGFloat, weight: Font.Weight, design: Font.Design) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: .body)
        self.weight = weight
        self.design = design
    }

    func body(content: Content) -> some View {
        content.font(.system(size: size, weight: weight, design: design))
    }
}
