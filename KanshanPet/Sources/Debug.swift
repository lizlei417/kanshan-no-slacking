#if DEBUG
import SwiftUI
struct Inspector: View {
    let app: App
    @State var category = "基础待机"
    @State var selection = "idle"
    @State var showZones = false
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            Picker("分类",selection:$category) {
                ForEach(Array(Set(app.resources.states.map(\.category))).sorted(),id:\.self) { Text($0) }
            }.onChange(of:category) { c in selection = app.resources.states.first { $0.category == c }!.id }
            Picker("动作",selection:$selection) {
                ForEach(app.resources.states.filter{$0.category == category},id:\.id) { Text($0.name).tag($0.id) }
            }
            HStack {
                Button("播放所选素材") { app.behavior.preview(selection) }
                Button("普通待机") { app.behavior.resetPreview(.idle) }
                Button("进入专注") { app.behavior.resetPreview(.focus) }
                Toggle("显示分区热区", isOn: $showZones)
                    .onChange(of: showZones) { app.desktop.view.debugShowBodyZones = $0 }
            }
            Divider()
            HStack { ForEach(["remind","alarm","success","fail"],id:\.self) { id in
                Button(app.resources.byID[id]!.name) { app.behavior.send(.action(id)) }
            }}
            HStack {
                Button("随机待机动作") {
                    if let next = IdleActionKind.allCases.randomElement() {
                        app.behavior.resetPreview(.idle)
                        _ = app.behavior.triggerIdleAction(next)
                    }
                }
                Button("测试投喂(eat→full)") { app.behavior.startFeeding(isDrink: false) }
            }
            TimelineView(.periodic(from:.now,by:0.12)) { _ in
                let p = app.player
                VStack(alignment:.leading,spacing:6) {
                    Text("状态 \(app.behavior.petState.rawValue) (\(app.behavior.petState.displayName))   素材 \(p.clip.id)   第 \(p.index+1)/\(p.clip.runtime_frames.count) 帧")
                    Text("上次区域 \(app.behavior.lastBodyZone?.displayName ?? "-")   连点等级 \(app.behavior.lastClickTier?.displayName ?? "-")   饱腹 \(app.behavior.isFullNow ? "是" : "否")")
                    Text("\(p.clip.loop ? "循环素材":"单次素材")    已提交 \(p.draws) 帧    缓存 \(app.resources.count)/\(app.resources.limit)")
                }.font(.system(.body,design:.monospaced)).fixedSize(horizontal:false,vertical:true)

            }
        }.padding(24).frame(width:520,height:370,alignment:.topLeading)
    }
}
struct SupervisionInspector: View {
    @ObservedObject var model:FocusManager
    let player:Player
    var body:some View {
        VStack(alignment:.leading,spacing:12){
            Text("监督诊断").font(.title.bold())
            if let r = model.current {
                Grid(alignment:.leading,horizontalSpacing:16,verticalSpacing:6){
                    GridRow {Text("前台软件");Text(model.foreground)}
                    GridRow {Text("活动网址");Text(model.url.isEmpty ? "当前无需读取" : model.url).lineLimit(2)}
                    GridRow {Text("判定");Text(model.status)}
                    GridRow {Text("任务");Text(r.name+" · "+clockText(r.duration-r.effective))}
                    GridRow {Text("分心");Text(clockText(r.debt)+" ／ 累计 "+clockText(r.violations))}
                    GridRow {Text("查阅余额");Text(clockText(r.quota))}
                    GridRow {Text("监督等级");Text(String(r.stage))}
                    GridRow {Text("当前动画");Text(player.clip.id)}
                }
            }else {Text("尚未开始专注任务")}
            Picker("调试时间倍率",selection:$model.timeScale){ForEach([1.0,5,20],id:\.self){Text(String(Int($0))+"×").tag($0)}}.pickerStyle(.segmented)
            Divider()
            Text(model.trace.suffix(6).joined(separator:"\n")).font(.caption.monospaced())
        }.padding(20).frame(width:480,alignment:.leading)
    }
}
#endif
