import SwiftUI
import UIKit

/// Native buttons keep the whole row tappable. The glass lens moves while
/// tracking, and only releasing the finger commits a single mode change.
struct GlassTabs<Value: Hashable>: View {
    private let label: String
    @Binding private var selection: Value
    private let options: [Value]
    private let names: [String]
    private let identifiers: [String?]

    @Environment(\.layoutDirection) private var direction
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.isEnabled) private var enabled
    @Environment(\.dashboardMotionEnabled) private var motion
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .subheadline) private var fontSize: CGFloat = 15
    @State private var dragPosition: Double?

    init(_ label: String, selection: Binding<Value>, options: [Value],
         title: (Value) -> String, identifier: ((Value) -> String)? = nil) {
        self.label = label
        _selection = selection
        self.options = options
        names = options.map(title)
        identifiers = options.map { identifier?($0) }
    }

    private var selected: Int { options.firstIndex(of: selection) ?? 0 }

    // Avoid truncating labels or reducing a hit target below 44 points.
    private var idealWidth: CGFloat {
        let font = UIFont.systemFont(ofSize: fontSize, weight: .semibold)
        let longest = names.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        return max(44, ceil(longest) + 12) * CGFloat(options.count)
    }

    @ViewBuilder var body: some View {
        if !options.isEmpty {
            if typeSize.isAccessibilitySize {
                menu
            } else {
                ViewThatFits(in: .horizontal) {
                    tabs
                    menu
                }
            }
        }
    }

    private var menu: some View {
        Picker(label, selection: $selection) {
            ForEach(Array(options.indices), id: \.self) { index in
                Text(verbatim: names[index]).tag(options[index])
            }
        }
        .pickerStyle(.menu)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    }

    private var tabs: some View {
        let position = dragPosition ?? Double(selected)
        let rtl = direction == .rightToLeft
        let animate = motion && !reduceMotion && dragPosition == nil
        let preview = Int(position.rounded())
        let width = idealWidth
        return GlassTabButtons(names: names, identifiers: identifiers, selected: selected, preview: preview,
                               rtl: rtl, fontSize: fontSize, minimumWidth: width,
                               track: { dragPosition = $0 },
                               choose: { index in
                                   guard enabled, options.indices.contains(index) else { return }
                                   if options[index] != selection { selection = options[index] }
                               })
            .frame(minWidth: width, maxWidth: .infinity)
            .frame(height: max(44, ceil(fontSize * 1.5) + 16))
            .background {
                GeometryReader { proxy in
                    let step = proxy.size.width / CGFloat(options.count)
                    let center = (CGFloat(position) + 0.5) * step
                    GlassTabTrack()
                    GlassTabLens(isDragging: dragPosition != nil)
                        .frame(width: max(1, step - 4), height: max(1, proxy.size.height - 4))
                        .position(x: rtl ? proxy.size.width - center : center, y: proxy.size.height / 2)
                        .animation(animate ? .snappy(duration: 0.24) : nil, value: position)
                }
                .padding(.vertical, 3)
                .environment(\.layoutDirection, .leftToRight)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .opacity(enabled ? 1 : 0.46)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text(verbatim: label))
            .onChange(of: options) { dragPosition = nil }
            .onChange(of: enabled) { if !enabled { dragPosition = nil } }
            .onDisappear { dragPosition = nil }
    }
}

private struct GlassTabTrack: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Capsule()
            .fill(solid ? Color.toolboxWell : Color.primary.opacity(scheme == .dark ? 0.08 : 0.065))
            .overlay {
                Capsule().strokeBorder(.primary.opacity(contrast == .increased ? 0.4 : 0.055),
                                       lineWidth: contrast == .increased ? 1 : 0.5)
            }
    }
}

private struct GlassTabLens: View {
    let isDragging: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dashboardMotionEnabled) private var motion

    private var highContrast: Bool { contrast == .increased }

    @ViewBuilder private var surface: some View {
        if solid || highContrast {
            Capsule().fill(Color(uiColor: .secondarySystemGroupedBackground))
        } else if #available(iOS 26.0, *) {
            Capsule().fill(.white.opacity(scheme == .dark ? 0.06 : 0.46))
                .glassEffect(.clear.tint(Color.toolboxTint.opacity(scheme == .dark ? 0.13 : 0.07)), in: Capsule())
        } else {
            Capsule().fill(.ultraThinMaterial)
                .overlay { Capsule().fill(Color.toolboxTint.opacity(0.08)) }
        }
    }

    var body: some View {
        surface
            .overlay {
                Capsule().strokeBorder(Color.toolboxTint.opacity(highContrast ? 0.9 : 0.23),
                                       lineWidth: highContrast ? 1.75 : 0.65)
            }
            .shadow(color: .black.opacity(solid ? 0 : 0.09), radius: 2, y: 1)
            .scaleEffect(isDragging && motion && !reduceMotion ? 1.04 : 1)
    }
}

