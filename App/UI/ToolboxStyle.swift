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
    private static func tone(_ color: UIColor, _ traits: UITraitCollection,
                             towards gray: CGFloat, amount: CGFloat) -> UIColor {
        let resolved = color.resolvedColor(with: traits)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
        guard resolved.getRed(&r, green: &g, blue: &b, alpha: nil) else { return resolved }
        func blend(_ value: CGFloat) -> CGFloat { value + (gray - value) * amount }
        return UIColor(red: blend(r), green: blend(g), blue: blend(b), alpha: 1)
    }
}

extension Color {
    static let toolboxTint = Color(uiColor: ToolboxPalette.tint)
    static let toolboxAction = Color(uiColor: ToolboxPalette.action)
    static let toolboxPower = Color(uiColor: ToolboxPalette.power)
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

    func panelSurface(radius: CGFloat = 26) -> some View { modifier(PanelSurface(radius: radius)) }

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
}
