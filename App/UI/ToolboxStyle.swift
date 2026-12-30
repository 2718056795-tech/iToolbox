import SwiftUI
import UIKit

/// A blue link on a dark panel needs a lighter tone than a blue button
/// behind a white label. Resolve the roles separately, including in sheets.
enum ToolboxPalette {
    static let canvas = UIColor.systemGroupedBackground
    static let surface = UIColor.secondarySystemGroupedBackground
    static let well = UIColor.tertiarySystemGroupedBackground

    static let detail = UIColor { traits in
        UIColor.label.resolvedColor(with: traits)
            .withAlphaComponent(traits.accessibilityContrast == .high ? 0.9 : 0.68)
    }

    static let tint = UIColor { traits in
        let dark = traits.userInterfaceStyle == .dark
        let strong = traits.accessibilityContrast == .high
        return tone(.systemBlue, traits, towards: dark ? 1 : 0,
                    amount: dark ? (strong ? 0.60 : 0.42) : (strong ? 0.35 : 0.26))
    }

    static let action = UIColor { traits in
        tone(.systemBlue, traits, towards: 0,
             amount: traits.accessibilityContrast == .high ? 0.40 : 0.25)
    }

    static let power = UIColor { traits in
        let dark = traits.userInterfaceStyle == .dark
        return tone(.systemGreen, traits, towards: dark ? 1 : 0, amount: dark ? 0.12 : 0.36)
    }

    // UIColor.mix is only available starting in iOS 18.
    static func tone(_ color: UIColor, _ traits: UITraitCollection,
                     towards gray: CGFloat, amount: CGFloat) -> UIColor {
        let resolved = color.resolvedColor(with: traits)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
        guard resolved.getRed(&r, green: &g, blue: &b, alpha: nil) else { return resolved }
        func blend(_ value: CGFloat) -> CGFloat { value + (gray - value) * amount }
        return UIColor(red: blend(r), green: blend(g), blue: blend(b), alpha: 1)
    }
}

/// Semantic category hues modelled on iOS Settings solid icon tiles.
/// Six crisp Apple-native hues provide clear functional grouping on neutral
/// grouped surfaces while preserving WCAG contrast across Light, Dark,
/// Elevated and Increased Contrast appearances.
enum ToolboxCategory: CaseIterable {
    case blue, green, orange, indigo, red, slate

    private static func hex(_ value: UInt32) -> UIColor {
        UIColor(
            red: CGFloat((value >> 16) & 0xff) / 255,
            green: CGFloat((value >> 8) & 0xff) / 255,
            blue: CGFloat(value & 0xff) / 255,
            alpha: 1
        )
    }

    /// Solid iOS Settings-style squircle fill behind a pure white SF Symbol.
    /// Meets WCAG 2.1 non-text graphic contrast (>= 3.0:1) in normal mode and
    /// >= 4.5:1 when Increased Contrast is enabled.
    var solidFill: UIColor {
        let palette: (light: UInt32, dark: UInt32, highContrast: UInt32)
        switch self {
        case .blue: palette = (0x007AFF, 0x0A84FF, 0x005BBF)
        case .green: palette = (0x248A3D, 0x28A745, 0x1E7A34)
        case .orange: palette = (0xD96B00, 0xE07000, 0xB35300)
        case .indigo: palette = (0x5856D6, 0x5E5CE6, 0x4240B8)
        case .red: palette = (0xD93829, 0xE5483F, 0xB8251C)
        case .slate: palette = (0x636366, 0x636366, 0x48484A)
        }
        return UIColor { traits in
            if traits.accessibilityContrast == .high {
                return Self.hex(palette.highContrast)
            }
            return Self.hex(traits.userInterfaceStyle == .dark ? palette.dark : palette.light)
        }
    }

    /// Text and inline symbol foreground calibrated for >= 4.5:1 contrast over
    /// canvas, surface and well backgrounds across all appearances.
    var badgeForeground: UIColor {
        let palette: (light: UInt32, lightHigh: UInt32, dark: UInt32, darkHigh: UInt32)
        switch self {
        case .blue: palette = (0x005EC4, 0x004999, 0x64B5FF, 0x80C4FF)
        case .green: palette = (0x1C6E31, 0x145524, 0x4ADE80, 0x6EE79E)
        case .orange: palette = (0x9C4D00, 0x7D3D00, 0xFFA348, 0xFFB870)
        case .indigo: palette = (0x4644B8, 0x353399, 0xA4A2FF, 0xB8B6FF)
        case .red: palette = (0xBD281B, 0x991E13, 0xFF837A, 0xFFA099)
        case .slate: palette = (0x4E4E52, 0x3A3A3D, 0xAEAEB2, 0xC7C7CC)
        }
        return UIColor { traits in
            let dark = traits.userInterfaceStyle == .dark
            let strong = traits.accessibilityContrast == .high
            switch (dark, strong) {
            case (false, false): return Self.hex(palette.light)
            case (false, true): return Self.hex(palette.lightHigh)
            case (true, false): return Self.hex(palette.dark)
            case (true, true): return Self.hex(palette.darkHigh)
            }
        }
    }

    var fillColor: Color { Color(uiColor: solidFill) }
    var foregroundColor: Color { Color(uiColor: badgeForeground) }
}