/// A horizontal pan competes with neither the surrounding form's vertical
/// scrolling nor the underlying buttons' activation by VoiceOver and keyboard.
private struct GlassTabButtons: UIViewRepresentable {
    let names: [String]
    let identifiers: [String?]
    let selected: Int
    let preview: Int
    let rtl: Bool
    let fontSize: CGFloat
    let minimumWidth: CGFloat
    let track: (Double?) -> Void
    let choose: (Int) -> Void

    func makeUIView(context: Context) -> TabButtonRow { TabButtonRow(frame: .zero) }

    func updateUIView(_ row: TabButtonRow, context: Context) {
        row.configure(self, enabled: context.environment.isEnabled)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: TabButtonRow, context: Context) -> CGSize? {
        let width = proposal.width ?? minimumWidth
        return CGSize(width: width.isFinite ? max(minimumWidth, width) : minimumWidth, height: 44)
    }
}

private final class TabButtonRow: UIStackView {
    private var configuration: GlassTabButtons?
    private var slide: TabSlide?
    private lazy var horizontalPan = UIPanGestureRecognizer(target: self, action: #selector(scrub(_:)))

    override init(frame: CGRect) {
        super.init(frame: frame)
        axis = .horizontal
        distribution = .fillEqually
        alignment = .fill
        spacing = 0
        isAccessibilityElement = false
        horizontalPan.maximumNumberOfTouches = 1
        addGestureRecognizer(horizontalPan)
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(_ value: GlassTabButtons, enabled: Bool) {
        let previous = configuration
        configuration = value
        if previous?.names != value.names || previous?.rtl != value.rtl || !enabled {
            slide = nil
        }
        // The lens updates on every move. Only refresh button titles and
        // accessibility on a real change, keeping the latest closures above.
        if let previous, previous.names == value.names, previous.rtl == value.rtl,
           previous.identifiers == value.identifiers, previous.preview == value.preview,
           previous.selected == value.selected, previous.fontSize == value.fontSize,
           isUserInteractionEnabled == enabled { return }
        semanticContentAttribute = value.rtl ? .forceRightToLeft : .forceLeftToRight
        isUserInteractionEnabled = enabled
        if arrangedSubviews.count != value.names.count {
            for view in arrangedSubviews { view.removeFromSuperview() }
            for index in value.names.indices {
                let button = UIButton(type: .custom)
                button.tag = index
                button.titleLabel?.adjustsFontSizeToFitWidth = true
                button.titleLabel?.minimumScaleFactor = 0.9
                button.addTarget(self, action: #selector(tapped(_:)), for: .touchUpInside)
                addArrangedSubview(button)
            }
        }
        for (index, view) in arrangedSubviews.enumerated() {
            guard let button = view as? UIButton else { continue }
            let active = index == value.preview
            button.setTitle(value.names[index], for: .normal)
            button.setTitleColor(UIColor(active ? Color.toolboxTint : Color.toolboxDetail), for: .normal)
            button.titleLabel?.font = UIFont.systemFont(ofSize: value.fontSize, weight: active ? .semibold : .medium)
            button.isSelected = index == value.selected
            button.isEnabled = enabled
            button.accessibilityIdentifier = value.identifiers[index]
        }
    }

    @objc private func tapped(_ button: UIButton) {
        guard slide == nil else { return }
        configuration?.choose(button.tag)
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === horizontalPan else {
            return super.gestureRecognizerShouldBegin(gestureRecognizer)
        }
        var movement = horizontalPan.translation(in: self)
        if movement == .zero { movement = horizontalPan.velocity(in: self) }
        return bounds.width > 0 && arrangedSubviews.count > 1 &&
            TabSlide.accepts(dx: movement.x, dy: movement.y)
    }

    @objc private func scrub(_ pan: UIPanGestureRecognizer) {
        guard let config = configuration, bounds.width > 0 else { return }
        let x = pan.location(in: self).x
        let fraction = Double(x / bounds.width)
        switch pan.state {
        case .began:
            let start = (x - pan.translation(in: self).x) / bounds.width
            slide = TabSlide(count: config.names.count, selected: config.selected,
                             start: Double(start), reversed: config.rtl)
            config.track(slide?.position(at: fraction))
        case .changed:
            if let slide { config.track(slide.position(at: fraction)) }
        case .ended:
            let finish = slide?.target(at: fraction)
            slide = nil
            config.track(nil)
            if let finish { config.choose(finish) }
        case .failed, .cancelled:
            slide = nil
            config.track(nil)
        default:
            break
        }
    }
}
