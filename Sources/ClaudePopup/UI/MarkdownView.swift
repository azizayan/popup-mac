import SwiftUI

struct MarkdownView: View {
    let text: String

    var body: some View {
        let blocks = MarkdownBlock.parse(text)
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .prose(let content):
                    Text(Self.attributedProse(content))
                        .font(.system(size: 13))
                        .foregroundColor(.primary)
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)

                case .code(let language, let code):
                    VStack(alignment: .leading, spacing: 4) {
                        if let language, !language.isEmpty {
                            Text(language)
                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                .foregroundColor(.secondary)
                        }
                        ScrollView(.horizontal, showsIndicators: false) {
                            Text(code)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundColor(.primary)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: true, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.primary.opacity(0.06))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(Color.primary.opacity(0.08), lineWidth: 0.5)
                    )
                }
            }
        }
    }

    private static func attributedProse(_ raw: String) -> AttributedString {
        let lines = raw.components(separatedBy: "\n")
        var result = AttributedString()

        for (index, line) in lines.enumerated() {
            if index > 0 {
                result.append(AttributedString("\n"))
            }

            let trimmedLeading = line.drop(while: { $0 == " " })
            if trimmedLeading.hasPrefix("### ") {
                let heading = String(trimmedLeading.dropFirst(4))
                var attr = inlineAttributed(heading)
                attr.font = .system(size: 13.5, weight: .semibold)
                result.append(attr)
            } else if trimmedLeading.hasPrefix("## ") {
                let heading = String(trimmedLeading.dropFirst(3))
                var attr = inlineAttributed(heading)
                attr.font = .system(size: 14, weight: .semibold)
                result.append(attr)
            } else if trimmedLeading.hasPrefix("# ") {
                let heading = String(trimmedLeading.dropFirst(2))
                var attr = inlineAttributed(heading)
                attr.font = .system(size: 15, weight: .bold)
                result.append(attr)
            } else if trimmedLeading.hasPrefix("- ") || trimmedLeading.hasPrefix("* ") {
                let indentCount = line.count - trimmedLeading.count
                let indent = String(repeating: " ", count: indentCount)
                let body = String(trimmedLeading.dropFirst(2))
                result.append(AttributedString("\(indent)• "))
                result.append(inlineAttributed(body))
            } else {
                result.append(inlineAttributed(line))
            }
        }

        return result
    }

    private static func inlineAttributed(_ string: String) -> AttributedString {
        guard !string.isEmpty else { return AttributedString() }
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace
        )
        if let parsed = try? AttributedString(markdown: string, options: options) {
            return parsed
        }
        return AttributedString(string)
    }
}

private enum MarkdownBlock {
    case prose(String)
    case code(language: String?, content: String)

    static func parse(_ input: String) -> [MarkdownBlock] {
        let normalized = input.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: "\n")

        var blocks: [MarkdownBlock] = []
        var proseLines: [String] = []
        var codeLines: [String] = []
        var inCodeBlock = false
        var codeLanguage: String?

        func flushProse() {
            guard !proseLines.isEmpty else { return }
            let joined = proseLines.joined(separator: "\n")
                .trimmingCharacters(in: CharacterSet.newlines)
            if !joined.isEmpty {
                blocks.append(.prose(joined))
            }
            proseLines.removeAll()
        }

        func flushCode() {
            let joined = codeLines.joined(separator: "\n")
            blocks.append(.code(language: codeLanguage, content: joined))
            codeLines.removeAll()
            codeLanguage = nil
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                if inCodeBlock {
                    flushCode()
                    inCodeBlock = false
                } else {
                    flushProse()
                    inCodeBlock = true
                    let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                    codeLanguage = lang.isEmpty ? nil : lang
                }
            } else if inCodeBlock {
                codeLines.append(line)
            } else {
                proseLines.append(line)
            }
        }

        if inCodeBlock {
            flushCode()
        } else {
            flushProse()
        }

        if blocks.isEmpty && !input.isEmpty {
            blocks.append(.prose(input))
        }

        return blocks
    }
}
