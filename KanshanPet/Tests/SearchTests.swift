import Foundation

@main struct SearchTests {
    @MainActor static func main() async throws {
        let size = CGSize(width: 540, height: 520)
        for area in [CGRect(x: 0, y: 60, width: 1440, height: 815), CGRect(x: -1280, y: 160, width: 1280, height: 710)] {
            for side in [100, 150, 200, 250, 300] {
                for x in [area.minX, area.midX, area.maxX-CGFloat(side)] {
                    for y in [area.minY, area.midY-CGFloat(side)/2, area.maxY-CGFloat(side)] {
                        let pet = CGRect(x:x,y:y,width:CGFloat(side),height:CGFloat(side))
                        guard let result = SearchPlacement.place(pet:pet,area:area,desired:size,obstacles:[]) else { fatalError("missing placement") }
                        precondition(area.contains(result.frame))
                        precondition(!result.frame.intersects(pet.insetBy(dx:pet.width*0.18,dy:pet.height*0.14)))
                        if let alternate = SearchPlacement.place(pet:pet,area:area,desired:size,obstacles:[result.frame]) {
                            precondition(!alternate.frame.intersects(result.frame))
                        }
                    }
                }
            }
        }
        print("PASS search placement across two display origins, nine positions, five sizes and reserved windows")
        var hover = SearchHover()
        hover.sample(at: 0, body: true, inside: true, pressed: false)
        hover.sample(at: 0.3, body: true, inside: true, pressed: true)
        hover.sample(at: 1, body: true, inside: true, pressed: false)
        precondition(hover.phase == .hidden)
        hover.sample(at: 1.5, body: true, inside: true, pressed: false)
        precondition(hover.phase == .preview)
        hover.sample(at: 2, body: false, inside: false, pressed: false)
        hover.sample(at: 4.8, body: false, inside: true, pressed: false)
        hover.sample(at: 5, body: false, inside: false, pressed: false)
        hover.sample(at: 7.9, body: false, inside: false, pressed: false)
        precondition(hover.phase == .preview)
        hover.sample(at: 8, body: false, inside: false, pressed: false)
        precondition(hover.phase == .fading)
        hover.faded()
        hover.activate()
        hover.sample(at: 500, body: false, inside: false, pressed: false)
        precondition(hover.phase == .active)

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("history.json")
        let h = SearchHistory(file: file)
        h.new(); h.new()
        precondition(h.archive.sessions.count == 1)
        let a = h.current.id
        h.edit(a) { $0.draft = "第一个问题" }
        h.send()
        h.new()
        let b = h.current.id
        h.edit(b) { $0.draft = "第二个问题"; $0.mode = .web }
        h.send()
        h.rename(b, to: "网页笔记")
        h.new()
        let c = h.current.id
        h.edit(c) { $0.draft = "草稿"; $0.mode = .answer }
        h.send()
        h.stop()
        guard case .cancelled = h.current.turns[0].reply else { fatalError("stop") }
        h.retry(h.current.turns[0])
        h.delete(c)
        h.select(a)
        h.edit(a) { $0.draft = "明天继续"; $0.offset = 17 }
        try await Task.sleep(nanoseconds: 2_000_000_000)
        guard case .results(let results) = h.current.turns[0].reply else { fatalError("first response") }
        precondition(results[0].source == "看山的问答手记" && h.current.title == "第一个问题")
        h.select(b)
        guard case .results(let web) = h.current.turns[0].reply else { fatalError("web response") }
        precondition(web[0].source == "看山的阅读索引" && h.current.title == "网页笔记")
        h.rename(b, to: "   ")
        h.sidebar(true)
        let loaded = SearchHistory(file: file)
        precondition(loaded.current.turns.isEmpty && loaded.current.draft.isEmpty && loaded.current.title == "新对话")
        precondition(loaded.historySessions.count == 2 && loaded.archive.sidebar)
        loaded.save()
        let reloadedBlank = SearchHistory(file: file)
        precondition(reloadedBlank.current.turns.isEmpty && reloadedBlank.historySessions.count == 2)
        loaded.select(a)
        precondition(loaded.current.draft == "明天继续" && loaded.current.offset == 17)
        loaded.delete(a); loaded.delete(b)
        precondition(!loaded.current.meaningful && loaded.historySessions.isEmpty)
        let afterDeleteAll = SearchHistory(file: file)
        precondition(afterDeleteAll.current.turns.isEmpty && afterDeleteAll.historySessions.isEmpty)
        try Data("invalid".utf8).write(to: file)
        let recovered = SearchHistory(file: file)
        precondition(!recovered.current.meaningful && recovered.storageNotice != nil)
        print("PASS search hover timing, sessions, parallel requests, cancel/delete, atomic reload and corrupt archive recovery")
    }
}
