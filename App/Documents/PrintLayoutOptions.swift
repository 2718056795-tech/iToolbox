import SwiftUI

struct PrintLayoutOptions: View {
    let tool: DocumentTool
    @Binding var layout: PrintLayoutSettings

    var body: some View {
        switch tool {
        case .insertBlank: blanks
        case .runningTitle: titles
        case .nUp, .uniformPaper: sheets
        case .monochrome: tones
        case .oddEven: split
        default: EmptyView()
        }
        Section {
            if tool != .monochrome {
                Toggle(tr("全部正文转为图像", "Convert all body pages to images"), isOn: $layout.imageOnly)
                    .accessibilityIdentifier("layout-image-only")
                if layout.imageOnly {
                    Text(tr("只输出可见版面，原文不可选，最长边最多 2400 像素。",
                            "Only the visible page is rendered. Source text becomes unselectable. Long edge up to 2400 px."))
                } else {
                    Text(tr("未裁剪页保留文字层，可能含隐藏文字。裁剪页只输出可见区域的图像，原文不可选。",
                            "Uncropped pages retain the text layer, including any hidden text. Cropped pages use the visible image only, without selectable text."))
                }
            }
            Text(tr("每份 PDF 独立处理。打印副本不保留书签，不能用于涂销。遇到批注、链接或表单会停止。",
                    "Each PDF is processed separately. Print copies omit bookmarks. This tool does not redact. Annotations, links or forms stop export."))
                .font(.footnote).foregroundStyle(.secondary)
        } header: {
            Text(tr("打印副本", "Print copy"))
        }
    }

    private var blanks: some View {
        Section {
            Picker(tr("插入位置", "Insert"), selection: $layout.insertion) {
                Text(tr("最前面", "At the start")).tag(PrintLayoutSettings.Insertion.start)
                Text(tr("指定页之前", "Before a page")).tag(PrintLayoutSettings.Insertion.before)
                Text(tr("指定页之后", "After a page")).tag(PrintLayoutSettings.Insertion.after)
                Text(tr("最后面", "At the end")).tag(PrintLayoutSettings.Insertion.end)
                Text(tr("每页之后", "After every page")).tag(PrintLayoutSettings.Insertion.afterEach)
            }.accessibilityIdentifier("layout-insertion")
            if layout.insertion == .before || layout.insertion == .after {
                LabeledContent(tr("原页码", "Source page")) {
                    TextField("1", value: $layout.page, format: .number.grouping(.never))
                        .keyboardType(.numberPad).multilineTextAlignment(.trailing)
                        .accessibilityIdentifier("layout-page")
                }
            }
            Stepper(tr("每次插入 \(layout.blankCount) 页", "Insert \(layout.blankCount) at a time"),
                    value: $layout.blankCount, in: 1...(PDFBook.limit - 1))
                .accessibilityIdentifier("layout-blank-count")
            Toggle(tr("跟随相邻原页尺寸", "Match the reference page"), isOn: $layout.matchPage)
            if !layout.matchPage { paperControls }
        } header: {
            Text(tr("空白页", "Blank pages"))
        } footer: {
            Text(tr("按原文件从第 1 页开始计数。插入后每份文件不得超过 \(PDFBook.limit) 页。",
                    "Count from page 1 of each original. Each output can have up to \(PDFBook.limit) pages."))
        }
    }

    private var titles: some View {
        Section {
            TextField(tr("页眉文字", "Header"), text: $layout.header)
                .autocorrectionDisabled().accessibilityIdentifier("layout-header")
            if !layout.header.isEmpty { alignment(tr("页眉对齐", "Header alignment"), $layout.headerAlignment) }
            TextField(tr("页脚文字", "Footer"), text: $layout.footer)
                .autocorrectionDisabled().accessibilityIdentifier("layout-footer")
            if !layout.footer.isEmpty { alignment(tr("页脚对齐", "Footer alignment"), $layout.footerAlignment) }
            if layout.footer.isEmpty {
                Button(tr("在页脚插入页码和总页数", "Add page number and total to footer")) {
                    layout.footer = "{page} / {pages}"
                }.accessibilityIdentifier("layout-add-page-count")
            }
            Stepper(tr("字号 \(layout.fontSize) 磅", "Type size \(layout.fontSize) pt"),
                    value: $layout.fontSize, in: 8...24)
            Toggle(tr("跳过封面", "Skip cover"), isOn: $layout.skipCover)
        } header: {
            Text(tr("页眉与页脚", "Headers and footers"))
        } footer: {
            Text(tr("各限一行，最多 \(PrintLayout.titleLimit) 字符。{page} 是原页码，{pages} 是原总页数，均含封面。正文等比缩小，给文字留出空间。",
                    "One line each, up to \(PrintLayout.titleLimit) characters. {page} and {pages} count the cover. Body pages shrink proportionally to leave room."))
        }
    }

