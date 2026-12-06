import SwiftUI
import AppKit

struct SearchAnswerView: View {
    let text: String
    let theme: ThemePalette

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .code(let value):
                    ScrollView(.horizontal) {
                        Text(verbatim: value)
                            .font(.system(size: 11, design: .monospaced))
                            .padding(6)
                    }.background(theme.bgCardSubtle).clipShape(RoundedRectangle(cornerRadius: 5))
                case .line(let value, let heading):
                    Text(inline(value))
                        .font(.system(size: heading ? 13 : 12, weight: heading ? .semibold : .regular))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .environment(\.openURL, OpenURLAction { url in
            SearchResultPresentation.originalURL(url) == nil ? .discarded : .systemAction
        })
    }

    private enum Block {
        case code(String)
        case line(String, Bool)
    }

    private var blocks: [Block] {
        var result: [Block] = []
        var code: [String]? = nil
        for line in text.components(separatedBy: .newlines) {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix(String(repeating: "\u{60}", count: 3)) {
                if let buffer = code {
                    result.append(.code(buffer.joined(separator: "\n")))
                    code = nil
                } else { code = [] }
            } else if code != nil {
                code?.append(line)
            } else {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard !trimmed.isEmpty else { continue }
                let heading = trimmed.prefix(while: { $0 == "#" })
                if (1...6).contains(heading.count), trimmed.dropFirst(heading.count).first == " " {
                    result.append(.line(String(trimmed.dropFirst(heading.count + 1)), true))
                } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                    result.append(.line("• " + trimmed.dropFirst(2), false))
                } else if trimmed.hasPrefix("> ") {
                    result.append(.line("│ " + trimmed.dropFirst(2), false))
                } else {
                    result.append(.line(trimmed, false))
                }
            }
        }
        if let code, !code.isEmpty { result.append(.code(code.joined(separator: "\n"))) }
        return result
    }

    private func inline(_ text: String) -> AttributedString {
        let safe = text.replacingOccurrences(of: #"!\[([^\]]*)\]\([^\s)]+\)"#, with: "$1", options: .regularExpression)
        var value = (try? AttributedString(markdown: safe, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(safe)
        let plain = String(value.characters)
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        detector?.enumerateMatches(in: plain, range: NSRange(plain.startIndex..., in: plain)) { match, _, _ in
            guard let match, let url = SearchResultPresentation.originalURL(match.url),
                  let indices = Range(match.range, in: plain),
                  let start = AttributedString.Index(indices.lowerBound, within: value),
                  let end = AttributedString.Index(indices.upperBound, within: value),
                  value[start..<end].runs.allSatisfy({ $0.link == nil }) else { return }
            value[start..<end].link = url
        }
        return value
    }
}

struct SearchAnswerActions: View {
    let text: String
    let theme: ThemePalette
    let busy: Bool
    let onRetry: () -> Void

    @State private var copied = false
    @State private var resetTask: Task<Void, Never>?

    var body: some View {
        HStack(spacing: 4) {
            AnswerIconButton(
                systemName: copied ? "checkmark" : "doc.on.doc",
                label: copied ? "已复制" : "复制回答",
                active: copied,
                theme: theme
            ) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                copied = true
                resetTask?.cancel()
                resetTask = Task {
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    guard !Task.isCancelled else { return }
                    await MainActor.run { copied = false }
                }
            }
            AnswerIconButton(
                systemName: "arrow.clockwise",
                label: "重新生成",
                active: false,
                theme: theme,
                action: onRetry
            )
            .disabled(busy)
            .opacity(busy ? 0.38 : 1)
        }
        .onDisappear { resetTask?.cancel() }
    }
}

private struct AnswerIconButton: View {
    let systemName: String
    let label: String
    let active: Bool
    let theme: ThemePalette
    let action: () -> Void

    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(active ? theme.accentPrimary : (hovered ? theme.textPrimary : theme.textSecondary))
                .frame(width: 24, height: 24)
                .background(hovered ? theme.accentSoft : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}
