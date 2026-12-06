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
                    }
                    .background(theme.bgCardSubtle)
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                case .math(let raw):
                    MathBlockView(raw: raw, theme: theme)
                case .table(let headers, let rows):
                    MarkdownTableView(headers: headers, rows: rows, theme: theme, inline: inline)
                case .divider:
                    Rectangle()
                        .fill(theme.borderSubtle)
                        .frame(height: 1)
                        .padding(.vertical, 2)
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
        case math(String)
        case table(headers: [String], rows: [[String]])
        case divider
        case line(String, Bool)
    }

    private var blocks: [Block] {
        let lines = text.components(separatedBy: .newlines)
        var result: [Block] = []
        var code: [String]? = nil
        var mathBuf: [String]? = nil
        var i = 0

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // 1. Fenced code blocks
            if trimmed.hasPrefix(String(repeating: "\u{60}", count: 3)) {
                if let buffer = code {
                    result.append(.code(buffer.joined(separator: "\n")))
                    code = nil
                } else {
                    code = []
                }
                i += 1
                continue
            }
            if code != nil {
                code?.append(line)
                i += 1
                continue
            }

            // 2. Multi-line / single-line block math: $$...$$ or \[...\]
            if mathBuf != nil {
                if trimmed.hasSuffix("$$") || trimmed == "\\]" {
                    let tail = trimmed == "$$" || trimmed == "\\]" ? "" : String(trimmed.dropLast(2))
                    if !tail.isEmpty { mathBuf?.append(tail) }
                    result.append(.math((mathBuf ?? []).joined(separator: " ").trimmingCharacters(in: .whitespaces)))
                    mathBuf = nil
                } else {
                    mathBuf?.append(trimmed)
                }
                i += 1
                continue
            }
            if trimmed.hasPrefix("$$") {
                let inner = String(trimmed.dropFirst(2))
                if inner.hasSuffix("$$") && inner.count >= 2 {
                    let expr = String(inner.dropLast(2)).trimmingCharacters(in: .whitespaces)
                    if !expr.isEmpty { result.append(.math(expr)) }
                } else {
                    mathBuf = inner.isEmpty ? [] : [inner]
                }
                i += 1
                continue
            }
            if trimmed.hasPrefix("\\[") {
                let inner = String(trimmed.dropFirst(2))
                if inner.hasSuffix("\\]") && inner.count >= 2 {
                    let expr = String(inner.dropLast(2)).trimmingCharacters(in: .whitespaces)
                    if !expr.isEmpty { result.append(.math(expr)) }
                } else {
                    mathBuf = inner.isEmpty ? [] : [inner]
                }
                i += 1
                continue
            }

            if trimmed.isEmpty {
                i += 1
                continue
            }

            // 3. Markdown table (header line + separator line + data rows)
            if i + 1 < lines.count,
               Self.isPipeRow(trimmed),
               Self.isTableSeparator(lines[i + 1].trimmingCharacters(in: .whitespaces))
            {
                let headers = Self.splitTableRow(trimmed)
                var rows: [[String]] = []
                var j = i + 2
                while j < lines.count {
                    let rt = lines[j].trimmingCharacters(in: .whitespaces)
                    guard Self.isPipeRow(rt), !Self.isTableSeparator(rt) else { break }
                    var cells = Self.splitTableRow(rt)
                    if cells.count < headers.count {
                        cells.append(contentsOf: Array(repeating: "", count: headers.count - cells.count))
                    } else if cells.count > headers.count {
                        cells = Array(cells.prefix(headers.count))
                    }
                    rows.append(cells)
                    j += 1
                }
                if !headers.isEmpty {
                    result.append(.table(headers: headers, rows: rows))
                    i = j
                    continue
                }
            }

            // 4. Horizontal divider
            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                result.append(.divider)
                i += 1
                continue
            }

            // 5. Headings, bullets, quotes, normal text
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
            i += 1
        }

        if let code, !code.isEmpty { result.append(.code(code.joined(separator: "\n"))) }
        if let mathBuf, !mathBuf.isEmpty {
            result.append(.math(mathBuf.joined(separator: " ").trimmingCharacters(in: .whitespaces)))
        }
        return result
    }

    private static func isPipeRow(_ line: String) -> Bool {
        guard line.contains("|") else { return false }
        return splitTableRow(line).count >= 2
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        guard line.contains("|"), line.contains("-") else { return false }
        let parts = splitTableRow(line)
        guard !parts.isEmpty else { return false }
        return parts.allSatisfy { cell in
            let c = cell.trimmingCharacters(in: .whitespaces)
            guard !c.isEmpty else { return false }
            let stripped = c.trimmingCharacters(in: CharacterSet(charactersIn: ":"))
            return !stripped.isEmpty && stripped.allSatisfy { $0 == "-" }
        }
    }

    private static func splitTableRow(_ line: String) -> [String] {
        var s = line.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("|") { s.removeFirst() }
        if s.hasSuffix("|") { s.removeLast() }
        return s.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private func inline(_ text: String) -> AttributedString {
        let withMath = LatexFormatter.replaceInlineMath(in: text)
        let safe = withMath.replacingOccurrences(of: #"!\[([^\]]*)\]\([^\s)]+\)"#, with: "$1", options: .regularExpression)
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

private struct MathBlockView: View {
    let raw: String
    let theme: ThemePalette

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                if let split = LatexFormatter.extractPrimaryFraction(raw) {
                    if !split.prefix.isEmpty {
                        Text(LatexFormatter.formatExpression(split.prefix))
                            .font(.system(size: 12.5, weight: .medium))
                    }
                    VStack(spacing: 3) {
                        Text(LatexFormatter.formatExpression(split.numerator))
                            .font(.system(size: 11.5, weight: .medium))
                            .multilineTextAlignment(.center)
                        Rectangle()
                            .fill(theme.textPrimary.opacity(0.65))
                            .frame(height: 1)
                        Text(LatexFormatter.formatExpression(split.denominator))
                            .font(.system(size: 11.5, weight: .medium))
                            .multilineTextAlignment(.center)
                    }
                    .fixedSize(horizontal: true, vertical: true)
                    .padding(.horizontal, 4)
                    if !split.suffix.isEmpty {
                        Text(LatexFormatter.formatExpression(split.suffix))
                            .font(.system(size: 12.5, weight: .medium))
                    }
                } else {
                    Text(LatexFormatter.formatExpression(raw))
                        .font(.system(size: 12.5, weight: .medium))
                }
            }
            .foregroundStyle(theme.textPrimary)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .background(theme.bgCardSubtle)
        .overlay(
            RoundedRectangle(cornerRadius: 7)
                .stroke(theme.borderSubtle, lineWidth: 0.8)
        )
        .clipShape(RoundedRectangle(cornerRadius: 7))
    }
}

private struct MarkdownTableView: View {
    let headers: [String]
    let rows: [[String]]
    let theme: ThemePalette
    let inline: (String) -> AttributedString

    var body: some View {
        VStack(spacing: 0) {
            rowView(cells: headers, isHeader: true)
            ForEach(Array(rows.enumerated()), id: \.offset) { idx, row in
                Rectangle()
                    .fill(theme.borderSubtle)
                    .frame(height: 0.8)
                rowView(cells: row, isHeader: false, striped: idx % 2 == 1)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .overlay(
            RoundedRectangle(cornerRadius: 7)
                .stroke(theme.borderSubtle, lineWidth: 0.9)
        )
    }

    private func rowView(cells: [String], isHeader: Bool, striped: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(cells.enumerated()), id: \.offset) { col, cell in
                if col > 0 {
                    Rectangle()
                        .fill(theme.borderSubtle)
                        .frame(width: 0.8)
                }
                Text(inline(cell))
                    .font(.system(size: 11.5, weight: isHeader ? .semibold : .regular))
                    .foregroundStyle(theme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
            }
        }
        .background(
            isHeader
                ? theme.accentSoft.opacity(0.45)
                : (striped ? theme.bgCardSubtle.opacity(0.65) : Color.clear)
        )
    }
}

enum LatexFormatter {
    struct FractionParts {
        let prefix: String
        let numerator: String
        let denominator: String
        let suffix: String
    }

    static func extractPrimaryFraction(_ input: String) -> FractionParts? {
        guard let fracRange = input.range(of: "\\frac") else { return nil }
        let prefix = String(input[..<fracRange.lowerBound]).trimmingCharacters(in: .whitespaces)
        var cursor = fracRange.upperBound
        guard let (num, afterNum) = readBraceGroup(in: input, from: cursor),
              let (den, afterDen) = readBraceGroup(in: input, from: afterNum) else {
            return nil
        }
        let suffix = String(input[afterDen...]).trimmingCharacters(in: .whitespaces)
        return FractionParts(prefix: prefix, numerator: num, denominator: den, suffix: suffix)
    }

    static func replaceInlineMath(in text: String) -> String {
        var output = ""
        var i = text.startIndex
        while i < text.endIndex {
            // Handle \( ... \)
            if text[i...].hasPrefix("\\("),
               let end = text[text.index(i, offsetBy: 2)...].range(of: "\\)") {
                let expr = String(text[text.index(i, offsetBy: 2)..<end.lowerBound])
                output.append(formatExpression(expr))
                i = end.upperBound
                continue
            }
            // Handle $ ... $ (skip escaped \$ and currency like "$ 100")
            if text[i] == "$" {
                let prevIsSlash = i > text.startIndex && text[text.index(before: i)] == "\\"
                let nextIdx = text.index(after: i)
                let nextIsDollar = nextIdx < text.endIndex && text[nextIdx] == "$"
                if !prevIsSlash && !nextIsDollar && nextIdx < text.endIndex && !text[nextIdx].isWhitespace {
                    if let close = findClosingDollar(in: text, from: nextIdx) {
                        let expr = String(text[nextIdx..<close])
                        if !expr.isEmpty && !expr.hasSuffix(" ") {
                            output.append(formatExpression(expr))
                            i = text.index(after: close)
                            continue
                        }
                    }
                }
            }
            output.append(text[i])
            i = text.index(after: i)
        }
        return output
    }

    private static func findClosingDollar(in text: String, from start: String.Index) -> String.Index? {
        var idx = start
        while idx < text.endIndex {
            if text[idx] == "$" {
                let prevIsSlash = idx > text.startIndex && text[text.index(before: idx)] == "\\"
                if !prevIsSlash { return idx }
            }
            idx = text.index(after: idx)
        }
        return nil
    }

    static func formatExpression(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)

        // Strip sizing & spacing commands
        for token in ["\\left", "\\right", "\\displaystyle", "\\textstyle", "\\,", "\\;", "\\:", "\\!", "\\quad", "\\qquad"] {
            s = s.replacingOccurrences(of: token, with: token.hasPrefix("\\q") ? " " : "")
        }

        // Unwrap \text{...}, \mathrm{...}, \mathbf{...}, \textbf{...}, \operatorname{...}
        for cmd in ["\\text", "\\mathrm", "\\mathbf", "\\textbf", "\\mathit", "\\operatorname"] {
            s = unwrapCommand(cmd, in: s)
        }

        // Convert \frac{a}{b} -> a / b (or (a)/(b))
        s = replaceFractions(in: s)

        // Convert \sqrt{x} -> √(x)
        s = replaceSqrt(in: s)

        // Replace common LaTeX symbols & Greek letters (longest keys first)
        let symbols: [(String, String)] = [
            ("\\leftrightarrow", "↔"), ("\\Leftrightarrow", "⇔"),
            ("\\rightarrow", "→"), ("\\Rightarrow", "⇒"), ("\\leftarrow", "←"),
            ("\\varepsilon", "ε"), ("\\subseteq", "⊆"), ("\\supseteq", "⊇"),
            ("\\approx", "≈"), ("\\propto", "∝"), ("\\forall", "∀"), ("\\exists", "∃"),
            ("\\partial", "∂"), ("\\lambda", "λ"), ("\\Lambda", "Λ"),
            ("\\varphi", "φ"), ("\\otimes", "⊗"), ("\\oplus", "⊕"),
            ("\\times", "×"), ("\\alpha", "α"), ("\\gamma", "γ"), ("\\Gamma", "Γ"),
            ("\\delta", "δ"), ("\\Delta", "Δ"), ("\\theta", "θ"), ("\\Theta", "Θ"),
            ("\\sigma", "σ"), ("\\Sigma", "Σ"), ("\\omega", "ω"), ("\\Omega", "Ω"),
            ("\\notin", "∉"), ("\\infty", "∞"), ("\\equiv", "≡"), ("\\cdots", "…"),
            ("\\ldots", "…"), ("\\subset", "⊂"), ("\\supset", "⊃"), ("\\angle", "∠"),
            ("\\cdot", "·"), ("\\beta", "β"), ("\\zeta", "ζ"), ("\\kappa", "κ"),
            ("\\prod", "∏"), ("\\dots", "…"), ("\\circ", "°"), ("\\perp", "⊥"),
            ("\\div", "÷"), ("\\neq", "≠"), ("\\leq", "≤"), ("\\geq", "≥"),
            ("\\sum", "∑"), ("\\int", "∫"), ("\\cup", "∪"), ("\\cap", "∩"),
            ("\\eta", "η"), ("\\rho", "ρ"), ("\\tau", "τ"), ("\\phi", "φ"),
            ("\\Phi", "Φ"), ("\\chi", "χ"), ("\\psi", "ψ"), ("\\Psi", "Ψ"),
            ("\\pm", "±"), ("\\mp", "∓"), ("\\le", "≤"), ("\\ge", "≥"),
            ("\\ne", "≠"), ("\\to", "→"), ("\\in", "∈"), ("\\mu", "μ"),
            ("\\nu", "ν"), ("\\pi", "π"), ("\\Pi", "Π"), ("\\xi", "ξ"),
            ("\\%", "%")
        ]
        for (k, v) in symbols {
            s = s.replacingOccurrences(of: k, with: v)
        }

        // Convert simple superscripts & subscripts
        s = replaceScripts(in: s, marker: "^", table: superscriptMap)
        s = replaceScripts(in: s, marker: "_", table: subscriptMap)

        // Clean leftover braces around simple tokens & collapse spaces
        s = s.replacingOccurrences(of: "{", with: "").replacingOccurrences(of: "}", with: "")
        s = s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespaces)
    }

    private static func readBraceGroup(in s: String, from start: String.Index) -> (String, String.Index)? {
        var idx = start
        while idx < s.endIndex && s[idx].isWhitespace { idx = s.index(after: idx) }
        guard idx < s.endIndex, s[idx] == "{" else { return nil }
        var depth = 0
        var contentStart = s.index(after: idx)
        var cur = idx
        while cur < s.endIndex {
            let ch = s[cur]
            if ch == "{" {
                if depth == 0 { contentStart = s.index(after: cur) }
                depth += 1
            } else if ch == "}" {
                depth -= 1
                if depth == 0 {
                    return (String(s[contentStart..<cur]), s.index(after: cur))
                }
            }
            cur = s.index(after: cur)
        }
        return nil
    }

    private static func unwrapCommand(_ cmd: String, in input: String) -> String {
        var s = input
        while let range = s.range(of: cmd) {
            guard let (inner, end) = readBraceGroup(in: s, from: range.upperBound) else { break }
            s.replaceSubrange(range.lowerBound..<end, with: inner)
        }
        return s
    }

    private static func replaceFractions(in input: String) -> String {
        var s = input
        while let range = s.range(of: "\\frac") {
            guard let (num, afterNum) = readBraceGroup(in: s, from: range.upperBound),
                  let (den, afterDen) = readBraceGroup(in: s, from: afterNum) else { break }
            let fNum = formatExpression(num)
            let fDen = formatExpression(den)
            let numStr = fNum.contains(" ") || fNum.contains("/") ? "(\(fNum))" : fNum
            let denStr = fDen.contains(" ") || fDen.contains("/") ? "(\(fDen))" : fDen
            s.replaceSubrange(range.lowerBound..<afterDen, with: "\(numStr) / \(denStr)")
        }
        return s
    }

    private static func replaceSqrt(in input: String) -> String {
        var s = input
        while let range = s.range(of: "\\sqrt") {
            guard let (inner, end) = readBraceGroup(in: s, from: range.upperBound) else { break }
            let f = formatExpression(inner)
            let wrapped = f.count > 1 ? "√(\(f))" : "√\(f)"
            s.replaceSubrange(range.lowerBound..<end, with: wrapped)
        }
        return s
    }

    private static let superscriptMap: [Character: Character] = [
        "0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴", "5": "⁵", "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹",
        "+": "⁺", "-": "⁻", "=": "⁼", "(": "⁽", ")": "⁾", "n": "ⁿ", "i": "ⁱ"
    ]

    private static let subscriptMap: [Character: Character] = [
        "0": "₀", "1": "₁", "2": "₂", "3": "₃", "4": "₄", "5": "₅", "6": "₆", "7": "₇", "8": "₈", "9": "₉",
        "+": "₊", "-": "₋", "=": "₌", "(": "₍", ")": "₎",
        "a": "ₐ", "e": "ₑ", "h": "ₕ", "i": "ᵢ", "j": "ⱼ", "k": "ₖ", "m": "ₘ", "n": "ₙ", "o": "ₒ", "p": "ₚ", "r": "ᵣ", "s": "ₛ", "t": "ₜ", "u": "ᵤ", "v": "ᵥ", "x": "ₓ"
    ]

    private static func replaceScripts(in input: String, marker: Character, table: [Character: Character]) -> String {
        var out = ""
        var i = input.startIndex
        while i < input.endIndex {
            if input[i] == marker {
                let next = input.index(after: i)
                if next < input.endIndex {
                    if input[next] == "{", let (inner, end) = readBraceGroup(in: input, from: next) {
                        if !inner.isEmpty && inner.allSatisfy({ table[$0] != nil }) {
                            out.append(contentsOf: inner.compactMap { table[$0] })
                            i = end
                            continue
                        }
                    } else if let mapped = table[input[next]] {
                        out.append(mapped)
                        i = input.index(after: next)
                        continue
                    }
                }
            }
            out.append(input[i])
            i = input.index(after: i)
        }
        return out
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
