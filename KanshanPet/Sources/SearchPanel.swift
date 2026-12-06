import AppKit
import SwiftUI

enum SearchDialog { case actions, rename, delete }
final class SearchPresentation: ObservableObject {
    @Published var edge = SearchTip.bottom
    @Published var anchor: CGFloat = 180
    @Published var dialog: SearchDialog?
    @Published var menuAnchor: CGRect = .zero
    var target = UUID()
    @Published var name = ""
    #if DEBUG
    @Published var debugZhihuHover = false
    #endif
    func open(_ dialog: SearchDialog, for session: SearchConversation, anchor: CGRect? = nil) {
        target = session.id
        name = session.title
        if let anchor { menuAnchor = anchor }
        self.dialog = dialog
    }
}

private struct EllipsisFrameKey: PreferenceKey {
    static var defaultValue: [UUID: CGRect] = [:]
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

struct SearchPanel: View {
    @ObservedObject var history: SearchHistory
    @ObservedObject var presentation: SearchPresentation
    let toggle: () -> Void
    @EnvironmentObject var theme: ThemeManager
    @State private var hovered: UUID?
    @State private var ellipsisFrames: [UUID: CGRect] = [:]
    @State private var isComposing = false
    @State private var suggestions: [String] = []
    @State private var zhihuHovered = false
    private var p: ThemePalette { theme.palette }
    private var s: SearchConversation { history.current }
    var body: some View {
        GeometryReader { geometry in
            SearchShell(presentation: presentation) {
                ZStack {

                    HStack(spacing: 0) {
                        if history.archive.sidebar {
                            sidebar.frame(width: min(180, max(105, geometry.size.width - 320)))
                                .transition(.move(edge: .leading))
                            Divider()
                        }
                        VStack(spacing: 0) {
                            ZStack {
                                Text("问问看山").font(.system(size: 16, weight: .semibold))
                                    .padding(.horizontal, 10).padding(.vertical, 3)
                                    .background { if p.isCozySim, let oak = theme.cozyTexture("tex_wood_oak") { TiledTextureView(image: oak).clipShape(Capsule()).overlay(Capsule().stroke(p.woodDark)) } }
                                    .background(alignment: .bottom) {
                                        if p.isJournal { Rectangle().fill(p.accentMedium.opacity(0.35)).frame(width: 74, height: 6).rotationEffect(.degrees(-2)) }
                                    }
                                HStack {
                                    HStack(spacing: 4) {
                                        icon("history", "历史对话", toggle)
                                        zhihuHomeButton
                                    }
                                    Spacer()
                                    icon("add", "新建对话") { history.new() }
                                }
                            }.padding(.horizontal, 13).frame(height: 51).zIndex(20)
                            Divider()
                            if let notice = history.storageNotice { Text(notice).font(.caption).padding(5) }
                            if s.turns.isEmpty {
                                welcome.task(id: s.id) {
                                    suggestions = Array([
                                        "费曼学习法怎么用？", "如何做阅读笔记？", "间隔复习怎么安排？",
                                        "如何练习主动回忆？", "如何阅读论文摘要？", "什么是检索练习？"
                                    ].shuffled().prefix(2))
                                }
                            }
                            else { transcript }
                            composer
                        }.frame(maxWidth: .infinity)
                    }
                    if let dialog = presentation.dialog {
                        if dialog == .actions { actionsDropdown(in: geometry.size) }
                        else { modal(dialog) }
                    }
                }
                .coordinateSpace(name: "searchPanel")
                .onPreferenceChange(EllipsisFrameKey.self) { ellipsisFrames = $0 }
            }
            .foregroundStyle(p.textPrimary)
            .tint(p.accentPrimary)

        }
    }

    private func icon(_ name: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { ThemedIcon(name: name, size: 18).frame(width: 32, height: 30).contentShape(Rectangle()) }
            .buttonStyle(SearchToolStyle(p: p)).help(label).accessibilityLabel(label)
    }

