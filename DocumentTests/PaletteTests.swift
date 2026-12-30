import UIKit
import XCTest

@testable import iToolbox

final class PaletteTests: XCTestCase {
    // WCAG relative luminance in sRGB, after compositing any translucent
    // foreground (e.g. secondary text) over the actual resolved surface.
    private struct RGB {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0

        init(_ color: UIColor, _ traits: UITraitCollection) {
            let resolved = color.resolvedColor(with: traits)
            XCTAssertTrue(resolved.getRed(&r, green: &g, blue: &b, alpha: &a))
        }

        func luminance(over background: RGB) -> Double {
            func linear(_ color: CGFloat, _ base: CGFloat) -> Double {
                let c = Double(color * a + base * (1 - a))
                return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(r, background.r) + 0.7152 * linear(g, background.g)
                 + 0.0722 * linear(b, background.b)
        }
    }

    func testContrastInLightDarkAndElevatedSurfaces() {
        var worst: [String: Double] = [:]
        for appearance in [UIUserInterfaceStyle.light, .dark] {
            for level in [UIUserInterfaceLevel.base, .elevated] {
                for contrast in [UIAccessibilityContrast.normal, .high] {
                    let traits = UITraitCollection { traits in
                        traits.userInterfaceStyle = appearance
                        traits.userInterfaceLevel = level
                        traits.accessibilityContrast = contrast
                    }
                    func check(_ role: String, _ foreground: UIColor, _ background: UIColor, _ minimum: Double) {
                        let bg = RGB(background, traits)
                        XCTAssertEqual(bg.a, 1)
                        let ink = RGB(foreground, traits).luminance(over: bg)
                        let base = bg.luminance(over: bg)
                        let ratio = (max(ink, base) + 0.05) / (min(ink, base) + 0.05)
                        worst[role] = min(worst[role] ?? .infinity, ratio)
                        XCTAssertGreaterThanOrEqual(ratio, minimum, "\(role) on \(background) for \(traits)")
                    }
                    for surface in [ToolboxPalette.canvas, ToolboxPalette.surface, ToolboxPalette.well] {
                        check("detail", ToolboxPalette.detail, surface, 4.5)
                        check("link", ToolboxPalette.tint, surface, 4.5)
                    }
                    check("button", .white, ToolboxPalette.action, 4.5)
                    check("plot", ToolboxPalette.power, ToolboxPalette.surface, 3)
                    for category in ToolboxCategory.allCases {
                        check("category-solid-\(category)", .white, category.solidFill, contrast == .high ? 4.5 : 3.0)
                        for surface in [ToolboxPalette.canvas, ToolboxPalette.surface, ToolboxPalette.well] {
                            check("category-fg-\(category)", category.badgeForeground, surface, 4.5)
                        }
                    }
                }
            }
        }
        print("Minimum palette contrast ratios:", worst)
    }

    @MainActor
    func testToolSymbolsAreAvailable() {
        for tool in Tool.allEntries + Tool.copyTools + Tool.pdfGroups.flatMap(\.tools) {
            XCTAssertNotNil(UIImage(systemName: tool.info.symbol), tool.info.name)
        }
        for tabSymbol in ["bolt.fill", "folder.fill", "wrench.and.screwdriver.fill"] {
            XCTAssertNotNil(UIImage(systemName: tabSymbol), tabSymbol)
        }
    }

    @MainActor
    func testAppearanceApplyResetsWindowAndControllerBackToSystem() {
        XCTAssertEqual(AppAppearance.interfaceStyle(for: 0), .unspecified)
        XCTAssertEqual(AppAppearance.interfaceStyle(for: 1), .light)
        XCTAssertEqual(AppAppearance.interfaceStyle(for: 2), .dark)
        XCTAssertEqual(AppAppearance.interfaceStyle(for: 99), .unspecified)

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let root = UIViewController()
        let child = UIViewController()
        root.addChild(child)
        root.overrideUserInterfaceStyle = .light
        child.overrideUserInterfaceStyle = .dark
        window.rootViewController = root

        AppAppearance.apply(1, to: window)
        XCTAssertEqual(window.overrideUserInterfaceStyle, .light)
        XCTAssertEqual(root.overrideUserInterfaceStyle, .unspecified)
        XCTAssertEqual(child.overrideUserInterfaceStyle, .unspecified)

        AppAppearance.apply(0, to: window)
        XCTAssertEqual(window.overrideUserInterfaceStyle, .unspecified)
        XCTAssertEqual(root.overrideUserInterfaceStyle, .unspecified)
        XCTAssertEqual(child.overrideUserInterfaceStyle, .unspecified)

        AppAppearance.apply(2, to: window)
        XCTAssertEqual(window.overrideUserInterfaceStyle, .dark)

        AppAppearance.apply(0, to: window)
        XCTAssertEqual(window.overrideUserInterfaceStyle, .unspecified)
    }
}
