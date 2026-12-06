import Foundation

enum FocusReward: String {
  case perfect = "PerfectFocusCompleted"
  case completed = "FocusCompleted"
  case failed = "FocusFailed"
  case endedEarly = "FocusEndedEarly"

  init(_ outcome: Outcome) {
    switch outcome {
    case .perfect: self = .perfect
    case .success: self = .completed
    case .failed: self = .failed
    case .early: self = .endedEarly
    }
  }
}

struct FocusRewardEvent {
  static let notification = Notification.Name("FocusSettled")
  let taskID: UUID
  let kind: FocusReward
}