    private func alignment(_ name: String, _ selection: Binding<PrintLayoutSettings.Alignment>) -> some View {
        Picker(name, selection: selection) {
            Text(tr("居左", "Left")).tag(PrintLayoutSettings.Alignment.left)
            Text(tr("居中", "Center")).tag(PrintLayoutSettings.Alignment.center)
            Text(tr("居右", "Right")).tag(PrintLayoutSettings.Alignment.right)
        }.pickerStyle(.segmented).accessibilityLabel(name)
    }

    @ViewBuilder private var paperControls: some View {
        Picker(tr("纸张", "Paper"), selection: $layout.paper) {
            ForEach(PrintLayoutSettings.Paper.allCases, id: \.self) { paper in
                Text(paper.rawValue).tag(paper)
            }
        }.accessibilityIdentifier("layout-paper")
        Picker(tr("纸张方向", "Orientation"), selection: $layout.orientation) {
            Text(tr("自动", "Automatic")).tag(PrintLayoutSettings.Orientation.automatic)
            Text(tr("纵向", "Portrait")).tag(PrintLayoutSettings.Orientation.portrait)
            Text(tr("横向", "Landscape")).tag(PrintLayoutSettings.Orientation.landscape)
        }.accessibilityIdentifier("layout-orientation")
    }

    @ViewBuilder private var sheets: some View {
        if tool == .nUp {
            Section {
                Picker(tr("每张页数", "Pages per sheet"), selection: $layout.pagesPerSheet) {
                    ForEach(PrintLayout.counts, id: \.self) { count in Text("\(count)").tag(count) }
                }.pickerStyle(.segmented).accessibilityIdentifier("layout-n-up")
                Picker(tr("排列顺序", "Page order"), selection: $layout.byColumn) {
                    Text(tr("先向右，再向下", "Across, then down")).tag(false)
                    Text(tr("先向下，再向右", "Down, then across")).tag(true)
                }
                Stepper(tr("间距 \(layout.gapMM) 毫米", "Gap \(layout.gapMM) mm"), value: $layout.gapMM, in: 0...20)
                Toggle(tr("绘制分格线", "Draw cell borders"), isOn: $layout.borders)
            } header: {
                Text(tr("合并排版", "Page grid"))
            } footer: {
                Text(tr("按原页顺序填格，末张不足时其余位置留空。",
                        "Pages stay in order. Unused positions on the last sheet stay blank."))
            }
        }
        Section {
            paperControls
            Stepper(tr("边距 \(layout.marginMM) 毫米", "Margin \(layout.marginMM) mm"), value: $layout.marginMM, in: 0...30)
            Toggle(tr("允许放大小页面", "Enlarge smaller pages"), isOn: $layout.enlarge)
            PrintLayoutDiagram(settings: layout, nUp: tool == .nUp)
        } header: {
            Text(tr("目标纸张", "Output paper"))
        } footer: {
            Text(tr("示意图以纵向原页为例。自动方向按每份文件的首张原页和分格数确定，整份文件使用同一方向。页面等比居中，不裁边。",
                    "Example with portrait input. Automatic orientation uses the first page and grid for the whole file. Pages fit without stretching or cropping."))
        }
    }