extension Color {
    static let toolboxTint = Color(uiColor: ToolboxPalette.tint)
    static let toolboxAction = Color(uiColor: ToolboxPalette.action)
    static let toolboxPower = Color(uiColor: ToolboxPalette.power)
    static let toolboxWarning = ToolboxCategory.orange.foregroundColor
    static let toolboxDanger = ToolboxCategory.red.foregroundColor
    static let toolboxSuccess = ToolboxCategory.green.foregroundColor
    static let toolboxDetail = Color(uiColor: ToolboxPalette.detail)
    static let toolboxSurface = Color(uiColor: ToolboxPalette.surface)
    static let toolboxWell = Color(uiColor: ToolboxPalette.well)
    static let toolboxCanvas = Color(uiColor: ToolboxPalette.canvas)
}

struct ToolboxBackdrop: View {
    var body: some View {
        Color.toolboxCanvas
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct PanelSurface: ViewModifier {
    let radius: CGFloat
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(Color.toolboxSurface, in: shape)
            .overlay {
                if contrast == .increased {
                    shape.strokeBorder(.primary.opacity(0.6), lineWidth: 1)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
    }
}

extension View {
    /// Links brighten in Dark Mode. A filled control must never inherit that
    /// foreground tint as the background behind its white label.
    @ViewBuilder
    func toolboxProminent(glass: Bool = false, active: Bool = true) -> some View {
        let control = self
            .foregroundStyle(active ? Color.white : Color.secondary)
            .tint(active ? Color.toolboxAction : Color.toolboxWell)
        if #available(iOS 26.0, *), glass {
            control.buttonStyle(.glassProminent)
        } else {
            control.buttonStyle(.borderedProminent)
        }
    }

    func panelSurface(radius: CGFloat = 22) -> some View {
        modifier(PanelSurface(radius: radius))
    }

    /// Keep the controls reachable above the tab bar, without overlaying the
    /// final document row. The newer API supplies the native scroll edge.
    @ViewBuilder
    func toolboxBottomBar<Bar: View>(visible: Bool, @ViewBuilder content: () -> Bar) -> some View {
        if #available(iOS 26.0, *) {
            safeAreaBar(edge: .bottom, spacing: 0) {
                if visible { content().padding(.horizontal, 16).padding(.vertical, 10) }
            }
        } else {
            safeAreaInset(edge: .bottom, spacing: 0) {
                if visible {
                    content().padding(.horizontal, 16).padding(.vertical, 10)
                        .background(.regularMaterial)
                }
            }
        }
    }

    func toolboxList() -> some View {
        scrollContentBackground(.hidden)
            .background(ToolboxBackdrop())
    }

    /// Apply Light, Dark, or Follow System directly on UIWindow so returning to
    /// Follow System clears any previous override immediately instead of sticking
    /// on SwiftUI's .preferredColorScheme(nil) no-op behavior.
    func toolboxAppearance(_ rawValue: Int) -> some View {
        background(
            WindowAppearanceBridge(appearance: rawValue)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        )
        .onAppear {
            AppAppearance.apply(rawValue)
        }
        .onChange(of: rawValue) { _, newValue in
            AppAppearance.apply(newValue)
        }
    }
}

enum AppAppearance {
    static func interfaceStyle(for rawValue: Int) -> UIUserInterfaceStyle {
        switch rawValue {
        case 1: return .light
        case 2: return .dark
        default: return .unspecified
        }
    }

    @MainActor
    static func apply(_ rawValue: Int, to window: UIWindow? = nil) {
        let style = interfaceStyle(for: rawValue)
        var targets = [UIWindow]()
        if let window {
            targets.append(window)
            if let sceneWindows = window.windowScene?.windows {
                for candidate in sceneWindows where !targets.contains(where: { $0 === candidate }) {
                    targets.append(candidate)
                }
            }
        }
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for candidate in windowScene.windows where !targets.contains(where: { $0 === candidate }) {
                targets.append(candidate)
            }
        }
        var visited = Set<ObjectIdentifier>()
        for target in targets {
            if target.overrideUserInterfaceStyle != style {
                target.overrideUserInterfaceStyle = style
            }
            if let root = target.rootViewController {
                resetControllerOverrides(from: root, visited: &visited)
            }
        }
    }

    @MainActor
    private static func resetControllerOverrides(
        from controller: UIViewController,
        visited: inout Set<ObjectIdentifier>
    ) {
        guard visited.insert(ObjectIdentifier(controller)).inserted else { return }
        if controller.overrideUserInterfaceStyle != .unspecified {
            controller.overrideUserInterfaceStyle = .unspecified
        }
        for child in controller.children {
            resetControllerOverrides(from: child, visited: &visited)
        }
        if let presented = controller.presentedViewController {
            resetControllerOverrides(from: presented, visited: &visited)
        }
    }
}

private struct WindowAppearanceBridge: UIViewRepresentable {
    let appearance: Int

    func makeUIView(context: Context) -> ObserverView {
        let view = ObserverView()
        view.appearance = appearance
        view.isHidden = true
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ uiView: ObserverView, context: Context) {
        uiView.appearance = appearance
        AppAppearance.apply(appearance, to: uiView.window)
    }

    final class ObserverView: UIView {
        var appearance = 0

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let window else { return }
            AppAppearance.apply(appearance, to: window)
        }
    }
}
