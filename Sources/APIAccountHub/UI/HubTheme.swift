import AppKit
import SwiftUI

enum HubTheme {
    enum Layout {
        static let contentWidth: CGFloat = 1320
        static let pagePadding: CGFloat = 24
        static let sectionSpacing: CGFloat = 24
        static let cardSpacing: CGFloat = 16
        static let cardPadding: CGFloat = 18
        static let controlSpacing: CGFloat = 8
        static let controlHeight: CGFloat = 36
        static let sidebarRowHeight: CGFloat = 46
        static let providerRowHeight: CGFloat = 88
        static let accountRowHeight: CGFloat = 96
        static let panelRadius: CGFloat = 20
        static let controlRadius: CGFloat = 18
        static let iconSize: CGFloat = 14
    }

    static let accent = Color(nsColor: NSColor(name: nil) { appearance in
        if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
            return NSColor(srgbRed: 1, green: 0.64, blue: 0.31, alpha: 1)
        }
        return NSColor(srgbRed: 0.78, green: 0.31, blue: 0.015, alpha: 1)
    })
    static let orange = Color(red: 1, green: 0.49, blue: 0.045)
    static let canvas = Color(nsColor: NSColor(name: nil) { appearance in
        if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
            return NSColor(srgbRed: 0.12, green: 0.125, blue: 0.135, alpha: 1)
        }
        return NSColor(srgbRed: 0.972, green: 0.973, blue: 0.980, alpha: 1)
    })
    static let surface = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.165, green: 0.17, blue: 0.185, alpha: 1)
            : NSColor(srgbRed: 0.997, green: 0.997, blue: 1, alpha: 1)
    })
    static let sidebar = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.13, green: 0.135, blue: 0.15, alpha: 1)
            : NSColor(srgbRed: 0.955, green: 0.956, blue: 0.964, alpha: 1)
    })
    static let separator = Color.primary.opacity(0.065)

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

struct HubBackdrop: View {
    @Environment(\.colorScheme) private var scheme

    private var accent: Color {
        if scheme == .dark {
            return Color(red: 1, green: 0.62, blue: 0.32).opacity(0.08)
        }
        return Color(red: 1, green: 0.878, blue: 0.784).opacity(0.42)
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                HubTheme.canvas
                Ellipse()
                    .fill(accent)
                    .frame(width: 310, height: 150)
                    .rotationEffect(.degrees(-39))
                    .position(x: geometry.size.width * 0.482, y: -44)
                Ellipse()
                    .fill(accent)
                    .frame(width: 560, height: 400)
                    .position(x: geometry.size.width - 16, y: geometry.size.height + 96)
            }
        }
        .clipped()
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct HubGlassIcon: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    let size: CGFloat

    func body(content: Content) -> some View {
        let tile = RoundedRectangle(cornerRadius: size * 0.2, style: .continuous)
        ZStack {
            tile.fill(LinearGradient(
                colors: [Color(red: 1, green: 0.7, blue: 0.18), HubTheme.orange, Color(red: 0.96, green: 0.3, blue: 0)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            ))
            .overlay(tile.strokeBorder(.white.opacity(0.25), lineWidth: size * 0.02))
            .frame(width: size * 0.77, height: size * 0.77)
            .offset(x: -size * 0.085, y: -size * 0.085)

            content
                .font(.system(size: size * 0.45, weight: .semibold))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(.white)
                .frame(width: size * 0.84, height: size * 0.84)
                .background {
                    if opaque || contrast == .increased {
                        tile.fill(Color(red: 0.7, green: 0.25, blue: 0.01))
                    } else {
                        tile.fill(LinearGradient(
                            colors: [Color(red: 1, green: 0.65, blue: 0.26),
                                     Color(red: 1, green: 0.78, blue: 0.52)],
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        ))
                    }
                }
                .overlay(tile.strokeBorder(.white.opacity(0.45), lineWidth: size * 0.02))
                .shadow(color: HubTheme.orange.opacity(0.1), radius: size * 0.08, y: size * 0.04)
                .offset(x: size * 0.08, y: size * 0.08)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

private struct HubPanel: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let radius: CGFloat
    let highlightsOnHover: Bool
    @State private var hovering = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background {
                shape.fill(HubTheme.surface)
                    .shadow(color: Color(red: 0.23, green: 0.25, blue: 0.31)
                        .opacity(scheme == .dark ? 0.18 : hovering ? 0.085 : 0.045),
                            radius: hovering ? 18 : 14, y: hovering ? 8 : 6)
                    .allowsHitTesting(false)
            }
            .overlay {
                if contrast == .increased {
                    shape.strokeBorder(Color.secondary, lineWidth: 1).allowsHitTesting(false)
                } else {
                    shape.strokeBorder(hovering ? HubTheme.orange.opacity(0.18) : .white.opacity(scheme == .dark ? 0.035 : 0.7), lineWidth: 0.7)
                        .allowsHitTesting(false)
                }
            }
            .onHover { if highlightsOnHover { hovering = $0 } }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hovering)
    }
}

