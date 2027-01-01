// Adapted from MiniWatts AdapterView, Copyright 2026 ZhaoHe Studio (Apache-2.0).
// Chinese, text-first presentation with separate contract, menu and reported
// power, redacted serial, no cell power or inference of brand from a profile.
import SwiftUI

struct AdapterView: View {
    let reading: PowerReading
    @Binding var note: String
    let sessionID: UUID?
    let connected: Bool
    let estimate: PathEstimate?
    let limitedRail: Bool
    @State private var diagnosticOpen = false
    @Environment(\.dashboardMotionEnabled) private var motion
    @ScaledMetric(relativeTo: .largeTitle) private var inputSize: CGFloat = 72

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if connected {
                    input
                    Panel { summary }
                    Panel { handshake }
                    Panel { profiles }
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(reading.externalConnected == nil ? "供电状态未知" : "未检测到外部供电")
                            .font(.title2.weight(.semibold))
                            .accessibilityAddTraits(.isHeader)
                        hint(reading.externalConnected == nil ? "等待系统确认供电状态。"
                             : "接入充电器后，可查看握手信息、端口档位和手机实际输入。")
                    }
                    .padding(.horizontal, 4)
                    .padding(.vertical, 20)
                }
                if reading.externalConnected != nil { Panel { rails } }
                if connected { Panel { connection } }
                if connected, let sessionID {
                    Panel {
                        heading("本次充电备注")
                        LiveNoteField(note: $note)
                            .id(sessionID)
                        hint("备注随本次监测记录更新。可在充电历史核对保存状态。")
                    }
                }
                Panel { diagnostics }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 28)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(ToolboxBackdrop())
        .navigationTitle("充电头")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var input: some View {
        let fontSize = min(inputSize, 104)
        return VStack(alignment: .leading, spacing: 2) {
            Text("手机端输入").font(.headline).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(number(reading.watts))
                    .font(.system(size: fontSize, weight: .medium))
                    .tracking(-fontSize * 0.025)
                    .monospacedDigit()
                    .foregroundStyle(reading.watts == nil ? Color.secondary : Color.primary)
                    .rollingDigits(reading.watts)
                Text("W").font(.system(size: fontSize * 0.42, weight: .medium)).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.75)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("手机端输入功率")
        .accessibilityValue(reading.watts.map { "\(number($0)) 瓦" } ?? "暂无读数")
    }

    @ViewBuilder private var summary: some View {
        let negotiated = unit(reading.negotiatedWatts, "W")
        let advertised = unit(reading.advertisedWatts, "W")
        let reported = unit(reading.reportedWatts, "W")
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 8) {
                stamp("本次协商上限", negotiated, alignment: .leading)
                Spacer(minLength: 0)
                stamp("端口最高公布档", advertised, alignment: .center)
                Spacer(minLength: 0)
                stamp("适配器上报功率", reported, alignment: .trailing)
            }
            VStack(spacing: 0) {
                row("本次协商上限", negotiated)
                row("端口最高公布档", advertised)
                row("适配器上报功率", reported, last: true)
            }
        }
        if !limitedRail, let input = reading.watts,
           let ceiling = reading.reportedWatts ?? reading.negotiatedWatts, ceiling > 0 {
            let ratio = input / ceiling
            let label = reading.reportedWatts == nil ? "占协商上限" : "占上报功率"
            Divider()
            field(label, unit(ratio * 100, "%", 0))
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.toolboxWell)
                    Capsule().fill(Color.toolboxTint)
                        .frame(width: proxy.size.width * CGFloat(min(1, ratio)))
                }
            }
            .frame(height: 8)
            .animation(motion ? .easeInOut(duration: 0.32) : nil, value: ratio)
            .accessibilityHidden(true)
            if ratio < 0.75 { hint(headroom) }
        } else if limitedRail {
            hint("该机型大功率充电时可能只读到部分输入。暂停估算利用率和线路电阻。")
        } else if reading.watts == nil {
            hint(reading.connection == "无线" ? "无线充电常缺少输入电流，无法计算实测功率。"
                 : "缺少可靠的输入电压或电流，无法计算实测功率。")
        }
        hint("上报功率来自系统的 Watts 字段。端口档位和协商上限均不能代表充电器的额定总功率。")
    }

    private func stamp(_ title: String, _ value: String?, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 4) {
            Text(title).font(.footnote).foregroundStyle(.secondary)
            Text(value ?? "—").font(.body.weight(.semibold)).monospacedDigit()
                .foregroundStyle(value == nil ? Color.secondary : Color.primary)
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }

    private var headroom: String {
        let state = ProcessInfo.processInfo.thermalState
        if state == .serious || state == .critical { return "当前系统热压力较高，iOS 可能正在限制充电电流。" }
        if reading.connection == "无线" { return "无线输入还受线圈位置和温度影响。" }
        return "充电策略、端口共享和连接状态都可能影响实际输入。"
    }

    @ViewBuilder private var handshake: some View {
        heading("握手信息")
        if reading.deviceName == nil && reading.manufacturer == nil && reading.model == nil {
            hint("未识别品牌与型号")
        }
        AdapterHandshake(reading: reading)
        hint("无法确认的字段显示为“—”。序列号仅在前台临时显示，不保存到历史或报告。")
    }

    @ViewBuilder private var profiles: some View {
        HStack(alignment: .firstTextBaseline) {
            heading("端口公布的档位")
            Spacer(minLength: 8)
            Text("\(reading.profiles.count) 档")
                .font(.subheadline).monospacedDigit().foregroundStyle(.secondary).fixedSize()
        }
        if reading.profiles.isEmpty {
            hint("没有读取到 USB PD 档位。无线或旧式充电器可能只提供协商上限。")
        }
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(reading.profiles.enumerated()), id: \.offset) { entry in
                let profile = entry.element
                let active = profile.index != nil && profile == reading.selected
                VStack(alignment: .leading, spacing: 4) {
                    field(pair(profile), unit(profile.watts, "W"), active: active)
                    if active {
                        Text("当前选中").font(.subheadline.weight(.medium)).foregroundStyle(Color.toolboxTint)
                    }
                }
                .padding(.vertical, 10)
                .frame(minHeight: 52)
                .animation(motion ? .easeInOut(duration: 0.24) : nil, value: active)
                Divider()
            }
            row("选中档位索引", reading.selected?.index.map { String($0) }, last: true)
        }
        hint("选中档位表示可提供的上限，手机实际协商的电流可能更低。")
    }

    @ViewBuilder private var rails: some View {
        heading("实时输入电源轨")
        rail("USB 有线输入", reading.usbVolts, reading.usbAmps)
        Divider()
        rail("无线输入", reading.wirelessVolts, reading.wirelessAmps)
        hint("同一路径的电压 × 电流。两路不会相加，缺失电流时不以协商值替代。")
    }

    private func rail(_ name: String, _ voltage: Double?, _ current: Double?) -> some View {
        let watts = voltage.flatMap { v in current.map { v * $0 } }.flatMap { (0...240).contains($0) ? $0 : nil }
        return VStack(alignment: .leading, spacing: 4) {
            field(name, unit(watts, "W"))
            Text("\(number(voltage, 2)) V × \(number(current, 2)) A")
                .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
        }
    }

    @ViewBuilder private var connection: some View {
        heading("线材与连接")
        if reading.connection == "无线" {
            hint("无线供电无法通过手机输入端测量线材压降。")
        } else if !limitedRail, reading.connection == "有线", reading.watts != nil,
                  let contract = reading.contract, let volts = reading.volts,
                  let amps = reading.amps, amps >= 0.15 {
            let drop = contract.volts - volts
            let single = drop / amps * 1000
            let resistance = estimate?.milliohms ?? ((1...5000).contains(single) ? single : nil)
            VStack(spacing: 0) {
                row("路径电阻估算", unit(resistance, "mΩ", 0))
                row("相对协商电压的压降", unit(drop, "V", 2))
                row("路径损耗估算", unit(resistance.map { $0 * amps * amps / 1000 }, "W", 2))
                row("占协商电流", unit(100 * amps / contract.amps, "%", 0), last: true)
            }
            if let estimate {
                hint("根据 \(estimate.sampleCount) 个样本拟合，电流跨度 \(number(estimate.currentSpread, 2)) A，拟合优度 \(number(estimate.fitQuality, 2))。")
            } else {
                hint("电流变化不足或样本较少时，按单次压降 ÷ 电流粗估。参考电压来自协商，压降过小或异常时无法可靠估算。")
            }
            if drop / contract.volts >= 0.05 && amps / contract.amps < 0.6 {
                hint("端口电压偏低，电流也明显低于协商值。建议在温度和负载相近时，用同一充电头换线对比。")
            }
            hint("估算包含电源调节、两端接点和线材的共同影响。不能据此判断线材真伪。")
        } else {
            hint("需要可靠的有线输入读数、协商数据及至少 0.15 A 的电流。")
        }
    }

    private var diagnostics: some View {
        DisclosureGroup(isExpanded: $diagnosticOpen) {
            VStack(alignment: .leading, spacing: 12) {
                VStack(spacing: 0) {
                    row("握手数据接口", connected ? reading.source : nil)
                    row("适配器接口", reading.hasAdapterAPI ? "已加载" : "不可用")
                    row("输入与温度传感器", reading.hidServices.map { "发现 \($0) 个服务" }, last: true)
                }
                hint("功率等级来自 AdapterPowerTier，档位来自 UsbHvcMenu，选中项按 UsbHvcHvcIndex 匹配。协商上限仅用 Voltage 或 AdapterVoltage 与 Current 计算。")
                hint("IOHID 有线读取 VQ0u 与 IQ0u，无线读取 VQ1u 与 IQ1u。连接方式依据 IsWireless 或独立电源轨判断，必要时参考有效 USB PD 档位与手机接口。沙盒可能限制这些私有接口。")
            }.padding(.top, 10)
        } label: {
            heading("读取诊断")
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.headline).foregroundStyle(.primary).accessibilityAddTraits(.isHeader)
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.subheadline).foregroundStyle(.secondary)
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func number(_ value: Double?, _ digits: Int = 1) -> String {
        value?.formatted(.number.precision(.fractionLength(0...digits))) ?? "—"
    }

    private func unit(_ value: Double?, _ name: String, _ digits: Int = 1) -> String? {
        value.map { number($0, digits) + " " + name }
    }

    private func pair(_ profile: PowerProfile) -> String {
        "\(number(profile.volts, 3)) V × \(number(profile.amps, 3)) A"
    }
}

