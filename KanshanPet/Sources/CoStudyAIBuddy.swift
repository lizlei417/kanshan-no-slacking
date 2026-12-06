import Foundation

enum AIBuddyPersona: String, CaseIterable, Identifiable, Codable {
  case gentle
  case strict
  case funny

  var id: String { rawValue }

  var title: String {
    switch self {
    case .gentle: return "温柔学伴"
    case .strict: return "严厉学霸"
    case .funny: return "搞笑搭子"
    }
  }

  var nickname: String {
    switch self {
    case .gentle: return "看山同桌"
    case .strict: return "督学看山"
    case .funny: return "摸鱼克星"
    }
  }

  var subtitle: String {
    switch self {
    case .gentle: return "轻声鼓励 · 暖心治愈"
    case .strict: return "节奏紧凑 · 专治摸鱼"
    case .funny: return "幽默接梗 · 提神醒脑"
    }
  }

  var statusLine: String {
    switch self {
    case .gentle: return "温柔学伴 · 随时陪你自习"
    case .strict: return "严厉学霸 · 盯紧绝不放水"
    case .funny: return "搞笑搭子 · 快乐陪卷不无聊"
    }
  }
}

enum AIBuddyTrigger: String {
  case greet
  case chat
  case poke
  case phrase
  case emote
  case focusStart = "focus_start"
  case distracted
  case refocus
  case milestone
  case completed
  case personaSwitch = "persona_switch"
}

struct AIBuddyReply: Equatable {
  let reply: String
  let emote: String
  let poke: Bool
}

enum CoStudyAIBuddyService {
  static let quickNotes: [String] = [
    "有点学不动了，给我打打气",
    "帮我定个 25 分钟小目标",
    "讲个简短冷笑话提提神",
    "监督我别碰手机！",
  ]

  static var endpoint: URL? {
    guard let raw = Bundle.main.object(forInfoDictionaryKey: "KanshanPagesSearchURL") as? String,
          var components = URLComponents(string: raw),
          components.scheme == "https",
          components.host?.hasSuffix(".pages.dev") == true,
          components.path == "/api/search", components.port == nil,
          components.user == nil, components.password == nil,
          components.query == nil, components.fragment == nil else { return nil }
    components.path = "/api/ai-buddy"
    return components.url
  }

  private struct RequestBody: Encodable {
    let persona: String
    let trigger: String
    let user_text: String
    let focus_phase: String
    let focus_minutes: Int
    let task_name: String
  }

  private struct ResponseBody: Decodable {
    let Code: Int?
    let reply: String?
    let emote: String?
    let poke: Bool?
  }

