import Foundation

@main enum SearchResultPresentationTests {
    static func main() {
        let snippet = SearchResultPresentation.snippet
        let short = "原始短摘要已经完整。"
        precondition(snippet(short) == short)
        precondition(snippet("<p>一段 <em>知乎</em>内容&nbsp;&amp; Markdown</p>\n\n## 学习\n**重点**、[来源](https://example.com)，&#x4E2D;文。") ==
                     "一段 知乎内容 & Markdown 学习 重点、来源，中文。")
        precondition(snippet("&lt;em&gt;有效&lt;/em&gt;<script>ignore</script>") == "有效")
        precondition(snippet("公式 x < 2、语言 C++、foo_bar") == "公式 x < 2、语言 C++、foo_bar")
        precondition(snippet("条件 a < b > c 与 c &lt; d &gt; e") == "条件 a < b > c 与 c < d > e")
        precondition(snippet(" \n <br> \n ") == "")

        let boundary = String(repeating: "甲", count: 144) + "。"
        let trailing = String(repeating: "乙", count: 500)
        precondition(snippet(boundary + trailing) == boundary + "…")
        let withoutPunctuation = snippet(String(repeating: "👨‍👩‍👧‍👦", count: 300))
        precondition(withoutPunctuation.count == 151 && withoutPunctuation.hasSuffix("…"))
        let mixed = snippet(String(repeating: "间隔复习 Active Recall 3.14 practice ", count: 20))
        precondition(mixed.count <= 200 && mixed.hasSuffix("…") && mixed.contains("Recall 3.14"))

        let url = URL(string: "https://zhuanlan.zhihu.com/p/123?utm_medium=openapi_platform")!
        precondition(SearchResultPresentation.originalURL(url) == url)
        for invalid in ["https://someone@example.com/a", "javascript:alert(1)", "file:///tmp/file", "http://example.com"] {
            precondition(SearchResultPresentation.originalURL(URL(string: invalid)) == nil)
        }
        precondition(SearchResultPresentation.originalURL(nil) == nil)
        let source = SearchResultPresentation.sourceLabel
        precondition(source("zhuanlan.zhihu.com\nThoughts Memo", url) == "知乎专栏 · Thoughts Memo")
        precondition(source("知乎 · 熊猫", URL(string: "https://www.zhihu.com/question/123/answer/456")) == "知乎问答 · 熊猫")
        precondition(source("www.zhihu.com", URL(string: "https://www.zhihu.com/topic/123")) == "知乎")
        precondition(source("example.com", URL(string: "https://example.com/article")) == "全网结果")
        precondition(source("科普中国 · 作者", URL(string: "https://example.com/article")) == "科普中国 · 作者")
        precondition(source("https://example.com/a\nAuthor", nil) == "全网结果 · Author")
        precondition(source("", nil) == "全网结果")
        print("PASS compact snippets, HTML/Markdown cleanup, mixed text, sentence cuts, safe original URLs")
    }
}
