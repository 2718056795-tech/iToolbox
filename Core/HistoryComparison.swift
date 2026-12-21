import Foundation

struct ChargeMatch: Identifiable {
    enum Mode: String, CaseIterable {
        case charger = "充电头"
        case cable = "线材"
    }

    let candidate: ChargeEntry
    let differences: [String]
    var id: UUID { candidate.id }

    static func ranked(for base: ChargeEntry, among records: [ChargeEntry], mode: Mode) -> [ChargeMatch] {
        guard base.input.seconds > 0 else { return [] }
        return records.compactMap { other -> ChargeMatch? in
            guard base.id != other.id, other.input.seconds > 0 else { return nil }
            let a = base.note.trimmingCharacters(in: .whitespacesAndNewlines)
            let b = other.note.trimmingCharacters(in: .whitespacesAndNewlines)
            let labelsDiffer = !a.isEmpty && !b.isEmpty && a != b
            let modelsDiffer = base.identity != nil && other.identity != nil && base.identity != other.identity
            switch mode {
            case .charger:
                guard labelsDiffer || modelsDiffer else { return nil }
            case .cable:
                let left = base.cable.trimmingCharacters(in: .whitespacesAndNewlines)
                let right = other.cable.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !left.isEmpty, !right.isEmpty, left != right, !modelsDiffer, a == b,
                      !a.isEmpty || (base.identity != nil && base.identity == other.identity) else { return nil }
            }
            var differences: [String] = []
            if let s1 = base.initialLevel, let s2 = other.initialLevel,
               let e1 = base.finalLevel, let e2 = other.finalLevel {
                if abs(s1 - s2) > 5 || abs(e1 - e2) > 5 { differences.append("电量差异较大") }
            } else {
                differences.append("电量未知")
            }
            if let s1 = base.initialTemperature, let s2 = other.initialTemperature,
               let e1 = base.finalTemperature, let e2 = other.finalTemperature {
                if abs(s1 - s2) > 3 || abs(e1 - e2) > 3 { differences.append("温度差异较大") }
            } else {
                differences.append("温度未知")
            }
            if base.load == .unknown || other.load == .unknown {
                differences.append("使用负载未知")
            } else if base.load != other.load {
                differences.append("使用负载不同")
            }
            let duration = max(base.input.seconds, other.input.seconds)
            if abs(base.input.seconds - other.input.seconds) > duration * 0.2 {
                differences.append("有效时长差异较大")
            }
            if min(base.input.seconds, other.input.seconds) < 60 {
                differences.append("有效采样不足一分钟")
            }
            if mode == .charger && (base.cable.isEmpty || base.cable != other.cable) {
                differences.append("线材不同或未知")
            }
            return ChargeMatch(candidate: other, differences: differences)
        }.sorted {
            if $0.differences.count != $1.differences.count {
                return $0.differences.count < $1.differences.count
            }
            return $0.candidate.start > $1.candidate.start
        }
    }
}
