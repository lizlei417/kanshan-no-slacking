import Foundation
import Combine

struct SearchTurn: Codable, Identifiable {
    var id = UUID()
    let question: String
    let mode: SearchMode
    var reply: SearchReply = .loading
    var officialAnswer: Bool?
    var interruptedAnswer: String?
    var pending: Bool { if case .loading = reply { return true }; return false }
}

struct SearchConversation: Codable, Identifiable {
    var id = UUID()
    var title = "新对话"
    var renamed = false
    var draft = ""
    var mode = SearchMode.zhihu
    var turns = [SearchTurn]()
    var offset: CGFloat = 0
    var used = Date()
    var meaningful: Bool { renamed || !draft.isEmpty || !turns.isEmpty }
}

struct SearchArchive: Codable {
    var sessions: [SearchConversation]
    var selected: UUID
    var sidebar = false
    var width: CGFloat = 360
    var height: CGFloat = 520
    init() {
        let blank = SearchConversation()
        sessions = [blank]
        selected = blank.id
    }
}

final class SearchHistory: ObservableObject {
    @Published private(set) var archive = SearchArchive()
    @Published private(set) var storageNotice: String?
    /// Ephemeral animation markers for newly sent turns and newly arrived replies (never persisted).
    @Published private(set) var recentSentTurnIDs: Set<UUID> = []
    @Published private(set) var recentReplyTurnIDs: Set<UUID> = []
    @Published private(set) var lastSentEventID: UUID?
    @Published private(set) var answerDrafts = [UUID: String]()
    private let file: URL
    private let service: SearchService
    private var tasks = [UUID: Task<Void, Never>]()
    private var activeAnswers = [UUID: UUID]()
    private var saveItem: DispatchWorkItem?
    private var writable = true
    var current: SearchConversation { archive.sessions.first { $0.id == archive.selected }! }
    var historySessions: [SearchConversation] {
        archive.sessions.filter { !$0.turns.isEmpty }.sorted { $0.used > $1.used }
    }

    init(file: URL, service: SearchService = MockSearchService()) {
        self.file = file
        self.service = service
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        do {
            var loaded = try JSONDecoder().decode(SearchArchive.self, from: Data(contentsOf: file))
            let ids = Set(loaded.sessions.map(\.id))
            guard ids.count == loaded.sessions.count else { throw CocoaError(.fileReadCorruptFile) }
            loaded.sessions.removeAll { $0.turns.isEmpty }
            for i in loaded.sessions.indices {
                for j in loaded.sessions[i].turns.indices where loaded.sessions[i].turns[j].pending {
                    loaded.sessions[i].turns[j].reply = .cancelled
                }
            }
            let blank = SearchConversation()
            loaded.sessions.append(blank)
            loaded.selected = blank.id
            archive = loaded
        } catch {
            do {
                try FileManager.default.moveItem(at: file, to: file.deletingPathExtension().appendingPathExtension("damaged-\(UUID()).json"))
                storageNotice = "历史文件无法读取，已在原目录保留副本。"
            } catch {
                writable = false
                storageNotice = "历史文件无法备份，本次会话仅保存在内存。"
            }
        }
    }

