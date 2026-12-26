import SwiftUI

struct LensSectionDrawing {
    let section: LensSection
    let trace: LensTrace
    let selected: Int?
    let selectedObject: Bool
    let selectedImage: Bool
    let full: Bool
    let rayMode: LensRayMode
    let differentiate: Bool
    let highContrast: Bool
    let view: LensViewport

    func draw(in context: GraphicsContext, size: CGSize) {
        let axisY = view.center.y
        var axis = Path()
        axis.move(to: CGPoint(x: 6, y: axisY))
        axis.addLine(to: CGPoint(x: size.width - 6, y: axisY))
        context.stroke(axis, with: .color(.secondary.opacity(0.55)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
        let showImage = full || !section.imageIsOutsideFocus
        let hiddenImage = showImage ? nil : section.profiles.first(where: \.isImage)?.number
        let profiles = full ? section.profiles : section.focusedProfiles

        for element in section.elements where element.back != hiddenImage && element.front != hiddenImage {
            let outline = path(element.outline, close: true)
            let active = selected == element.front || selected == element.back
            context.fill(outline, with: .color(.lensMaterial.opacity(active ? 0.29 : 0.12)))
            context.stroke(outline, with: .color(.lensMaterial.opacity(0.74)),
                           style: StrokeStyle(lineWidth: 1, lineJoin: .round))
        }
        for profile in profiles where !profile.isStandaloneStop && profile.number != selected {
            drawFace(profile, in: context, highlighted: false)
        }
        drawRays(in: context)
        for profile in profiles where profile.stop {
            if let edges = profile.stopOpening {
                drawStop(edges, in: context, highlighted: profile.number == selected)
            }
        }
        if let selected, let profile = profiles.first(where: { $0.number == selected }),
           !profile.isStandaloneStop {
            drawFace(profile, in: context, highlighted: true)
        }
        if let x = section.objectVertex, full || !section.objectIsOutsideFocus {
            drawMarker("物", at: view.point(x, 0), in: context, highlighted: selectedObject, above: true)
        }
        if let x = section.imageVertex, showImage {
            drawMarker("像", at: view.point(x, 0), in: context, highlighted: selectedImage, above: false)
        }
        if !full, section.hasProfilesOutsideFocus, let selected,
           !profiles.contains(where: { $0.number == selected }),
           let profile = section.profiles.first(where: { $0.number == selected && !$0.isImage }) {
            drawDistantPlane("S\(selected)", onLeft: profile.vertex <= section.maxX, above: true,
                             highlighted: true, in: context, size: size)
        } else if !full, section.objectIsOutsideFocus, let vertex = section.objectVertex {
            drawDistantPlane("物面", onLeft: vertex <= section.maxX, above: true, highlighted: selectedObject,
                             in: context, size: size)
        } else if !full, section.hasProfilesOutsideFocus {
            drawDistantPlane("前置面", onLeft: true, above: true, highlighted: false, in: context, size: size)
        }
        if !full, section.imageIsOutsideFocus, let vertex = section.imageVertex {
            drawDistantPlane("像面", onLeft: vertex < section.minX, above: false, highlighted: selectedImage,
                             in: context, size: size)
        }
    }

    private func path(_ points: [LensSection.Point], close: Bool = false) -> Path {
        var result = Path()
        guard let first = points.first else { return result }
        result.move(to: view.point(first))
        for next in points.dropFirst() { result.addLine(to: view.point(next)) }
        if close { result.closeSubpath() }
        return result
    }

    private func drawFace(_ profile: LensSection.Profile, in context: GraphicsContext, highlighted: Bool) {
        let color = highlighted ? Color.lensMaterial : Color.primary.opacity(highContrast ? 0.95 : 0.75)
        // Mechanical shoulders and useful aperture have separate paths. Do not
        // stroke the unused continuation of a sphere or shorten its other face.
        if profile.rimPoints.count > profile.points.count {
            context.stroke(path(profile.rimPoints), with: .color(.lensMaterial.opacity(highlighted ? 1 : 0.74)),
                           style: StrokeStyle(lineWidth: highlighted ? 1.65 : 1, lineJoin: .round))
        }
        context.stroke(path(profile.points), with: .color(color),
                       style: StrokeStyle(lineWidth: highlighted ? 2.6 : 1.08, lineCap: .round, lineJoin: .round))
        if highlighted, let opening = profile.clearOpening {
            for edge in [opening.lower, opening.upper] {
                let p = view.point(edge)
                let dot = Path(ellipseIn: CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6))
                context.fill(dot, with: .color(.lensMaterial))
                context.stroke(dot, with: .color(.toolboxCanvas), lineWidth: 0.9)
            }
        }
    }

    private func drawStop(_ opening: LensSection.Opening, in context: GraphicsContext, highlighted: Bool) {
        var marks = Path()
        for edge in [opening.lower, opening.upper] {
            let p = view.point(edge)
            let shoulder = edge.y < 0 ? 10.0 : -10.0
            marks.move(to: CGPoint(x: p.x, y: p.y + shoulder))
            marks.addLine(to: p)
            marks.move(to: CGPoint(x: p.x - 3.5, y: p.y))
            marks.addLine(to: CGPoint(x: p.x + 3.5, y: p.y))
        }
        context.stroke(marks, with: .color(.lensMaterial),
                       style: StrokeStyle(lineWidth: highlighted ? 3.5 : 2.0, lineCap: .round))
    }

    private func drawRays(in context: GraphicsContext) {
        guard rayMode != .hidden else { return }
        let single = trace.fans.count == 1 || rayMode != .all
        for (index, fan) in trace.fans.enumerated() where rayMode == .all || rayMode == .single(index) {
            let color = LensRayMode.color(index)
            let dashes: [[CGFloat]] = [[], [6, 2], [2, 2], [6, 2, 1, 2], [9, 3]]
            for ray in fan.rays {
                let points = view.rayPath(ray, objectVertex: section.objectVertex)
                guard let start = points.first, points.count > 1 else { continue }
                var line = Path()
                line.move(to: start)
                for point in points.dropFirst() { line.addLine(to: point) }
                let width: CGFloat = (single ? 1.25 : 0.8) + (ray.isChief ? 0.2 : 0) + (highContrast ? 0.3 : 0)
                let style = StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round,
                                        dash: differentiate && !single ? dashes[index % dashes.count] : [])
                context.stroke(line, with: .color(color.opacity(single || highContrast ? 1 : 0.88)), style: style)
            }
        }
    }