    private var zhihuHomeButton: some View {
        let zhihuBlue = Color(red: 5 / 255, green: 109 / 255, blue: 232 / 255)
        #if DEBUG
        let isHovered = zhihuHovered || presentation.debugZhihuHover
        #else
        let isHovered = zhihuHovered
        #endif
        return Button {
            if let url = URL(string: "https://www.zhihu.com") {
                NSWorkspace.shared.open(url)
            }
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .fill(isHovered ? zhihuBlue : zhihuBlue.opacity(0.14))
                    .overlay(
                        RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                            .stroke(zhihuBlue.opacity(isHovered ? 0.95 : 0.45), lineWidth: 1)
                    )
                    .frame(width: 18, height: 18)
                Text("知")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(isHovered ? Color.white : zhihuBlue)
            }
            .frame(width: 32, height: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(SearchToolStyle(p: p))
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                zhihuHovered = hovering
            }
        }
        .overlay(alignment: .bottom) {
            if isHovered {
                Text("进入知乎")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(p.textPrimary)
                    .fixedSize()
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(p.bgCard)
                            .shadow(color: Color.black.opacity(0.14), radius: 5, x: 0, y: 2)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke(p.borderSubtle, lineWidth: 1)
                    )
                    .offset(y: 28)
                    .allowsHitTesting(false)
                    .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .top)))
            }
        }
        .help("进入知乎")
        .accessibilityLabel("进入知乎")
    }

    private var welcome: some View {
        VStack(spacing: 9) {
            if let image = theme.petStaticImage() {
                Image(nsImage: image).resizable().scaledToFit().frame(width: 84, height: 84).background(Circle().fill(p.accentSoft.opacity(0.55)))
            }
            Text("今天有什么想问我的吗？").font(.system(size: 19, weight: .semibold, design: p.isJournal ? .rounded : .default))
            Text("遇到不懂的事情，就来找看山吧。").font(.system(size: 12)).foregroundStyle(p.textSecondary)
            HStack {
                ForEach(suggestions, id: \.self) { prompt in
                    Button(prompt) {
                        history.edit(s.id) { $0.draft = prompt }
                        history.send()
                    }.buttonStyle(.plain)
                        .font(.system(size: 10)).padding(.horizontal, 9).padding(.vertical, 5).background(p.bgCard,in:Capsule()).overlay(Capsule().stroke(p.borderSubtle)).contentShape(Capsule())
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("历史对话").font(.headline).padding(.horizontal, 14).frame(height: 51)
            Divider()
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(history.historySessions) { session in
                        HStack(spacing: 2) {
                            Button { history.select(session.id) } label: {
                                VStack(alignment:.leading,spacing:3) {
                                    Text(session.title).lineLimit(1)
                                    if session.meaningful { Text(session.mode.rawValue).font(.system(size:10)).foregroundStyle(p.textSecondary) }
                                }.frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.vertical, 9).contentShape(Rectangle())
                            }.help(session.title)
                            if hovered == session.id || session.id == s.id {
                                Button {
                                    if presentation.dialog == .actions && presentation.target == session.id {
                                        presentation.dialog = nil
                                    } else {
                                        presentation.open(.actions, for: session, anchor: ellipsisFrames[session.id])
                                    }
                                } label: {
                                    Image(systemName: "ellipsis")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(p.textSecondary)
                                        .frame(width: 28, height: 28)
                                        .contentShape(Rectangle())
                                }
                                .background(GeometryReader { g in
                                    Color.clear.preference(key: EllipsisFrameKey.self, value: [session.id: g.frame(in: .named("searchPanel"))])
                                })
                                .buttonStyle(SearchToolStyle(p: p))
                                .help("会话操作")
                            }
                        }.buttonStyle(.plain).font(.system(size: 12)).padding(.horizontal, 8)
                            .background(session.id == s.id ? p.accentSoft : Color.clear, in: RoundedRectangle(cornerRadius: p.radiusTag))
                            .onHover { if $0 { hovered = session.id } else if hovered == session.id { hovered = nil } }
                    }
                }.padding(8)
            }
        }.background(p.bgNav.opacity(0.92))
    }

    private var transcript: some View {
        let session = s
        let avatar = SearchArtwork.shared.avatar(theme.currentID)
        return GeometryReader { geometry in
            SearchTranscript(session: session.id, offset: session.offset, viewport: geometry.size, scrollToBottomToken: history.lastSentEventID, moved: { [id = session.id] y in
            DispatchQueue.main.async {
                guard let existing = history.archive.sessions.first(where: { $0.id == id }), abs(existing.offset - y) > 1 else { return }
                history.edit(id, delayed: true) { $0.offset = y }
            }
        }, content: VStack(alignment: .leading, spacing: 15) {
            ForEach(session.turns) { turn in
                SearchTurnRow(
                    turn: turn,
                    animateEntrance: history.recentSentTurnIDs.contains(turn.id),
                    animateReply: history.recentReplyTurnIDs.contains(turn.id),
                    p: p,
                    avatar: avatar,
                    replyContent: { reply(turn) },
                    footerContent: { replyFooter(turn) }
                )
            }
        }.font(.system(size: 13)).foregroundStyle(p.textPrimary).textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading).padding(14).fixedSize(horizontal: false, vertical: true).environmentObject(theme))
        }
    }
    @ViewBuilder private func reply(_ turn: SearchTurn) -> some View {
        switch turn.reply {
        case .loading:
            if let draft = history.answerDrafts[turn.id], !draft.isEmpty {
                Text(verbatim: draft)
                    .font(.system(size: 12))
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing:6) {
                TimelineView(.animation(minimumInterval:0.08)) { tick in
                    HStack(spacing:3) {
                        ForEach(0..<3,id:\.self) { i in Circle().fill(p.accentPrimary).frame(width:4,height:4)
                            .opacity(0.65 + 0.35 * sin(tick.date.timeIntervalSinceReferenceDate * 4 - Double(i))) }
                    }
                }
                Text(turn.mode == .answer ? "看山正在思考……" : "看山正在帮你找……").font(.callout)
            }
        case .results(let results):
            Text("看山整理了 \(results.count) 条阅读线索").font(.caption)
            VStack(spacing: 8) {
                ForEach(results.indices, id: \.self) { result(results[$0]) }
            }
        case .answer(let blocks):
            if turn.officialAnswer == true, case .paragraph(let answer)? = blocks.first {
                SearchAnswerView(text: answer, theme: p)
            } else {
                ForEach(blocks.indices, id: \.self) { i in
                    switch blocks[i] {
                    case .paragraph(let text): Text(text)
                    case .code(let text): Text(text).font(.system(.body, design: .monospaced))
                    case .list(let items): ForEach(items.indices, id: \.self) { Text("•  " + items[$0]) }
                    case .citation(let item): result(item, compact: false)
                    }
                }
            }
        case .empty: retry("没有找到相关结果。", turn)
        case .failed(let message): retry(message, turn)
        case .cancelled: retry("已停止本次请求。", turn)
        }
    }
    @ViewBuilder private func replyFooter(_ turn: SearchTurn) -> some View {
        if case .answer(let blocks) = turn.reply,
           turn.officialAnswer == true,
           case .paragraph(let answer)? = blocks.first {
            SearchAnswerActions(
                text: answer,
                theme: p,
                busy: s.turns.contains(where: \.pending),
                onRetry: { history.retry(turn) }
            )
            .padding(.leading, 6)
        }
    }
    private func retry(_ message: String, _ turn: SearchTurn) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let text = turn.interruptedAnswer, !text.isEmpty { SearchAnswerView(text: text, theme: p) }
            HStack { Text(message); Button("重试") { history.retry(turn) }.disabled(s.turns.contains(where: \.pending)) }
        }
    }
    private func result(_ item: SearchResult, compact: Bool = true) -> some View {
        let title = compact ? SearchResultPresentation.title(item.title) : item.title
        let url = compact ? SearchResultPresentation.originalURL(item.url) : item.url
        let summary = compact ? SearchResultPresentation.snippet(item.summary) : item.summary
        return Group {
            VStack(alignment: .leading, spacing: 5) {
                if compact, let url {
                    Link(destination: url) {
                        Text(title)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .semibold))
                } else {
                    Text(title).font(.system(size: 12, weight: .semibold))
                }
                if !compact || !summary.isEmpty {
                    Text(summary).font(.system(size: compact ? 8 : 11)).foregroundStyle(p.textSecondary).lineSpacing(1)
                }
                Path { path in path.move(to:.zero);path.addLine(to:CGPoint(x:2000,y:0)) }.stroke(p.borderDefault,style:StrokeStyle(lineWidth:1,dash:[3,3])).frame(height:1).clipped()
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(compact ? SearchResultPresentation.sourceLabel(item.source, url: url) : item.source)
                        if let author = item.author { Text(author).foregroundStyle(p.textSecondary) }
                    }
                    Spacer()
                    if let url { Link("查看原文 ↗", destination: url) }
                    else { Text("查看原文 ↗").foregroundStyle(p.textMuted).help(compact ? "原文链接不可用" : "本地演示没有原文链接") }
                }.font(.system(size:10))
            }.padding(7).background(p.bgCardSubtle.opacity(0.7)).overlay(alignment:.leading) { Rectangle().fill(p.accentMedium).frame(width:3) }
        }
    }

    private var composer: some View {
        let session = s
        let busy = session.turns.contains(where: \.pending)
        return VStack(spacing: 6) {
            ZStack(alignment: .topLeading) {
                if session.draft.isEmpty && !isComposing {
                    Text(busy ? "看山正在检索，可随时停止……" : "有什么想问看山的……").font(.system(size: 14)).foregroundStyle(p.textMuted.opacity(0.62)).padding(.leading, 5).padding(.top, 4).allowsHitTesting(false)
                }
                SearchEditor(value: session.draft, color: p.nsColor("text_primary"), change: { [id = session.id] text in
                    history.edit(id) { $0.draft = text }
                }, composing: { composing in
                    if isComposing != composing { isComposing = composing }
                }, submit: history.send).id(session.id)
            }
            .onChange(of: session.id) { _ in isComposing = false }
            HStack(spacing: 3) {
                ForEach(SearchMode.allCases, id: \.self) { mode in
                    Button { history.edit(session.id) { $0.mode = mode } } label: {
                        Text(mode.rawValue).font(.system(size: 11, weight: mode == session.mode ? .semibold : .regular))
                            .padding(.horizontal, 7).padding(.vertical, 5)
                            .background {
                                if mode == session.mode, p.isCozySim, let cloth = theme.cozyTexture("tex_cloth_sage") {
                                    TiledTextureView(image:cloth).clipShape(Capsule()).overlay(Capsule().stroke(p.woodMid))
                                } else { Capsule().fill(mode == session.mode ? p.accentSoft : Color.clear) }
                            }
                    }.buttonStyle(.plain)
                }
                Spacer(minLength: 0)
                Button { if busy { history.stop() } else { history.send() } } label: {
                    Image(systemName: busy ? "stop.fill" : "arrow.up").font(.system(size: 13, weight: .bold))
                        .foregroundStyle(p.textOnAccent).frame(width: 28, height: 28)
                        .background(!busy && session.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? p.disabledText : (busy ? p.statusUrgent30s : p.accentPrimary), in: Circle())
                }.shadow(color:p.isCozySim ? p.woodDark.opacity(0.55):.clear,radius:1,y:2).buttonStyle(.plain).help(busy ? "停止" : "发送").accessibilityLabel(busy ? "停止" : "发送")
                    .disabled(!busy && session.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(9).background(p.bgInput, in: RoundedRectangle(cornerRadius: p.radiusInput))
            .overlay(RoundedRectangle(cornerRadius: p.radiusInput).strokeBorder(p.borderDefault))
            .padding(12)
    }

    private func actionsDropdown(in containerSize: CGSize) -> some View {
        let menuWidth: CGFloat = 112
        let menuHeight: CGFloat = 72
        let anchor = presentation.menuAnchor
        let rawX = anchor == .zero ? 150 : anchor.maxX - 8
        let rawY = anchor == .zero ? 88 : anchor.maxY + 4
        let x = min(max(menuWidth / 2 + 8, rawX), max(menuWidth / 2 + 8, containerSize.width - menuWidth / 2 - 12))
        let y = min(max(menuHeight / 2 + 8, rawY + menuHeight / 2), max(menuHeight / 2 + 8, containerSize.height - menuHeight / 2 - 24))
        return ZStack(alignment: .topLeading) {
            Color.black.opacity(0.001)
                .contentShape(Rectangle())
                .onTapGesture { presentation.dialog = nil }
            VStack(spacing: 2) {
                SearchDropdownRow(title: "重命名", icon: "pencil", destructive: false, p: p) {
                    presentation.dialog = .rename
                }
                Divider().overlay(p.borderSubtle)
                SearchDropdownRow(title: "删除", icon: "trash", destructive: true, p: p) {
                    presentation.dialog = .delete
                }
            }
            .padding(5)
            .frame(width: menuWidth)
            .background(p.bgElevated, in: RoundedRectangle(cornerRadius: p.radiusTag + 2))
            .overlay(RoundedRectangle(cornerRadius: p.radiusTag + 2).strokeBorder(p.borderDefault, lineWidth: 1.1))
            .shadow(color: Color.black.opacity(0.12), radius: 10, x: 0, y: 4)
            .position(x: x, y: y)
        }
    }

    private func modal(_ dialog: SearchDialog) -> some View {
        ZStack {
            Color.black.opacity(0.16).onTapGesture { presentation.dialog = nil }
            ThemedCard(padding: 16) {
                VStack(alignment: .leading, spacing: 14) {
                    switch dialog {
                    case .actions:
                        EmptyView()
                    case .rename:
                        Text("重命名对话").font(.headline)
                        TextField("会话名称", text: $presentation.name)
                            .textFieldStyle(.plain)
                            .padding(.horizontal, 9).padding(.vertical, 7)
                            .background(p.bgInput, in: RoundedRectangle(cornerRadius: p.radiusInput))
                            .overlay(RoundedRectangle(cornerRadius: p.radiusInput).strokeBorder(p.borderDefault))
                        HStack(spacing: 10) {
                            Button { presentation.dialog = nil } label: {
                                Text("取消").frame(maxWidth: .infinity)
                            }
                            .keyboardShortcut(.cancelAction)
                            .buttonStyle(ThemedButtonStyle(kind: .secondary, compact: true))
                            Button {
                                history.rename(presentation.target, to: presentation.name)
                                presentation.dialog = nil
                            } label: {
                                Text("保存").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(ThemedButtonStyle(kind: .primary, compact: true))
                            .disabled(presentation.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    case .delete:
                        Text("删除这段对话？").font(.headline)
                        Text("“\(presentation.name)”的消息和草稿将一并移除。").font(.callout).foregroundStyle(p.textSecondary)
                        HStack(spacing: 10) {
                            Button { presentation.dialog = nil } label: {
                                Text("取消").frame(maxWidth: .infinity)
                            }
                            .keyboardShortcut(.cancelAction)
                            .buttonStyle(ThemedButtonStyle(kind: .secondary, compact: true))
                            Button {
                                history.delete(presentation.target)
                                presentation.dialog = nil
                            } label: {
                                Text("确认删除").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(ThemedButtonStyle(kind: .primary, compact: true))
                        }
                    }
                }
            }.frame(width: 268)
        }
    }
}

private struct SearchDropdownRow: View {
    let title: String
    let icon: String
    let destructive: Bool
    let p: ThemePalette
    let action: () -> Void
    @State private var hovered = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .medium))
                    .frame(width: 15)
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                Spacer(minLength: 0)
            }
            .foregroundStyle(destructive ? p.statusUrgent30s : p.textPrimary)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(hovered ? (destructive ? p.statusUrgent30sSoft : p.accentSoft) : Color.clear, in: RoundedRectangle(cornerRadius: max(5, p.radiusTag - 2)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

private struct SearchTurnRow<ReplyContent: View, FooterContent: View>: View {
    let turn: SearchTurn
    let animateEntrance: Bool
    let animateReply: Bool
    let p: ThemePalette
    let avatar: NSImage?
    @ViewBuilder let replyContent: () -> ReplyContent
    @ViewBuilder let footerContent: () -> FooterContent

    @State private var userShown: Bool
    @State private var petShown: Bool

    init(
        turn: SearchTurn,
        animateEntrance: Bool,
        animateReply: Bool,
        p: ThemePalette,
        avatar: NSImage?,
        @ViewBuilder replyContent: @escaping () -> ReplyContent,
        @ViewBuilder footerContent: @escaping () -> FooterContent
    ) {
        self.turn = turn
        self.animateEntrance = animateEntrance
        self.animateReply = animateReply
        self.p = p
        self.avatar = avatar
        self.replyContent = replyContent
        self.footerContent = footerContent
        _userShown = State(initialValue: !animateEntrance)
        _petShown = State(initialValue: !animateEntrance)
    }

    private var replyPhaseKey: String {
        switch turn.reply {
        case .loading: return "loading"
        case .results: return "results"
        case .answer: return "answer"
        case .empty: return "empty"
        case .failed: return "failed"
        case .cancelled: return "cancelled"
        }
    }

    private var sourceLabel: String {
        switch turn.reply {
        case .results(let results) where results.allSatisfy({ $0.url == nil }): return "演示数据"
        case .answer: return turn.officialAnswer == true ? "知乎直答" : "演示数据"
        default: return turn.mode.rawValue
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Spacer(minLength: 30)
                Text(turn.question).foregroundStyle(p.textOnAccent)
                    .padding(.vertical, 8).padding(.leading, 10).padding(.trailing, 17)
                    .background(SearchOutline(edge: .right, anchor: 17, depth: 7, half: 5, radius: 8).fill(p.accentPrimary))
            }
            .opacity(userShown ? 1 : 0)
            .offset(y: userShown ? 0 : 16)

            HStack(alignment: .top, spacing: 5) {
                if let avatar {
                    Image(nsImage: avatar).resizable().interpolation(.high).scaledToFit().frame(width: 40, height: 40)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("刘看山  ·  " + sourceLabel)
                        .font(.caption2)
                        .foregroundStyle(p.textSecondary)
                    VStack(alignment: .leading, spacing: 6) {
                        replyContent()
                    }
                    .id(replyPhaseKey)
                    .transition(.opacity.combined(with: .offset(y: 5)))
                    .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 8)
                    .background(SearchOutline(edge: .left, anchor: 13, depth: 6, half: 5, radius: 7).fill(p.bgCard))
                    .overlay(SearchOutline(edge: .left, anchor: 13, depth: 6, half: 5, radius: 7).stroke(p.borderDefault, lineWidth: 1))
                    .animation(animateReply ? .easeOut(duration: 0.25) : nil, value: replyPhaseKey)
                    footerContent()
                }
            }
            .opacity(petShown ? 1 : 0)
            .offset(x: petShown ? 0 : -10, y: petShown ? 0 : 14)
        }
        .onAppear {
            guard animateEntrance else { return }
            withAnimation(.easeOut(duration: 0.24)) {
                userShown = true
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.07) {
                withAnimation(.easeOut(duration: 0.25)) {
                    petShown = true
                }
            }
        }
    }
}

private struct SearchToolStyle: ButtonStyle {
    let p: ThemePalette
    func makeBody(configuration: Configuration) -> some View { Tool(configuration: configuration, p: p) }
    private struct Tool: View {
        let configuration: ButtonStyle.Configuration
        let p: ThemePalette
        @State private var hovered = false
        var body: some View {
            configuration.label.background(hovered || configuration.isPressed ? p.accentSoft : Color.clear, in: RoundedRectangle(cornerRadius: 7)).onHover { hovered = $0 }
        }
    }
}