extension View {
    func hubGlassIcon(size: CGFloat) -> some View {
        modifier(HubGlassIcon(size: size))
    }

    func hubIconMenu() -> some View {
        menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(HubButtonStyle(iconOnly: true))
    }

    func hubPanel(radius: CGFloat = HubTheme.Layout.panelRadius, interactive: Bool = false) -> some View {
        modifier(HubPanel(radius: radius, highlightsOnHover: interactive))
    }

    func hubPage() -> some View {
        padding(HubTheme.Layout.pagePadding)
            .frame(maxWidth: HubTheme.Layout.contentWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .top)
    }
}

struct HubPageTitle: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.system(size: 25, weight: .bold))
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.bottom, 10)
            .overlay(alignment: .bottomLeading) {
                Capsule().fill(HubTheme.orange).frame(width: 60, height: 2)
            }
    }
}

struct HubBalanceBadge: View {
    let value: String
    var isEmpty = false
    var prominent = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "wallet.bifold.fill")
            Text(value)
                .fixedSize(horizontal: false, vertical: true)
        }
            .font(.system(size: prominent ? 15 : 13, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(isEmpty ? Color.secondary : HubTheme.accent)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(isEmpty ? Color.secondary.opacity(0.06) : HubTheme.orange.opacity(0.085), in: Capsule())
            .accessibilityElement(children: .combine)
            .help(value)
    }
}

struct HubTextFieldStyle: TextFieldStyle {
    @FocusState private var isFocused: Bool

    func _body(configuration: TextField<Self._Label>) -> some View {
        configuration
            .textFieldStyle(.plain)
            .focused($isFocused)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(HubTheme.canvas.opacity(0.7), in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(isFocused ? HubTheme.orange.opacity(0.7) : HubTheme.separator,
                                  lineWidth: isFocused ? 1.5 : 1)
                    .allowsHitTesting(false)
            }
    }
}

struct HubButtonStyle: ButtonStyle {
    var primary = false
    var iconOnly = false

    func makeBody(configuration: Configuration) -> some View {
        let ink = primary ? Color.white : Color.primary
        configuration.label
            .modifier(HubTheme.scaledFont(size: iconOnly ? HubTheme.Layout.iconSize : 13, weight: .medium))
            .foregroundStyle(configuration.role == .destructive ? Color.red : ink)
            .modifier(HubControlSurface(primary: primary, iconOnly: iconOnly))
            .brightness(configuration.isPressed ? -0.09 : 0)
    }
}

private struct HubControlSurface: ViewModifier {
    let primary: Bool
    let iconOnly: Bool
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hovering = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: HubTheme.Layout.controlRadius, style: .continuous)
        let highlighted = enabled && hovering
        let padding: CGFloat = primary ? 16 : 12
        content
            .padding(.horizontal, iconOnly ? 0 : padding)
            .frame(width: iconOnly ? HubTheme.Layout.controlHeight : nil, height: HubTheme.Layout.controlHeight, alignment: .center)
            .background {
                if !iconOnly {
                    shape.fill(HubTheme.surface)
                }
                if primary {
                    shape.fill(LinearGradient(
                        colors: [HubTheme.orange, Color(red: 1, green: 0.57, blue: 0.1)],
                        startPoint: .leading, endPoint: .trailing
                    ))
                    .brightness(highlighted ? -0.04 : 0)
                    .shadow(color: HubTheme.orange.opacity(0.13), radius: 10, y: 4)
                } else if highlighted {
                    shape.fill(HubTheme.orange.opacity(iconOnly ? 0.16 : 0.09))
                }
            }
            .overlay {
                if contrast == .increased {
                    shape.strokeBorder(Color.secondary, lineWidth: 1).allowsHitTesting(false)
                }
            }
            .contentShape(shape)
            .opacity(enabled ? 1 : 0.52)
            .onHover { hovering = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: highlighted)
    }
}