  static func fetchReply(
    persona: AIBuddyPersona,
    trigger: AIBuddyTrigger,
    userText: String,
    focusPhase: String,
    focusMinutes: Int,
    taskName: String
  ) async -> AIBuddyReply {
    guard let endpoint else {
      return fallbackReply(persona: persona, trigger: trigger, taskName: taskName)
    }
    var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData)
    request.httpMethod = "POST"
    request.timeoutInterval = 5.5
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    let payload = RequestBody(
      persona: persona.rawValue,
      trigger: trigger.rawValue,
      user_text: userText,
      focus_phase: focusPhase,
      focus_minutes: max(0, focusMinutes),
      task_name: taskName
    )
    if let body = try? JSONEncoder().encode(payload) {
      request.httpBody = body
      let config = URLSessionConfiguration.ephemeral
      config.timeoutIntervalForRequest = 5.5
      config.timeoutIntervalForResource = 6.0
      let session = URLSession(configuration: config)
      defer { session.invalidateAndCancel() }
      if let (data, response) = try? await session.data(for: request),
         let http = response as? HTTPURLResponse,
         http.statusCode == 200,
         let decoded = try? JSONDecoder().decode(ResponseBody.self, from: data),
         decoded.Code == 0,
         let reply = decoded.reply?.trimmingCharacters(in: .whitespacesAndNewlines),
         !reply.isEmpty
      {
        let emote = decoded.emote?.trimmingCharacters(in: .whitespacesAndNewlines)
        let validEmote = (emote?.hasPrefix("emote.") == true) ? emote! : defaultEmote(for: trigger)
        return AIBuddyReply(reply: reply, emote: validEmote, poke: decoded.poke == true || trigger == .distracted)
      }
    }
    return fallbackReply(persona: persona, trigger: trigger, taskName: taskName)
  }

  static func defaultEmote(for trigger: AIBuddyTrigger) -> String {
    switch trigger {
    case .greet: return "emote.wave"
    case .focusStart: return "emote.cheer"
    case .distracted: return "emote.remind"
    case .refocus: return "emote.spark"
    case .milestone: return "emote.heart"
    case .completed: return "emote.celebrate"
    case .poke: return "emote.peek"
    case .personaSwitch: return "emote.spark"
    default: return "emote.cheer"
    }
  }

  static func fallbackReply(persona: AIBuddyPersona, trigger: AIBuddyTrigger, taskName: String) -> AIBuddyReply {
    let task = taskName.isEmpty ? "手头的任务" : "《\(taskName)》"
    switch (persona, trigger) {
    case (.gentle, .greet):
      return AIBuddyReply(reply: "坐你旁边啦，今天一起安静学一会儿吧～", emote: "emote.wave", poke: false)
    case (.strict, .greet):
      return AIBuddyReply(reply: "已就位！定个番茄钟，现在就开始别磨蹭。", emote: "emote.spark", poke: false)
    case (.funny, .greet):
      return AIBuddyReply(reply: "同桌报到！手机交出来，准备一起偷偷变强～", emote: "emote.wave", poke: false)
    case (.gentle, .distracted):
      return AIBuddyReply(reply: "轻戳一下～先回到\(task)，我陪着你呢。", emote: "emote.remind", poke: true)
    case (.strict, .distracted):
      return AIBuddyReply(reply: "抓到开小差！立刻切回\(task)，盯紧你了。", emote: "emote.remind", poke: true)
    case (.funny, .distracted):
      return AIBuddyReply(reply: "喂！同桌你的魂飘走啦，快把注意力抓回来！", emote: "emote.peek", poke: true)
    case (.gentle, .completed):
      return AIBuddyReply(reply: "稳稳完成了！去喝口水伸个懒腰吧，你超棒～", emote: "emote.applause", poke: false)
    case (.strict, .completed):
      return AIBuddyReply(reply: "漂亮，这轮达标！休息五分钟准备下一局。", emote: "emote.well_done", poke: false)
    case (.funny, .completed):
      return AIBuddyReply(reply: "通关成功！给今天没摸鱼的自己颁个大奖章～", emote: "emote.celebrate", poke: false)
    case (.gentle, .poke):
      return AIBuddyReply(reply: "嘿嘿我在呢，学累了就深呼吸一下继续～", emote: "emote.blush", poke: false)
    case (.strict, .poke):
      return AIBuddyReply(reply: "别光顾着戳我，进度条还在等你推进呢！", emote: "emote.peek", poke: true)
    case (.funny, .poke):
      return AIBuddyReply(reply: "再戳我要收费啦！快回去把这页拿下～", emote: "emote.peek", poke: true)
    case (.gentle, .focusStart):
      return AIBuddyReply(reply: "我也翻开书啦，陪你一起拿下\(task)！", emote: "emote.cheer", poke: false)
    case (.strict, .focusStart):
      return AIBuddyReply(reply: "计时开始！收起杂念，冲完这一轮。", emote: "emote.spark", poke: false)
    case (.funny, .focusStart):
      return AIBuddyReply(reply: "进入静音开卷模式，谁先摸鱼谁请奶茶！", emote: "emote.cheer", poke: false)
    case (.gentle, .personaSwitch):
      return AIBuddyReply(reply: "温柔学伴上线啦，我会一直轻轻陪着你～", emote: "emote.heart", poke: false)
    case (.strict, .personaSwitch):
      return AIBuddyReply(reply: "督学模式启动！接下来每一分钟我都会盯紧。", emote: "emote.spark", poke: false)
    case (.funny, .personaSwitch):
      return AIBuddyReply(reply: "摸鱼克星登场！无聊了随时给我递小纸条～", emote: "emote.celebrate", poke: false)
    case (.strict, _):
      return AIBuddyReply(reply: "收到！保持专注节奏，我在旁边看着你。", emote: "emote.cheer", poke: false)
    case (.funny, _):
      return AIBuddyReply(reply: "稳住别慌，有我这尊摸鱼克星替你镇场呢！", emote: "emote.spark", poke: false)
    case (.gentle, _):
      return AIBuddyReply(reply: "嗯嗯，一步一步来，我一直坐在你旁边陪你～", emote: "emote.cheer", poke: false)
    }
  }
}
