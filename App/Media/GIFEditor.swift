import SwiftUI

struct GIFEditor: View {
    let url: URL
    let poster: CGImage
    @Binding var trim: GIFTrim
    @State private var seek = ""
    @State private var editingTime = false
    @State private var invalidTime = false

    var body: some View {
        let plan = try? trim.plan()
        let previewTime = trim.previewEnd ? plan?.frames.last?.time ?? trim.start : trim.start
        Panel {
            GIFStill(url: url, poster: poster, time: previewTime)
            ResponsiveRow {
                Text(trim.previewEnd ? "片段末帧" : "片段首帧")
                Spacer(minLength: 4)
                Text(GIFTrim.timestamp(previewTime) + " / " + GIFTrim.timestamp(trim.total))
                    .monospacedDigit()
            }.foregroundStyle(.secondary).font(.footnote)
        }
        Panel {
            rangeControl(start: true)
            rangeControl(start: false)
            Divider()
            ResponsiveRow {
                Text("每秒帧数").font(.subheadline.weight(.medium))
                Picker("每秒帧数", selection: Binding(get: { trim.fps }, set: { trim.setRate($0) })) {
                    ForEach(VideoGIF.frameRates, id: \.self) { rate in
                        Text("\(rate) 帧").tag(rate)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("gif-rate")
            }
            if let plan {
                Text("共 \(plan.frameCount) 帧 · 长边最多 \(plan.maxEdge) 像素")
                    .font(.footnote).foregroundStyle(.secondary).monospacedDigit()
            }
        }
        .alert("输入起点", isPresented: $editingTime) {
            TextField("分:秒或秒数", text: $seek).keyboardType(.numbersAndPunctuation)
            Button("取消", role: .cancel) {}
            Button("定位") {
                if let number = GIFTrim.parse(seek), number <= trim.startLimit + 0.005 {
                    trim.moveStart(number)
                    invalidTime = false
                } else {
                    invalidTime = true
                }
            }
        } message: {
            Text("最晚可从 \(GIFTrim.timestamp(trim.startLimit)) 开始。可输入 1:23.5 或 83.5。")
        }
    }

    @ViewBuilder private func rangeControl(start: Bool) -> some View {
        let value = start ? trim.start : trim.length
        let minValue = start ? 0 : min(0.1, trim.lengthLimit)
        let maxValue = start ? trim.startLimit : trim.lengthLimit
        let token = start ? "gif-start" : "gif-length"
        let label = start ? "起点" : "时长"
        let seconds = "\(decimal(value, digits: 2)) 秒"
        let handle = Binding<Double>(
            get: { start ? trim.start : trim.length },
            set: { position in
                if start { trim.moveStart(position); invalidTime = false }
                else { trim.resize(position) }
            }
        )
        VStack(spacing: 0) {
            ResponsiveRow {
                Text(label).font(.subheadline.weight(.medium))
                Spacer(minLength: 4)
                if start {
                    Button {
                        seek = GIFTrim.timestamp(trim.start)
                        editingTime = true
                    } label: {
                        Label(GIFTrim.timestamp(trim.start), systemImage: "pencil")
                            .frame(minHeight: 44)
                    }
                    .accessibilityLabel("输入起点")
                    .accessibilityValue(seconds)
                    .accessibilityIdentifier("gif-set-start")
                } else {
                    Text(seconds).frame(minHeight: 44)
                }
            }
            .monospacedDigit()
            if maxValue - minValue > 0.0001 {
                HStack(spacing: 4) {
                    Button { handle.wrappedValue = value - 0.1 } label: {
                        Image(systemName: "minus.circle").frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonRepeatBehavior(.enabled)
                    .accessibilityLabel(start ? "起点提前 0.1 秒" : "缩短 0.1 秒")
                    .accessibilityIdentifier(token + "-less")
                    .disabled(value <= minValue + 1e-9)
                    Slider(value: handle, in: minValue...maxValue) { Text(label) }
                        .accessibilityValue(Text(seconds))
                        .accessibilityIdentifier(token + "-slider")
                    Button { handle.wrappedValue = value + 0.1 } label: {
                        Image(systemName: "plus.circle").frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonRepeatBehavior(.enabled)
                    .accessibilityLabel(start ? "起点推后 0.1 秒" : "延长 0.1 秒")
                    .accessibilityIdentifier(token + "-more")
                    .disabled(value >= maxValue - 1e-9)
                }
            }
            if start && invalidTime {
                Text("请输入有效的起点，最晚为 \(GIFTrim.timestamp(trim.startLimit))。")
                    .font(.footnote).foregroundStyle(.orange)
            }
        }
    }
}

private struct GIFStill: View {
    let url: URL
    let poster: CGImage
    let time: Double
    @State private var image: CGImage?
    @State private var error: String?

    var body: some View {
        Color.toolboxWell
            .frame(height: 196)
            .overlay {
                if let error {
                    Text(error).font(.footnote).padding()
                } else if let image {
                    Image(image, scale: 1, label: Text("所选画面"))
                        .resizable().scaledToFit().privacySensitive()
                } else {
                    ProgressView()
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .task(id: time) {
                if time == 0 {
                    image = poster
                    error = nil
                    return
                }
                do {
                    // Coalesce rapid drags. A slow seek must not replace a newer frame.
                    if image != nil { try await Task.sleep(for: .milliseconds(75)) }
                    let frame = try await MediaVideo.gifPreview(url, at: time)
                    try Task.checkCancellation()
                    image = frame
                    error = nil
                } catch {
                    if !Task.isCancelled { self.error = error.localizedDescription }
                }
            }
    }
}
