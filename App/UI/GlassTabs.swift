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
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast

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
        let width = idealWidth
        let strong = contrast == .increased
        return GlassTabButtons(names: names, identifiers: identifiers, selected: selected,
                               rtl: direction == .rightToLeft, fontSize: fontSize, minimumWidth: width,
                               motion: motion && !reduceMotion, solid: solid, highContrast: strong) { index in
            guard enabled, options.indices.contains(index), selection != options[index] else { return }
            selection = options[index]
        }
        .frame(minWidth: width, maxWidth: .infinity)
        .frame(height: max(44, ceil(fontSize * 1.5) + 16))
        .background {
            Capsule()
                .fill(Color(uiColor: .systemGray5))
                .overlay {
                    if strong {
                        Capsule().strokeBorder(.primary.opacity(0.65), lineWidth: 1)
                    }
                }
                .padding(.vertical, 3)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: label))
    }
}

// Keep continuous motion in a single view. Moving the finger never re-evaluates
// the enclosing form or asks the STEP renderer to switch modes.
private struct GlassTabButtons: UIViewRepresentable {
    let names: [String]
    let identifiers: [String?]
    let selected: Int
    let rtl: Bool
    let fontSize: CGFloat
    let minimumWidth: CGFloat
    let motion: Bool
    let solid: Bool
    let highContrast: Bool
    let choose: (Int) -> Void

    func makeUIView(context: Context) -> TabButtonRow { TabButtonRow(frame: .zero) }

    func updateUIView(_ row: TabButtonRow, context: Context) {
        row.configure(self, enabled: context.environment.isEnabled)
    }

    static func dismantleUIView(_ row: TabButtonRow, coordinator: ()) {
        row.stop()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: TabButtonRow, context: Context) -> CGSize? {
        let width = proposal.width ?? minimumWidth
        return CGSize(width: width.isFinite ? max(minimumWidth, width) : minimumWidth,
                      height: max(44, ceil(fontSize * 1.5) + 16))
    }
}

/// The selected segment uses either a single system material or an opaque fill.
private final class TabLens: UIView {
    private let glass = UIVisualEffectView(effect: nil)
    private var lifted = false
    private var animated = true

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        if #available(iOS 26.0, *) {
            glass.cornerConfiguration = .capsule()
        }
        addSubview(glass)
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(_ style: GlassTabButtons, enabled: Bool, strong: Bool, traits: UITraitCollection) {
        animated = style.motion
        let gray: UIColor = strong || !enabled ? .systemGray3 : .systemGray2
        let fill: UIColor = traits.userInterfaceStyle == .dark ? gray.resolvedColor(with: traits) : .white
        if #available(iOS 26.0, *), enabled, !style.solid, !strong {
            let effect = UIGlassEffect(style: .regular)
            effect.tintColor = fill.withAlphaComponent(0.8)
            glass.effect = effect
            backgroundColor = .clear
        } else {
            glass.effect = nil
            backgroundColor = fill
        }
        layer.borderWidth = strong ? 1.5 : 0.5
        layer.borderColor = UIColor.label.resolvedColor(with: traits)
            .withAlphaComponent(strong ? 0.85 : 0.3).cgColor
        if !animated || !enabled { lift(false, immediately: true) }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        glass.frame = bounds
        layer.cornerRadius = bounds.height / 2
    }

    func lift(_ pressed: Bool, immediately: Bool = false) {
        let active = pressed && animated
        guard active != lifted || immediately else { return }
        lifted = active
        let scale = 1 + min(0.055, 5 / max(1, bounds.width))
        let next = active ? CGAffineTransform(scaleX: scale, y: 1.12) : .identity
        if immediately || !animated {
            layer.removeAllAnimations()
            transform = next
        } else {
            UIView.animate(withDuration: active ? 0.17 : 0.28, delay: 0,
                           usingSpringWithDamping: active ? 0.88 : 0.8, initialSpringVelocity: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.transform = next
            }
        }
    }
}

