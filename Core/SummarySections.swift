import Foundation

/// The generator is supplied by the app's on-device model. Keep the original
/// untouched if any part fails, is empty, or the user cancels.
enum SummarySections {
    enum Failure: LocalizedError {
        case empty, limit, context, noResult

        var errorDescription: String? {
            switch self {
            case .empty: return "请先输入需要整理的正文。"
            case .limit: return "本机摘要最多处理 48,000 个字符或 160 KB 文本，请先选取较短的章节。"
            case .context: return "这段内容超过了本机模型的处理范围，请缩短后重试。"
            case .noResult: return "本机模型没有返回摘要，原文已保留。"
            }
        }
    }

    static func make(_ text: String, progress: Progress,
                     generate: (String) async throws -> String) async throws -> String {
        try Task.checkCancellation()
        guard text.utf8.count <= 160_000, text.count <= 48_000 else { throw Failure.limit }
        var sections = [String]()
        var rest = text[...]
        while !rest.isEmpty {
            let section = rest.prefix(1_200)
            let end = section.lastIndex(where: \.isNewline).flatMap { index in
                section.distance(from: section.startIndex, to: index) > 750 ? section.index(after: index) : nil
            } ?? section.endIndex
            let body = String(rest[..<end])
            if !body.allSatisfy(\.isWhitespace) { sections.append(body) }
            rest = rest[end...]
        }
        guard !sections.isEmpty else { throw Failure.empty }
        progress.totalUnitCount = Int64(sections.count)
        var points = [String]()
        var index = 0
        while index < sections.count {
            try Task.checkCancellation()
            let chunk = sections[index]
            do {
                let response = try await generate(chunk).trimmingCharacters(in: .whitespacesAndNewlines)
                try Task.checkCancellation()
                guard !response.isEmpty else { throw Failure.noResult }
                points.append(response)
                progress.completedUnitCount += 1
                index += 1
            } catch Failure.context where chunk.count > 300 {
                // The token count varies by language. Retry just this section
                // in two fresh sessions, preserving graphemes and source order.
                let split = chunk.index(chunk.startIndex, offsetBy: chunk.count / 2)
                sections[index] = String(chunk[..<split])
                sections.insert(String(chunk[split...]), at: index + 1)
                progress.totalUnitCount += 1
            }
        }
        return "## 本机 AI 摘要\n\n" + points.joined(separator: "\n") + "\n\n---\n\n"
    }
}
