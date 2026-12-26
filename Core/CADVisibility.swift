/// A file assigns indices to solids first, then to independent curve groups.
/// Names can repeat, and are deliberately never used as identity.
struct CADVisibility: Equatable {
    private(set) var hidden: Set<Int> = []

    func showingAny(_ ids: [Int]) -> Bool {
        ids.contains { !hidden.contains($0) }
    }

    func canHide(_ ids: [Int], total: Int) -> Bool {
        guard !ids.isEmpty, ids.allSatisfy((0..<total).contains) else { return false }
        if ids.count == 1 { return hidden.count + 1 < total }
        return hidden.union(ids).count < total
    }

    mutating func set(_ ids: [Int], visible: Bool, total: Int) {
        if visible { hidden.subtract(ids) }
        else if canHide(ids, total: total) { hidden.formUnion(ids) }
    }

    mutating func showOnly(_ ids: [Int], total: Int) {
        guard !ids.isEmpty, ids.allSatisfy((0..<total).contains) else { return }
        hidden = Set(0..<total).subtracting(ids)
    }

    mutating func showAll() { hidden.removeAll() }
}