private final class TabButtonRow: UIStackView {
    private var configuration: GlassTabButtons?
    private var slide: TabSlide?
    private let lens = TabLens(frame: .zero)
    private lazy var horizontalPan = UIPanGestureRecognizer(target: self, action: #selector(scrub(_:)))
    private var clock: CADisplayLink?
    private var spring = Spring(duration: 0.26, bounce: 0.12)
    private var started: CFTimeInterval = 0
    private var initialOffset = 0.0
    private var initialVelocity = 0.0
    private var position = 0.0
    private var goal = 0.0
    private var colors: [UIColor] = []
    private var lastSize = CGSize.zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        axis = .horizontal
        distribution = .fillEqually
        alignment = .fill
        spacing = 0
        isAccessibilityElement = false
        addSubview(lens)
        horizontalPan.maximumNumberOfTouches = 1
        horizontalPan.cancelsTouchesInView = true
        addGestureRecognizer(horizontalPan)
        registerForTraitChanges(UITraitCollection.systemTraitsAffectingColorAppearance) {
            (row: TabButtonRow, _: UITraitCollection) in
            row.updateColors()
        }
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(_ value: GlassTabButtons, enabled: Bool) {
        let old = configuration
        configuration = value
        let rebuild = old?.names != value.names || old?.rtl != value.rtl || old?.identifiers != value.identifiers
        let restyle = old?.solid != value.solid || old?.highContrast != value.highContrast ||
                      old?.motion != value.motion || old?.fontSize != value.fontSize ||
                      isUserInteractionEnabled != enabled
        let changed = old?.selected != value.selected
        // A binding may reject a requested mode. Reconcile on the next
        // update, but never pull a lens out of an active drag.
        guard rebuild || restyle || changed || (slide == nil && goal != Double(value.selected)) else { return }
        if rebuild || restyle || changed && slide != nil { stop() }
        semanticContentAttribute = value.rtl ? .forceRightToLeft : .forceLeftToRight
        isUserInteractionEnabled = enabled
        if arrangedSubviews.count != value.names.count {
            for view in arrangedSubviews { view.removeFromSuperview() }
            for index in value.names.indices {
                let button = UIButton(type: .custom)
                button.tag = index
                button.titleLabel?.adjustsFontSizeToFitWidth = true
                button.titleLabel?.minimumScaleFactor = 0.9
                button.addTarget(self, action: #selector(pressed(_:)), for: [.touchDown, .touchDragEnter])
                button.addTarget(self, action: #selector(released), for: [.touchCancel, .touchDragExit, .touchUpOutside])
                button.addTarget(self, action: #selector(tapped(_:)), for: .primaryActionTriggered)
                addArrangedSubview(button)
            }
            sendSubviewToBack(lens)
        }
        for (index, view) in arrangedSubviews.enumerated() {
            guard let button = view as? UIButton else { continue }
            if restyle || rebuild {
                button.setTitle(value.names[index], for: .normal)
                button.titleLabel?.font = .systemFont(ofSize: value.fontSize, weight: .semibold)
                button.isEnabled = enabled
                button.accessibilityIdentifier = value.identifiers[index]
            }
            button.isSelected = index == value.selected
            if button.isSelected {
                button.accessibilityTraits.insert(.selected)
            } else {
                button.accessibilityTraits.remove(.selected)
            }
        }
        if restyle || rebuild {
            position = Double(value.selected)
            goal = position
            setNeedsLayout()
            updateColors()
        } else if goal != Double(value.selected) {
            settle(at: Double(value.selected))
        }
    }

    // Rebuild the cached ramp and resolved border without interrupting a drag.
    private func updateColors() {
        guard let style = configuration else { return }
        let enabled = isUserInteractionEnabled
        let strong = style.highContrast || traitCollection.accessibilityContrast == .high
        lens.configure(style, enabled: enabled, strong: strong, traits: traitCollection)
        let label = UIColor.label.resolvedColor(with: traitCollection)
        let (idle, selected): (CGFloat, CGFloat)
        if enabled {
            (idle, selected) = (strong ? 1 : 0.72, 1)
        } else {
            (idle, selected) = strong ? (0.8, 0.9) : (0.56, 0.72)
        }
        colors = (0...64).map { step in
            label.withAlphaComponent(idle + (selected - idle) * CGFloat(step) / 64)
        }
        drawLens()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let step = bounds.width / CGFloat(max(arrangedSubviews.count, 1))
        let size = CGSize(width: max(1, step - 4), height: max(1, bounds.height - 10))
        if lastSize != bounds.size || lens.bounds.size != size {
            lastSize = bounds.size
            stop()
            lens.bounds.size = size
        }
        placeLens()
    }

    private func placeLens() {
        guard let value = configuration else { return }
        let fraction = (CGFloat(position) + 0.5) / CGFloat(value.names.count)
        let center = CGPoint(x: bounds.width * (value.rtl ? 1 - fraction : fraction), y: bounds.midY)
        if lens.center != center { lens.center = center }
    }

    private func drawLens() {
        placeLens()
        guard !colors.isEmpty else { return }
        for (index, view) in arrangedSubviews.enumerated() {
            guard let button = view as? UIButton else { continue }
            let weight = TabSlide.weight(for: index, at: position)
            let color = colors[Int((weight * 64).rounded())]
            let state: UIControl.State = button.isEnabled ? .normal : button.state
            if button.titleColor(for: state) !== color {
                button.setTitleColor(color, for: state)
            }
        }
    }

    // The drag itself has no spring lag. Only a pickup gap or the distance
    // remaining on release is animated, starting from the last visible frame.
    private func settle(at target: Double, velocity: Double = 0, pickup: Bool = false) {
        goal = target
        initialOffset = position - target
        initialVelocity = max(-6, min(6, velocity))
        guard configuration?.motion == true, window != nil, abs(initialOffset) > 0.0001 else {
            finishMotion()
            return
        }
        started = CACurrentMediaTime()
        spring = pickup ? Spring(duration: 0.14, bounce: 0) : Spring(duration: 0.28, bounce: 0.15)
        if clock == nil {
            let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
            link.add(to: .main, forMode: .common)
            clock = link
        }
    }

    @objc private func tick(_ display: CADisplayLink) {
        let elapsed = max(0, display.targetTimestamp - started)
        guard elapsed < (slide == nil ? 0.42 : 0.22) else {
            finishMotion()
            return
        }
        let residual = spring.value(fromValue: initialOffset, toValue: 0.0,
                                    initialVelocity: initialVelocity, time: elapsed)
        move(to: goal + residual)
    }

    private func move(to point: Double) {
        let limit = Double(max(0, arrangedSubviews.count - 1))
        position = min(limit, max(0, point))
        drawLens()
    }

    private func finishMotion() {
        clock?.invalidate()
        clock = nil
        move(to: goal)
    }

    func stop() {
        slide = nil
        lens.lift(false, immediately: true)
        goal = Double(configuration?.selected ?? 0)
        finishMotion()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { stop() }
    }

    @objc private func pressed(_ button: UIButton) {
        if button.isSelected { lens.lift(true) }
    }

    @objc private func released() {
        if slide == nil { lens.lift(false) }
    }

    @objc private func tapped(_ button: UIButton) {
        guard slide == nil else { return }
        lens.lift(false)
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
            let gesture = TabSlide(count: config.names.count, selected: config.selected,
                                   start: Double(start), reversed: config.rtl)
            slide = gesture
            lens.lift(true)
            settle(at: gesture.position(at: fraction), pickup: true)
        case .changed:
            guard let slide else { return }
            let next = slide.position(at: fraction)
            let delta = next - goal
            goal = next
            move(to: clock == nil ? next : position + delta)
        case .ended:
            guard let slide else { return }
            let velocity = Double(pan.velocity(in: self).x / bounds.width)
            let finish = slide.target(at: fraction, velocity: velocity)
            self.slide = nil
            lens.lift(false)
            settle(at: Double(finish), velocity: velocity * Double(config.names.count) * (config.rtl ? -1 : 1))
            config.choose(finish)
        case .failed, .cancelled:
            slide = nil
            lens.lift(false)
            settle(at: Double(config.selected))
        default:
            break
        }
    }
}
