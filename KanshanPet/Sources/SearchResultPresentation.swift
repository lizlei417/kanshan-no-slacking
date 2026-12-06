import Foundation

enum SearchResultPresentation {
    private static let targetLength = 150
    private static let maximumLength = 200
    private static let tag = try! NSRegularExpression(pattern:
        #"(?is)<!--.*?-->|<(script|style)\b[^>]*>.*?</\1\s*>|</?[a-z][a-z0-9:-]*(?=\s|/?>)[^<>]*>"#)
    private static let blockTag = try! NSRegularExpression(pattern:
        #"(?i)</?(?:p|div|br|li|h[1-6]|tr|blockquote|pre)\b[^<>]*>"#)
    private static let entities = try! NSRegularExpression(pattern: #"&(#(?:[xX][0-9a-fA-F]+|[0-9]+)|[a-zA-Z]+);"#)
    private static let markdownLink = try! NSRegularExpression(pattern: #"!?(\[)([^\]\r\n]+)\]\([^\s)]+\)"#)
    private static let markdownLine = try! NSRegularExpression(pattern:
        #"(?m)^[ \t]*(?:#{1,6}[ \t]+|>[ \t]*|[-*+][ \t]+|(?:[-*_][ \t]*){3,}$|(?:\x60{3,}|~{3,})[^\r\n]*$)"#)
    private static let markdownInline = try! NSRegularExpression(pattern:
        #"(\*\*|__|~~|\x60+)(?=\S)(.+?)(?<=\S)\1|(?<!\w)([*_])(?=\S)([^*_\r\n]+?)(?<=\S)\3(?!\w)"#)
    private static let namedEntities = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ",
        "ensp": " ", "emsp": " ", "mdash": "—", "ndash": "–", "hellip": "…",
        "ldquo": "“", "rdquo": "”", "lsquo": "‘", "rsquo": "’"
    ]

    static func title(_ raw: String) -> String {
        plainText(raw)
    }

    static func snippet(_ raw: String) -> String {
        let text = plainText(raw)
        let characters = Array(text.prefix(maximumLength + 1))
        guard characters.count > targetLength else { return text }

        let sentenceEnd = boundary(in: characters, punctuation: "。！？.!?", limit: 165)
        let clauseEnd = boundary(in: characters, punctuation: "，、；：,;:", limit: targetLength)
        let wordEnd = characters[119..<targetLength].lastIndex(of: " ")
        let end = sentenceEnd ?? clauseEnd ?? wordEnd ?? targetLength
        let preview = String(characters.prefix(end)).trimmingCharacters(in: .whitespaces)
        return end >= characters.count ? preview : preview + "…"
    }

    private static func plainText(_ raw: String) -> String {
        // Keep paragraph boundaries as spaces and remove inline tags without splitting words.
        var text = replace(blockTag, in: raw, with: " ")
        text = replace(tag, in: text, with: "")
        text = decodeEntities(text)
        text = replace(blockTag, in: text, with: " ")
        text = replace(tag, in: text, with: "")
        text = replace(markdownLine, in: text, with: "")
        text = replace(markdownLink, in: text, with: "$2")
        text = replace(markdownInline, in: text, with: "$2$4")
        return text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func originalURL(_ url: URL?) -> URL? {
        guard let url, let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "https", let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil
        else { return nil }
        return url
    }

    static func sourceLabel(_ raw: String, url: URL?) -> String {
        let parts = raw.components(separatedBy: .newlines)
            .flatMap { $0.components(separatedBy: " · ") }
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let labels = parts.filter {
            !$0.contains("://") && $0.range(of: #"(?i)(?<![\w.-])(?:[a-z0-9-]+\.)+[a-z]{2,}(?![\w.-])"#,
                                            options: .regularExpression) == nil
        }
        let first = parts.first
        let host = url?.host?.lowercased()
        let platform: String
        if host == "zhuanlan.zhihu.com" {
            platform = "知乎专栏"
        } else if let host, host == "zhihu.com" || host.hasSuffix(".zhihu.com") {
            let path = url?.pathComponents.dropFirst().first
            platform = path == "question" || path == "answer" ? "知乎问答" : "知乎"
        } else if let first, labels.first == first,
                  first.range(of: #"[\u3400-\u9fff]"#, options: .regularExpression) != nil {
            platform = first
        } else {
            platform = "全网结果"
        }
        let genericLabels = ["知乎", "知乎专栏", "知乎问答", "全网搜索", "全网结果"]
        let details = labels.filter { $0 != platform && !genericLabels.contains($0) }
        return ([platform] + details).joined(separator: " · ")
    }

    private static func boundary(in characters: [Character], punctuation: String, limit: Int) -> Int? {
        let end = min(characters.count, limit)
        return (119..<end).reversed().first { index in
            let character = characters[index]
            guard punctuation.contains(character) else { return false }
            // ASCII punctuation inside URLs, abbreviations and decimals is not a sentence break.
            return !character.isASCII || index == characters.count - 1 || characters[index + 1] == " "
        }.map { $0 + 1 }
    }

    private static func replace(_ pattern: NSRegularExpression, in text: String, with template: String) -> String {
        pattern.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
    }

    private static func decodeEntities(_ text: String) -> String {
        let result = NSMutableString(string: text)
        for match in entities.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let range = Range(match.range(at: 1), in: text) else { continue }
            let entity = text[range]
            if let known = namedEntities[entity.lowercased()] {
                result.replaceCharacters(in: match.range, with: known)
            } else if entity.hasPrefix("#") {
                let digits = entity.dropFirst()
                let isHex = digits.first?.lowercased() == "x"
                if let value = UInt32(isHex ? digits.dropFirst() : digits, radix: isHex ? 16 : 10),
                   let scalar = UnicodeScalar(value), !CharacterSet.controlCharacters.contains(scalar) {
                    result.replaceCharacters(in: match.range, with: String(scalar))
                }
            }
        }
        return result as String
    }
}
