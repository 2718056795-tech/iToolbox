import SwiftUI

// Native iOS controls and system text, with one mint accent shared by data and actions.
extension Color {
    static let toolboxTint = adaptive(0x066E49, 0x64DCAB)
    // Small status labels on the misted canvas and on grouped content.
    static let toolboxDetail = adaptive(0x505960, 0xBDC2CA)
    static let toolboxGlow = Color(red: 0.545, green: 0.886, blue: 0.729)
    static let toolboxSurface = adaptive(0xFFFFFF, 0x29292E, alpha: (0.79, 0.72))
    static let toolboxWell = adaptive(0xECEDEA, 0x343439)
    static let toolboxCanvas = adaptive(0xF6F6F4, 0x0B0B0D)
    static let toolboxMist = adaptive(0xDCE6EB, 0x151E23)

    static func adaptive(_ light: Int, _ dark: Int, alpha: (CGFloat, CGFloat) = (1, 1)) -> Color {
        Color(uiColor: UIColor { traits in
            let night = traits.userInterfaceStyle == .dark
            let hex = night ? dark : light
            return UIColor(red: CGFloat((hex >> 16) & 255) / 255,
                           green: CGFloat((hex >> 8) & 255) / 255,
                           blue: CGFloat(hex & 255) / 255,
                           alpha: traits.accessibilityContrast == .high ? 1 : (night ? alpha.1 : alpha.0))
        })
    }
}

struct ToolboxBackdrop: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var solid

    var body: some View {
        ZStack {
            Color.toolboxCanvas
            if !solid {
                LinearGradient(stops: [
                    .init(color: .toolboxMist, location: 0),
                    .init(color: .toolboxMist.opacity(0.48), location: 0.20),
                    .init(color: .clear, location: 0.48)
                ], startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [Color.toolboxGlow.opacity(scheme == .dark ? 0.10 : 0.34), .clear],
                               center: UnitPoint(x: 0.90, y: 0.14), startRadius: 0, endRadius: 210)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct PanelSurface: ViewModifier {
    let radius: CGFloat
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let dark = scheme == .dark
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background {
                shape.fill(solid ? Color(uiColor: .secondarySystemGroupedBackground) : .toolboxSurface)
                    .overlay {
                        shape.strokeBorder(LinearGradient(
                            colors: [.white.opacity(dark ? 0.18 : 0.96), .white.opacity(dark ? 0.045 : 0.26)],
                            startPoint: .top, endPoint: .bottom), lineWidth: 0.7)
                    }
                    .overlay {
                        if contrast == .increased { shape.strokeBorder(.primary.opacity(0.38)) }
                    }
                    .shadow(color: .black.opacity(dark ? 0.08 : 0.032), radius: 10, x: 0, y: 4)
            }
    }
}

extension View {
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