    private func drawDistantPlane(
        _ label: String, onLeft: Bool, above: Bool, highlighted: Bool, in context: GraphicsContext, size: CGSize
    ) {
        let color: Color = highlighted ? .lensMaterial : .secondary
        let text = onLeft ? "‹ \(label)" : "\(label) ›"
        context.draw(Text(verbatim: text).font(.caption2.weight(.semibold)).foregroundColor(color),
                     at: CGPoint(x: onLeft ? 8 : size.width - 8, y: above ? 10 : size.height - 10),
                     anchor: onLeft ? .leading : .trailing)
    }

    private func drawMarker(
        _ label: String, at point: CGPoint, in context: GraphicsContext, highlighted: Bool, above: Bool
    ) {
        let color: Color = highlighted ? .lensMaterial : .secondary
        let line = Path { path in
            path.move(to: CGPoint(x: point.x, y: point.y - 6))
            path.addLine(to: CGPoint(x: point.x, y: point.y + 6))
        }
        context.stroke(line, with: .color(color), lineWidth: highlighted ? 2.75 : 1.15)
        context.draw(Text(label).font(.caption2.weight(.semibold)).foregroundColor(color),
                     at: CGPoint(x: point.x, y: point.y + (above ? -15 : 15)))
    }
}

// Keep the optical drawing independent of interface accent colors.
extension Color {
    fileprivate static let lensMaterial = adaptive(0x066E49, 0x64DCAB)

    static func adaptive(_ light: Int, _ dark: Int) -> Color {
        Color(uiColor: UIColor { traits in
            let night = traits.userInterfaceStyle == .dark
            let hex = night ? dark : light
            return UIColor(red: CGFloat((hex >> 16) & 255) / 255,
                           green: CGFloat((hex >> 8) & 255) / 255,
                           blue: CGFloat(hex & 255) / 255,
                           alpha: 1)
        })
    }
}
