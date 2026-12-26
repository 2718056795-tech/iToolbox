import SwiftUI

struct CADLayers: View {
    let model: CADScene.Details
    @Binding var visibility: CADVisibility
    @Binding var transparent: Bool
    let wireframe: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        NavigationStack {
            List {
                if !model.groups.isEmpty && model.layerCount > 1 {
                    Section {
                        ForEach(model.groups) { group in
                            layer([group.id], id: "curve-\(group.id)") {
                                curveLabel(group)
                            }
                        }
                        if model.raySegments > 0 && model.rayIDs.count < model.layerCount {
                            Button {
                                visibility.showOnly(model.rayIDs, total: model.layerCount)
                            } label: {
                                Label("只看光线", systemImage: "rays")
                            }
                            .accessibilityIdentifier("cad-rays-only")
                        }
                    } header: {
                        Text("独立曲线")
                    } footer: {
                        Text("光线按文件中的分组显示。至少保留一项可见。")
                    }
                }
                if model.transparentParts > 0 && !wireframe {
                    Section {
                        Toggle("使用文件透明度", isOn: $transparent)
                            .accessibilityIdentifier("cad-transparency")
                    }
                }
                if !model.names.isEmpty && model.layerCount > 1 {
                    Section {
                        if !model.groups.isEmpty && model.names.count > 1 {
                            layer(Array(model.names.indices), id: "bodies") {
                                Label("显示零件", systemImage: "cube")
                            }
                        }
                        ForEach(model.names.indices, id: \.self) { i in
                            layer([i], id: "body-\(i)") {
                                HStack(spacing: 12) {
                                    Text("\(i + 1)").font(.subheadline).monospacedDigit()
                                        .foregroundStyle(.secondary)
                                    Text(verbatim: model.names[i])
                                }
                            }
                        }
                    } header: {
                        let shown = model.names.indices.filter { !visibility.hidden.contains($0) }.count
                        Text("零件 · \(shown) / \(model.names.count)")
                    }
                }
            }
            .toolboxList()
            .navigationTitle("图层").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("全部显示") { visibility.showAll() }
                        .disabled(visibility.hidden.isEmpty)
                        .accessibilityIdentifier("cad-show-all")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                        .accessibilityIdentifier("cad-layers-done")
                }
            }
        }
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func curveLabel(_ group: CADScene.CurveLayer) -> some View {
        let title = group.isRay ? "光线 · \(group.count) 段" : "辅助曲线 · \(group.count) 条"
        return Label {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: title)
                if !group.name.isEmpty {
                    Text(verbatim: group.name).font(.footnote).foregroundStyle(.secondary)
                }
            }
        } icon: {
            Image(systemName: group.isRay ? "rays" : "point.topleft.down.to.point.bottomright.curvepath")
                .foregroundStyle(Color.toolboxTint)
        }
    }

    private func layer<Content: View>(_ ids: [Int], id: String,
                                     @ViewBuilder label: () -> Content) -> some View {
        CADLayerToggle(ids: ids, total: model.layerCount, visibility: $visibility, label: label())
            .accessibilityIdentifier("cad-layer-\(id)")
    }
}

struct CADLayerToggle<Content: View>: View {
    let ids: [Int]
    let total: Int
    @Binding var visibility: CADVisibility
    let label: Content

    var body: some View {
        Toggle(isOn: Binding(get: { visibility.showingAny(ids) },
                             set: { visibility.set(ids, visible: $0, total: total) })) {
            label
        }
        .frame(minHeight: 44)
        .disabled(visibility.showingAny(ids) && !visibility.canHide(ids, total: total))
    }
}
