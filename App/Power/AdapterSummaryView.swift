import SwiftUI

struct AdapterSummaryView: View {
    let summary: AdapterSummary
    let expanded: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 10) {
            if !typeSize.isAccessibilitySize {
                Image(systemName: summary.wireless ? "dot.radiowaves.left.and.right" : "powerplug")
                    .font(.title2.weight(.medium))
                    .foregroundStyle(summary.connected ? Color.toolboxPower : Color.secondary)
                    .frame(width: 30)
            }

            if typeSize.isAccessibilitySize {
                stacked
            } else {
                ViewThatFits(in: .horizontal) {
                    row(title: summary.title)
                    if summary.shortTitle != summary.title { row(title: summary.shortTitle) }
                    row(title: summary.shortTitle, shorten: true)
                    stacked
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                .rotationEffect(.degrees(expanded ? 90 : 0))
                .foregroundStyle(.tertiary)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    // Keep measurements intact. A long reported name is available in full
    // in the disclosure and to VoiceOver; only that name may be truncated.
    private func row(title: String, shorten: Bool = false) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                if shorten {
                    // Size this candidate from the voltage/current row, not
                    // the ideal width of a potentially 100-character name.
                    Text(verbatim: title).font(.headline).foregroundStyle(.primary)
                        .lineLimit(1).truncationMode(.middle)
                        .frame(minWidth: 0, idealWidth: 1, maxWidth: .infinity, alignment: .leading)
                } else {
                    Text(verbatim: title).font(.headline).foregroundStyle(.primary).fixedSize()
                }
                Text(verbatim: summary.detail).font(.subheadline).monospacedDigit()
                    .foregroundStyle(Color.toolboxDetail).fixedSize()
            }
            if !shorten { Spacer(minLength: 0) }
            if let metric = summary.metric {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(verbatim: metric.label).font(.footnote).foregroundStyle(Color.toolboxDetail)
                    Text(verbatim: metric.value).font(.body.weight(.semibold))
                        .monospacedDigit().foregroundStyle(.primary)
                }
                .fixedSize()
            }
        }
    }

    private var stacked: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: summary.title).font(.headline).foregroundStyle(.primary)
                .lineLimit(typeSize.isAccessibilitySize ? nil : 1).truncationMode(.middle)
            Text(verbatim: summary.detail).font(.subheadline).monospacedDigit().foregroundStyle(Color.toolboxDetail)
            if let metric = summary.metric {
                Text(verbatim: metric.label + " " + metric.value)
                    .font(.subheadline.weight(.medium)).monospacedDigit().foregroundStyle(.primary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
