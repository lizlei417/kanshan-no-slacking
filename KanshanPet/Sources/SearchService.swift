import Foundation

enum SearchMode: String, Codable, CaseIterable {
    case zhihu = "知乎搜索", web = "全网搜索", answer = "AI 直答"
}

struct SearchResult: Codable {
    let title: String
    let summary: String
    let source: String
    let url: URL?
    let author: String?

    init(title: String, summary: String, source: String, url: URL?, author: String? = nil) {
        self.title = title
        self.summary = summary
        self.source = source
        self.url = url
        self.author = author
    }
}

enum AnswerBlock: Codable {
    case paragraph(String), list([String]), code(String), citation(SearchResult)
}

enum SearchReply: Codable {
    case loading, results([SearchResult]), answer([AnswerBlock]), empty, failed(String), cancelled
}

protocol SearchService {
    func response(to question: String, mode: SearchMode) async throws -> SearchReply
}

protocol SearchAnswerStreaming {
    func streamAnswer(to question: String, onDelta: @escaping @MainActor (String) -> Void) async throws -> String
}

struct MockSearchService: SearchService {
    func response(to question: String, mode: SearchMode) async throws -> SearchReply {
        try await Task.sleep(nanoseconds: 1_800_000_000)
        if question == "演示无结果" { return .empty }
        if question == "演示失败" { throw CocoaError(.fileReadUnknown) }
        let subject = String(question.prefix(38))
        switch mode {
        case .zhihu:
            return .results([SearchResult(title: "从一个小问题开始", summary: "围绕「\(subject)」，先写下你最想弄明白的一点，再带着它阅读。", source: "看山的问答手记", url: nil),
                             SearchResult(title: "把新概念挂到已知知识树上", summary: "它和熟悉的概念有什么区别？想一想，下一次能在哪里用到它。", source: "看山的阅读笔记", url: nil)])
        case .web:
            return .results([SearchResult(title: "为这个问题整理阅读线索", summary: "把「\(subject)」拆成关键词，查找入门资料，再对照不同来源的解释。", source: "看山的阅读索引", url: nil)])
        case .answer:
            return .answer([.paragraph("我们一起想想「\(subject)」吧。"), .paragraph("拿张纸，把已经知道的和还不确定的分开写。先从最小的疑问开始，你可以用自己的话试着解释它。"), .list(["写下一条你能举出的例子。", "圈出例子里需要再查的地方。"])])
        }
    }
}
