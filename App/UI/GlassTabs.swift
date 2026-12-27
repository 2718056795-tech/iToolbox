import SwiftUI

/// Page-level exclusive choices use the system segmented control so iOS 26
/// can draw its native Liquid Glass material. A custom capsule background
/// would replace that material with an opaque fill. Accessibility sizes and
/// rows that cannot fit the segments use the system menu instead.
struct GlassTabs<Value: Hashable>: View {
    private let label: String
    @Binding private var selection: Value
    private let options: [Value]
    private let names: [String]
    private let identifiers: [String?]

    @Environment(\.dynamicTypeSize) private var typeSize

    init(_ label: String, selection: Binding<Value>, options: [Value],
         title: (Value) -> String, identifier: ((Value) -> String)? = nil) {
        self.label = label
        _selection = selection
        self.options = options
        names = options.map(title)
        identifiers = options.map { identifier?($0) }
    }

    @ViewBuilder var body: some View {
        if typeSize.isAccessibilitySize {
            menu
        } else {
            ViewThatFits(in: .horizontal) {
                segmented
                menu
            }
        }
    }

    private var segmented: some View {
        picker
            .pickerStyle(.segmented)
            .accessibilityLabel(Text(verbatim: label))
    }

    private var menu: some View {
        picker
            .pickerStyle(.menu)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .accessibilityLabel(Text(verbatim: label))
    }

    private var picker: some View {
        Picker(label, selection: $selection) {
            ForEach(Array(options.indices), id: \.self) { index in
                Text(verbatim: names[index])
                    .tag(options[index])
                    .accessibilityIdentifier(identifiers[index] ?? names[index])
            }
        }
    }
}