private struct LiveNoteField: View {
    @Binding var note: String
    @State private var overflow: ChargeAnnotationInput?

    var body: some View {
        // Keep the full edit in the field even when the model keeps only its prefix.
        let text = Binding(
            get: { overflow?.text ?? note },
            set: { value in
                let input = ChargeAnnotationInput(value, for: .liveNote)
                overflow = input.exceedsLimit ? input : nil
                note = value
            }
        )
        AnnotationLimitView(input: overflow ?? ChargeAnnotationInput(note, for: .liveNote))
        TextField("输入便于区分的名称", text: text)
            .textFieldStyle(.plain)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(minHeight: 48)
            .background(Color.toolboxWell, in: Capsule())
            .submitLabel(.done)
            .autocorrectionDisabled()
    }
}

struct AdapterHandshake: View {
    let reading: PowerReading
    var compact = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        VStack(spacing: 0) {
            handshakeRow("名称", reading.deviceName)
            handshakeRow("制造商", reading.manufacturer)
            handshakeRow("型号", reading.model)
            handshakeRow("序列号", phase == .active ? reading.serial : nil).privacySensitive()
            handshakeRow("功率等级", reading.powerTier.map { String($0) })
            handshakeRow("协商档位", reading.contractLabel)
            handshakeRow("连接方式", reading.transport(deviceIdentifier: Monitor.deviceIdentifier), last: true)
        }
    }

    private func handshakeRow(_ title: String, _ value: String?, last: Bool = false) -> some View {
        row(title, value, minimumHeight: compact ? 44 : 52, last: last)
    }
}

@MainActor
private func row(_ title: String, _ value: String?, minimumHeight: CGFloat = 52, last: Bool = false) -> some View {
    field(title, value)
        .padding(.vertical, 10)
        .frame(minHeight: minimumHeight)
        .overlay(alignment: .bottom) { if !last { Divider() } }
}

@MainActor
private func field(_ title: String, _ value: String?, active: Bool = false) -> some View {
    let label = Text(title).foregroundStyle(active ? Color.primary : Color.secondary)
    let content = Text(verbatim: value ?? "—").foregroundStyle(value == nil ? Color.secondary : Color.primary)
    return ViewThatFits(in: .horizontal) {
        HStack(alignment: .firstTextBaseline) {
            label.fixedSize()
            Spacer(minLength: 12)
            content.fixedSize()
        }
        VStack(alignment: .leading, spacing: 4) {
            label.font(.subheadline)
            content.fixedSize(horizontal: false, vertical: true)
        }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .font(.body.weight(active ? .semibold : .regular))
    .monospacedDigit()
    .accessibilityElement(children: .combine)
}
