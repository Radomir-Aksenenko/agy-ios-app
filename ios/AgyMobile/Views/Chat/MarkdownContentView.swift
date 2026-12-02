import SwiftUI
import UIKit

enum MarkdownBlock: Identifiable {
    case paragraph(id: Int, text: String)
    case heading(id: Int, level: Int, text: String)
    case code(id: Int, language: String, code: String)
    case bullet(id: Int, text: String)
    case quote(id: Int, text: String)
    case divider(id: Int)

    var id: Int {
        switch self {
        case .paragraph(let id, _),
             .heading(let id, _, _),
             .code(let id, _, _),
             .bullet(let id, _),
             .quote(let id, _),
             .divider(let id):
            return id
        }
    }
}

struct MarkdownContentView: View {
    let text: String
    var isUserBubble: Bool = false

    private var blocks: [MarkdownBlock] {
        Self.parse(text)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(blocks) { block in
                switch block {
                case .heading(_, let level, let content):
                    inlineText(content)
                        .font(headingFont(level))
                        .foregroundStyle(isUserBubble ? .white : .primary)
                        .padding(.top, level == 1 ? 6 : 3)

                case .paragraph(_, let content):
                    inlineText(content)
                        .font(.body)
                        .foregroundStyle(isUserBubble ? .white : .primary)
                        .fixedSize(horizontal: false, vertical: true)

                case .bullet(_, let content):
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•")
                            .font(.body.bold())
                            .foregroundStyle(isUserBubble ? .white.opacity(0.85) : AgyTheme.accent)
                        inlineText(content)
                            .font(.body)
                            .foregroundStyle(isUserBubble ? .white : .primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                case .quote(_, let content):
                    HStack(spacing: 10) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(isUserBubble ? .white.opacity(0.5) : AgyTheme.accent.opacity(0.7))
                            .frame(width: 3)
                        inlineText(content)
                            .font(.callout)
                            .foregroundStyle(isUserBubble ? .white.opacity(0.92) : .secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 2)

                case .divider:
                    Divider().padding(.vertical, 4)

                case .code(_, let language, let code):
                    CodeBlockView(language: language, code: code)
                }
            }
        }
        .textSelection(.enabled)
    }

    private func headingFont(_ level: Int) -> Font {
        switch level {
        case 1: return .title3.bold()
        case 2: return .headline.bold()
        default: return .subheadline.bold()
        }
    }

    private func inlineText(_ raw: String) -> Text {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace
        )
        if let attr = try? AttributedString(markdown: raw, options: options) {
            return Text(attr)
        }
        return Text(raw)
    }

    static func parse(_ source: String) -> [MarkdownBlock] {
        let lines = source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var result: [MarkdownBlock] = []
        var nextID = 0
        var i = 0
        var paragraphLines: [String] = []

        func flushParagraph() {
            guard !paragraphLines.isEmpty else { return }
            let joined = paragraphLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            paragraphLines.removeAll()
            if !joined.isEmpty {
                result.append(.paragraph(id: nextID, text: joined))
                nextID += 1
            }
        }

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.hasPrefix("```") {
                flushParagraph()
                let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                var codeLines: [String] = []
                i += 1
                while i < lines.count {
                    if lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                        break
                    }
                    codeLines.append(lines[i])
                    i += 1
                }
                result.append(.code(id: nextID, language: lang, code: codeLines.joined(separator: "\n")))
                nextID += 1
                i += 1
                continue
            }

            if trimmed.isEmpty {
                flushParagraph()
                i += 1
                continue
            }

            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                flushParagraph()
                result.append(.divider(id: nextID))
                nextID += 1
                i += 1
                continue
            }

            if trimmed.hasPrefix("### ") {
                flushParagraph()
                result.append(.heading(id: nextID, level: 3, text: String(trimmed.dropFirst(4))))
                nextID += 1
                i += 1
                continue
            }
            if trimmed.hasPrefix("## ") {
                flushParagraph()
                result.append(.heading(id: nextID, level: 2, text: String(trimmed.dropFirst(3))))
                nextID += 1
                i += 1
                continue
            }
            if trimmed.hasPrefix("# ") {
                flushParagraph()
                result.append(.heading(id: nextID, level: 1, text: String(trimmed.dropFirst(2))))
                nextID += 1
                i += 1
                continue
            }

            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                flushParagraph()
                result.append(.bullet(id: nextID, text: String(trimmed.dropFirst(2))))
                nextID += 1
                i += 1
                continue
            }

            if trimmed.hasPrefix("> ") {
                flushParagraph()
                result.append(.quote(id: nextID, text: String(trimmed.dropFirst(2))))
                nextID += 1
                i += 1
                continue
            }

            paragraphLines.append(line)
            i += 1
        }
        flushParagraph()
        return result
    }
}

private struct CodeBlockView: View {
    let language: String
    let code: String
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language.isEmpty ? "code" : language)
                    .font(.caption2.monospaced().weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    UIPasteboard.general.string = code
                    AgyTheme.hapticLight()
                    copied = true
                    Task {
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        copied = false
                    }
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(copied ? AgyTheme.success : .secondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color.primary.opacity(0.05))

            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(.system(size: 12.5, design: .monospaced))
                    .foregroundStyle(.primary)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(AgyTheme.codeBackground)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(AgyTheme.border, lineWidth: 0.75)
        )
    }
}
