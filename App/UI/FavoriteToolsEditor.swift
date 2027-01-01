import SwiftUI

/// Manage the one shared menu without saving interim edits. A device may not
/// support every tool the user pinned in a different build (for example NFC).
@MainActor
struct FavoriteToolsEditor: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("document.pinned") private var stored = ""
    @State private var selection: [Tool]
    private let groups: [Tool.FileRow]

    init(stored: String) {
        let groups = Tool.favoriteGroups
        let available = Set(groups.flatMap(\.tools))
        self.groups = groups
        _selection = State(initialValue: Tool.favorites(stored).filter { available.contains($0) })
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if selection.isEmpty {
                        Text(tr("从下方添加工具，两个标签页共用同一份清单。",
                                "Add tools below. Files and Tools share the same list."))
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(selection, id: \.self) { tool in
                            Label(tool.info.name, systemImage: tool.info.symbol)
                                .frame(minHeight: 36)
                                .accessibilityIdentifier("pinned-" + tool.rawValue)
                        }
                        .onMove { selection.move(fromOffsets: $0, toOffset: $1) }
                        .onDelete { selection.remove(atOffsets: $0) }
                    }
                } header: {
                    Text(tr("常用工具", "Favorites"))
                }
                ForEach(groups) { row in
                    let available = row.tools.filter { !selection.contains($0) }
                    if !available.isEmpty {
                        Section(row.title) {
                            ForEach(available, id: \.self) { tool in
                                Button {
                                    selection.append(tool)
                                } label: {
                                    Label {
                                        Text(tool.info.name).foregroundStyle(.primary)
                                    } icon: {
                                        Image(systemName: "plus.circle.fill")
                                    }
                                    .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel(tr("添加", "Add") + " " + tool.info.name)
                                .accessibilityIdentifier("add-pin-" + tool.rawValue)
                            }
                        }
                    }
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle(tr("编辑常用工具", "Edit Favorites"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("取消", "Cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("完成", "Done")) {
                        stored = Tool.updatedPins(selection, replacing: stored, available: Set(groups.flatMap(\.tools)))
                        dismiss()
                    }
                    .accessibilityIdentifier("save-favorites")
                }
            }
        }
        .tint(Color.toolboxTint)
    }
}

extension Tool {
    @MainActor
    static var favoriteGroups: [FileRow] {
        var seen = Set<Tool>()
        let source = fileRows + toolRows + [FileRow(tr("副本整理", "Local copies"), tools: copyTools)] + pdfGroups
        return source.compactMap { row in
            let items = row.tools.filter { seen.insert($0).inserted }
            return items.isEmpty ? nil : FileRow(row.title, tools: items)
        }
    }

    /// Keep unknown and unavailable keys in place. Only visible pins are
    /// reordered. A legacy key that maps to a second visible pin is collapsed.
    static func updatedPins(_ selection: [Tool], replacing stored: String, available: Set<Tool>) -> String {
        var inserted = Set<Tool>()
        var edited = selection.filter { available.contains($0) && inserted.insert($0).inserted }.makeIterator()
        var replaced = Set<Tool>()
        var result: [String] = []
        for raw in stored.split(separator: ",").map(String.init) {
            guard let current = favorites(raw).first, available.contains(current) else {
                result.append(raw)
                continue
            }
            if replaced.insert(current).inserted, let next = edited.next() { result.append(next.rawValue) }
        }
        while let next = edited.next() { result.append(next.rawValue) }
        return result.joined(separator: ",")
    }
}