struct HubProgressStyle: ProgressViewStyle {
    func makeBody(configuration: Configuration) -> some View {
        Capsule().fill(Color.secondary.opacity(0.09))
            .overlay(alignment: .leading) {
                GeometryReader { geometry in
                    Capsule().fill(HubTheme.orange.gradient)
                        .frame(width: geometry.size.width * (configuration.fractionCompleted ?? 0))
                }
            }
            .frame(height: 7)
    }
}

struct HubSheetHeading: View {
    let title: String
    let symbol: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).hubGlassIcon(size: 34)
            Text(title)
        }
        .font(.system(size: 23, weight: .semibold))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, HubTheme.Layout.sectionSpacing)
        .padding(.top, HubTheme.Layout.sectionSpacing)
    }
}

struct HubEditorActions: View {
    let title: String
    var canSave = true
    let onSave: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        HStack(spacing: HubTheme.Layout.controlSpacing) {
            Spacer()
            Button("取消", role: .cancel) { dismiss() }
                .buttonStyle(HubButtonStyle())
                .keyboardShortcut(.cancelAction)
            Button(title, action: onSave)
                .buttonStyle(HubButtonStyle(primary: true))
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave)
        }
        .padding(HubTheme.Layout.cardPadding)
    }
}

struct HubSearchField: View {
    let prompt: String
    @Binding var text: String
    var isPrimary = true
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 4) {
            if isPrimary {
                Button { isFocused = true } label: {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                }
                .buttonStyle(HubButtonStyle(iconOnly: true))
                .keyboardShortcut("f", modifiers: .command)
                .accessibilityLabel(prompt)
                .help("查找 (⌘F)")
            } else {
                Image(systemName: "magnifyingglass").accessibilityHidden(true)
            }
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .foregroundStyle(.primary)
                .focused($isFocused)
                .onExitCommand {
                    if text.isEmpty { isFocused = false } else { text = "" }
                }
            if !text.isEmpty {
                Button {
                    text = ""
                    isFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(HubButtonStyle(iconOnly: true))
                .accessibilityLabel("清空搜索")
                .help("清空搜索")
            }
        }
        .foregroundStyle(.secondary)
        .padding(.leading, isPrimary ? 0 : 10)
        .padding(.trailing, text.isEmpty ? 10 : 0)
        .frame(minHeight: HubTheme.Layout.controlHeight)
        .background(HubTheme.surface, in: RoundedRectangle(cornerRadius: HubTheme.Layout.controlRadius, style: .continuous))
        .shadow(color: .black.opacity(0.025), radius: 8, y: 3)
        .overlay {
            RoundedRectangle(cornerRadius: HubTheme.Layout.controlRadius, style: .continuous)
                .strokeBorder(isFocused ? HubTheme.orange.opacity(0.6) : HubTheme.separator.opacity(0.5), lineWidth: isFocused ? 1.5 : 0.5)
                .allowsHitTesting(false)
        }
    }
}

struct HubCopyButton: View {
    let title: String
    let value: String
    var iconOnly = false
    @State private var copiedAt: Date?
    @State private var copyFailed = false

    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            if NSPasteboard.general.setString(value, forType: .string) {
                copiedAt = .now
            } else {
                copiedAt = nil
                copyFailed = true
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: copiedAt == nil ? "doc.on.doc" : "checkmark")
                if !iconOnly { Text(title) }
            }
            .foregroundStyle(copiedAt == nil ? HubTheme.accent : Color.green)
        }
        .buttonStyle(HubButtonStyle(iconOnly: iconOnly))
        .accessibilityLabel(copiedAt == nil ? title : "已复制")
        .help(copiedAt == nil ? title : "已复制")
        .task(id: copiedAt) {
            guard copiedAt != nil else { return }
            do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
            copiedAt = nil
        }
        .onChange(of: value) { copiedAt = nil }
        .alert("复制失败", isPresented: $copyFailed) {
            Button("好", role: .cancel) {}
        } message: {
            Text("无法写入剪贴板，请重试。")
        }
    }
}

struct HubNoMatches: View {
    let reset: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("没有匹配的结果", systemImage: "magnifyingglass")
        } actions: {
            Button("清除筛选", action: reset)
                .buttonStyle(HubButtonStyle())
        }
        .frame(maxWidth: .infinity, minHeight: 156)
        .hubPanel()
    }
}
