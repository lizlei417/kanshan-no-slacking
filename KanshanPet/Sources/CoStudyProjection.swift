import Foundation

struct CoStudyFocus {
    let epoch: String
    let phase: String
    let seconds: Int
    let advancing: Bool
    let quality: String?
    let animation: String?
    var activity: String? = nil
    var projection: String { "\(epoch):\(phase):\(advancing):\(quality ?? ""):\(animation ?? ""):\(activity ?? "")" }

    static func project(run: FocusRun?, attention: Attention, epoch: String) -> CoStudyFocus {
        var phase = "ready", advancing = false
        var quality: String?, animation: String?
        var seconds = Int(run?.effective ?? 0)
        if let result = run?.result {
            switch result {
            case .success: phase = "succeeded"; quality = "normal"
            case .perfect: phase = "succeeded"; quality = "perfect"
            case .failed: phase = "failed"
            case .early: seconds = 0
            }
        } else if let run {
            switch attention {
            case .study, .research: phase = "focusing"; advancing = true
            case .violation:
                phase = run.stage >= 5 ? "warning" : "distracted"
                if phase == "warning" {
                    animation = run.stage == 5 ? "anim.warning.concerned" : "anim.warning.urgent"
                }
            case .neutral, .unknown: phase = "break"
            }
            if advancing {
                animation = attention == .research ? "anim.study.read_turn" :
                    ["anim.study.write", "anim.study.read_turn", "anim.study.type",
                     "anim.study.read_note", "anim.study.think", "anim.study.organize"][Int(run.effective / 24) % 6]
            }
        }
        return CoStudyFocus(epoch: epoch, phase: phase, seconds: seconds,
            advancing: advancing, quality: quality, animation: animation,
            activity: advancing && attention == .research ? "research" : nil)
    }
}
