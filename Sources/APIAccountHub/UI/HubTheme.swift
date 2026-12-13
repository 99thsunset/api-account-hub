import AppKit
import SwiftUI

enum HubTheme {
    static let accent = Color(red: 0.22, green: 0.37, blue: 0.66)
    static let canvas = Color(red: 0.96, green: 0.97, blue: 0.98)
    static let sidebar = Color(red: 0.99, green: 0.99, blue: 1.00)
    static let surface = Color.white
    static let separator = Color(red: 0.87, green: 0.89, blue: 0.92)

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