    func save() {
        saveItem?.cancel()
        guard writable else { return }
        var persisted = archive
        persisted.sessions = archive.sessions.filter { !$0.turns.isEmpty }
        if !persisted.sessions.contains(where: { $0.id == persisted.selected }),
           let latest = persisted.sessions.max(by: { $0.used < $1.used }) {
            persisted.selected = latest.id
        }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(persisted).write(to: file, options: .atomic)
        } catch { storageNotice = "会话未能保存到本机，请检查可用空间。" }
    }

    func edit(_ id: UUID, delayed: Bool = false, _ change: (inout SearchConversation) -> Void) {
        guard let i = archive.sessions.firstIndex(where: { $0.id == id }) else { return }
        change(&archive.sessions[i])
        if delayed {
            saveItem?.cancel()
            let item = DispatchWorkItem { [weak self] in self?.save() }
            saveItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: item)
        } else { save() }
    }

    func sidebar(_ open: Bool) { archive.sidebar = open; save() }
    func resized(width: CGFloat, height: CGFloat) { archive.width = width; archive.height = height; save() }
    func select(_ id: UUID) {
        guard archive.sessions.contains(where: { $0.id == id }) else { return }
        archive.selected = id
        archive.sessions.removeAll { $0.turns.isEmpty && $0.id != id }
        edit(id) { $0.used = Date() }
    }
    func new() {
        if current.turns.isEmpty && current.draft.isEmpty { return }
        let blank = SearchConversation()
        archive.sessions.append(blank)
        select(blank.id)
    }
    func rename(_ id: UUID, to value: String) {
        let title = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        edit(id) { $0.title = title; $0.renamed = true }
    }
    func delete(_ id: UUID) {
        tasks.removeValue(forKey: id)?.cancel()
        if let turn = activeAnswers.removeValue(forKey: id) { answerDrafts.removeValue(forKey: turn) }
        let remaining = archive.sessions.filter { $0.id != id }
        var next = archive
        next.sessions = remaining.isEmpty ? [SearchConversation()] : remaining
        if next.selected == id { next.selected = next.sessions.max { $0.used < $1.used }!.id }
        archive = next
        save()
    }
    func send() {
        let s = current
        let question = s.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, tasks[s.id] == nil else { return }
        let turn = SearchTurn(question: question, mode: s.mode)
        recentSentTurnIDs.insert(turn.id)
        lastSentEventID = turn.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.recentSentTurnIDs.remove(turn.id)
        }
        edit(s.id) {
            if $0.turns.isEmpty && !$0.renamed {
                $0.title = String(question.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(20))
            }
            $0.used = Date()
            $0.turns.append(turn)
            $0.draft = ""
        }
        request(s.id, turn)
    }
    func retry(_ turn: SearchTurn) {
        let id = archive.selected
        guard tasks[id] == nil, current.turns.contains(where: { $0.id == turn.id }) else { return }
        finish(id, turn.id, .loading)
        request(id, turn)
    }
    private func request(_ id: UUID, _ turn: SearchTurn) {
        if turn.mode == .answer, let stream = service as? SearchAnswerStreaming {
            requestAnswer(id, turn: turn, service: stream)
            return
        }
        tasks[id] = Task { @MainActor [weak self, service] in
            let reply: SearchReply
            do { reply = try await service.response(to: turn.question, mode: turn.mode) }
            catch { reply = .failed((error as? LocalizedError)?.errorDescription ?? "这次查询未完成。") }
            guard !Task.isCancelled else { return }
            self?.tasks.removeValue(forKey: id)
            self?.finish(id, turn.id, reply)
        }
    }

    private func requestAnswer(_ id: UUID, turn: SearchTurn, service: SearchAnswerStreaming) {
        activeAnswers[id] = turn.id
        tasks[id] = Task { @MainActor [weak self] in
            do {
                let answer = try await service.streamAnswer(to: turn.question) { [weak self] delta in
                    guard !Task.isCancelled, self?.activeAnswers[id] == turn.id else { return }
                    self?.answerDrafts[turn.id, default: ""] += delta
                }
                guard !Task.isCancelled else { return }
                self?.finishAnswer(id, turn: turn.id, reply: .answer([.paragraph(answer)]))
            } catch {
                guard !Task.isCancelled else { return }
                let message = (error as? LocalizedError)?.errorDescription ?? "直答未完成，请稍后重试。"
                self?.finishAnswer(id, turn: turn.id, reply: .failed(message))
            }
        }
    }

    private func finishAnswer(_ id: UUID, turn: UUID, reply: SearchReply) {
        guard activeAnswers[id] == turn else { return }
        activeAnswers.removeValue(forKey: id)
        tasks.removeValue(forKey: id)
        let partial = answerDrafts.removeValue(forKey: turn)
        if case .answer = reply {
            finish(id, turn, reply, official: true)
        } else {
            finish(id, turn, reply, official: true, partial: partial)
        }
    }
    private func finish(_ id: UUID, _ turn: UUID, _ reply: SearchReply,
                        official: Bool? = nil, partial: String? = nil) {
        if case .loading = reply {
            recentReplyTurnIDs.remove(turn)
        } else {
            recentReplyTurnIDs.insert(turn)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                self?.recentReplyTurnIDs.remove(turn)
            }
        }
        edit(id) { session in
            if let i = session.turns.firstIndex(where: { $0.id == turn }) {
                session.turns[i].reply = reply
                session.turns[i].officialAnswer = official
                session.turns[i].interruptedAnswer = partial
            }
        }
    }
    func stop() {
        let id = archive.selected
        if let turn = activeAnswers[id] {
            tasks[id]?.cancel()
            finishAnswer(id, turn: turn, reply: .cancelled)
            return
        }
        tasks.removeValue(forKey: id)?.cancel()
        if let t = current.turns.first(where: \.pending) { finish(id, t.id, .cancelled) }
    }

    func stopAnswers() {
        for (id, turn) in Array(activeAnswers) {
            tasks[id]?.cancel()
            finishAnswer(id, turn: turn, reply: .cancelled)
        }
    }
}
