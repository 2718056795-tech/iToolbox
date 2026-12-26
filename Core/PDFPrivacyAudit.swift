import Foundation

/// Offline privacy checklist for one PDF. The app fills this from PDFKit.
/// Linux tests feed the same fields directly, so no document text is stored.
enum PDFPrivacyAudit {
    enum Risk: String, Equatable, Sendable {
        case low, medium, high

        var label: String {
            switch self {
            case .low: return "低"
            case .medium: return "中"
            case .high: return "高"
            }
        }
    }

    enum Kind: String, Equatable, Sendable, CaseIterable {
        case author, title, subject, keywords, creator, producer
        case created, modified, annotations, links, forms
    }

    struct Snapshot: Equatable, Sendable {
        var author = ""
        var title = ""
        var subject = ""
        var keywords = ""
        var creator = ""
        var producer = ""
        var created = ""
        var modified = ""
        var annotationCount = 0
        var linkCount = 0
        var formFieldCount = 0

        init(author: String = "", title: String = "", subject: String = "", keywords: String = "",
             creator: String = "", producer: String = "", created: String = "", modified: String = "",
             annotationCount: Int = 0, linkCount: Int = 0, formFieldCount: Int = 0) {
            self.author = author
            self.title = title
            self.subject = subject
            self.keywords = keywords
            self.creator = creator
            self.producer = producer
            self.created = created
            self.modified = modified
            self.annotationCount = max(0, annotationCount)
            self.linkCount = max(0, linkCount)
            self.formFieldCount = max(0, formFieldCount)
        }
    }

    struct Finding: Equatable, Sendable, Identifiable {
        var kind: Kind
        var title: String
        var detail: String
        var exposed: Bool
        var risk: Risk
        var id: String { kind.rawValue }
    }

    struct Report: Equatable, Sendable {
        var findings: [Finding]
        var risk: Risk
        var exposedCount: Int

        var markdown: String {
            var lines = [
                "# PDF 隐私体检",
                "",
                "风险等级：\(risk.label)",
                "暴露项：\(exposedCount)",
                ""
            ]
            for finding in findings {
                let mark = finding.exposed ? "有" : "无"
                lines.append("- \(finding.title)：\(mark)。\(finding.detail)")
            }
            return lines.joined(separator: "\n")
        }
    }

    struct ScrubSummary: Equatable, Sendable {
        var before: Report
        var after: Report
        var clearedCount: Int

        var confirmation: String {
            if clearedCount == 0 {
                return "没有可清除的隐私字段。"
            }
            return "已清除 \(clearedCount) 项隐私字段。"
        }
    }

    static func audit(_ snapshot: Snapshot) -> Report {
        let findings = Kind.allCases.map { finding($0, in: snapshot) }
        let exposed = findings.filter(\.exposed)
        return Report(findings: findings, risk: risk(of: exposed), exposedCount: exposed.count)
    }

    static func compare(before: Snapshot, after: Snapshot) -> ScrubSummary {
        let left = audit(before)
        let right = audit(after)
        let cleared = left.findings.filter(\.exposed).filter { finding in
            right.findings.first { $0.kind == finding.kind }?.exposed != true
        }.count
        return ScrubSummary(before: left, after: right, clearedCount: cleared)
    }

    private static func finding(_ kind: Kind, in snapshot: Snapshot) -> Finding {
        switch kind {
        case .author:
            return text(kind, "作者", snapshot.author, risk: .high)
        case .title:
            return text(kind, "标题", snapshot.title, risk: .medium)
        case .subject:
            return text(kind, "主题", snapshot.subject, risk: .medium)
        case .keywords:
            return text(kind, "关键词", snapshot.keywords, risk: .medium)
        case .creator:
            return text(kind, "创建软件", snapshot.creator, risk: .low)
        case .producer:
            return text(kind, "修改软件", snapshot.producer, risk: .low)
        case .created:
            return text(kind, "创建时间", snapshot.created, risk: .low)
        case .modified:
            return text(kind, "修改时间", snapshot.modified, risk: .low)
        case .annotations:
            return count(kind, "批注", snapshot.annotationCount, unit: "条", risk: .high)
        case .links:
            return count(kind, "外链", snapshot.linkCount, unit: "个", risk: .medium)
        case .forms:
            return count(kind, "表单字段", snapshot.formFieldCount, unit: "个", risk: .high)
        }
    }

    private static func text(_ kind: Kind, _ title: String, _ value: String, risk: Risk) -> Finding {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return Finding(kind: kind, title: title, detail: "未写入。", exposed: false, risk: .low)
        }
        return Finding(kind: kind, title: title, detail: trimmed, exposed: true, risk: risk)
    }

    private static func count(_ kind: Kind, _ title: String, _ value: Int, unit: String, risk: Risk) -> Finding {
        if value <= 0 {
            return Finding(kind: kind, title: title, detail: "没有\(title)。", exposed: false, risk: .low)
        }
        return Finding(kind: kind, title: title, detail: "\(value) \(unit)", exposed: true, risk: risk)
    }

    private static func risk(of exposed: [Finding]) -> Risk {
        if exposed.contains(where: { $0.risk == .high }) { return .high }
        if exposed.contains(where: { $0.risk == .medium }) { return .medium }
        return .low
    }
}