    private var tones: some View {
        Section {
            Picker(tr("转换方式", "Conversion"), selection: $layout.tone) {
                Text(tr("灰度", "Grayscale")).tag(PrintLayoutSettings.Tone.grayscale)
                Text(tr("纯黑白", "Binary")).tag(PrintLayoutSettings.Tone.binary)
            }.pickerStyle(.segmented).accessibilityIdentifier("layout-tone")
            if layout.tone == .binary {
                Stepper(tr("黑白阈值 \(layout.threshold)", "Threshold \(layout.threshold)"),
                        value: $layout.threshold, in: 1...254)
                Slider(value: Binding(get: { Double(layout.threshold) }, set: { layout.threshold = Int($0) }),
                       in: 1...254, step: 1)
                    .accessibilityLabel(tr("黑白阈值", "Threshold")).accessibilityIdentifier("layout-threshold")
                Text(tr("像素亮度低于阈值时变黑。提高阈值可保留更多浅色笔迹，也会加深底纹。",
                        "Pixels below the threshold turn black. Raising it keeps more faint marks and background detail."))
            }
        } header: {
            Text(tr("黑白化", "Black and white"))
        } footer: {
            Text(tr("灰度保留明暗层次。两种方式均生成图像 PDF，原文不可选，最长边最多 2400 像素。请核对浅色笔迹。",
                    "Grayscale preserves shading. Both modes produce image PDFs without selectable text, up to 2400 px on the long edge. Check faint marks."))
        }
    }

    private var split: some View {
        Section {
            Picker(tr("保留页面", "Keep pages"), selection: $layout.parity) {
                Text(tr("分别导出奇数页和偶数页", "Split into odd and even files")).tag(PrintLayoutSettings.Parity.both)
                Text(tr("仅奇数页", "Odd pages only")).tag(PrintLayoutSettings.Parity.odd)
                Text(tr("仅偶数页", "Even pages only")).tag(PrintLayoutSettings.Parity.even)
            }.accessibilityIdentifier("layout-parity")
            if layout.parity != .odd {
                Toggle(tr("偶数页倒序", "Reverse even pages"), isOn: $layout.reverseEven)
                Text(layout.reverseEven ? "6 → 4 → 2" : "2 → 4 → 6")
                    .monospacedDigit().foregroundStyle(.secondary)
            }
        } header: {
            Text(tr("奇偶页分离", "Odd and even pages"))
        } footer: {
            Text(tr("每份文件从第 1 页算起，封面是奇数页。分别导出时奇数页在前，单页文件只生成奇数页。",
                    "Each file starts at 1, including the cover. When splitting, odd pages come first. One-page files produce only the odd copy."))
        }
    }
}

/// Preview the same physical cells and reading order used for export.
private struct PrintLayoutDiagram: View {
    let settings: PrintLayoutSettings
    let nUp: Bool

    private var sample: PrintLayout.Sheet? {
        let count = nUp && PrintLayout.counts.contains(settings.pagesPerSheet) ? settings.pagesPerSheet : 1
        let pages = Array(repeating: CGSize(width: 420, height: 595), count: count)
        return try? PrintLayout.plan(nUp ? .nUp : .uniformPaper, pages: pages, settings: settings).first?.sheets.first
    }

    var body: some View {
        if let sample {
            Canvas { context, size in
                let scale = min(size.width / sample.size.width, size.height / sample.size.height)
                guard scale.isFinite, scale > 0 else { return }
                context.translateBy(x: (size.width - sample.size.width * scale) / 2, y: 0)
                context.scaleBy(x: scale, y: scale)
                let paper = Path(CGRect(origin: .zero, size: sample.size))
                context.fill(paper, with: .color(.white))
                context.stroke(paper, with: .color(.gray), lineWidth: 1 / scale)
                for item in sample.placements {
                    context.fill(Path(item.rect), with: .color(.blue.opacity(0.14)))
                    if let frame = item.border {
                        context.stroke(Path(frame), with: .color(.gray), lineWidth: 0.7 / scale)
                    }
                    let font = min(item.rect.height, item.rect.width) * 0.32
                    let label = Text("\(item.index + 1)").font(.system(size: font, weight: .medium)).foregroundColor(.black)
                    context.draw(label, at: CGPoint(x: item.rect.midX, y: item.rect.midY))
                }
            }
            .frame(height: 160)
            .accessibilityLabel(tr("纵向原页排版示意", "Layout example for portrait pages"))
            .accessibilityIdentifier("layout-preview")
        } else {
            Text(tr("可用空间不足，请减小边距或间距。", "Reduce the margins or gap to make room."))
                .foregroundStyle(Color.toolboxDanger)
        }
    }
}
