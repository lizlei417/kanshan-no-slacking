// Integration point for future local business modules. Calls belong on the main thread.
enum ServiceEvent {
    case focusStarted, focusEnded, distraction, urgent, refocused
    case taskFinished(success: Bool), feedingStarted, ate, feedingEnded, gift, upgraded, aiReply
}
protocol SoundFeedback: AnyObject { func notify(for event: ServiceEvent) }
final class ServiceEvents {
    let behavior: Behavior, preferences: Preferences
    weak var sound: SoundFeedback?
    init(_ behavior: Behavior,_ preferences: Preferences) { self.behavior = behavior; self.preferences = preferences }
    func receive(_ event: ServiceEvent) {
        switch event {
        case .focusStarted: behavior.send(.mode(.focus))
        case .focusEnded,.feedingEnded: behavior.send(.mode(.idle))
        case .distraction: behavior.send(.action("remind"))
        case .urgent: behavior.send(.action("alarm"))
        case .refocused: behavior.send(.mode(.focus)); behavior.send(.action("refocus"))
        case .taskFinished(let success):
            behavior.send(.mode(.idle)); behavior.send(.action(success ? "success":"fail"))
        case .feedingStarted: behavior.send(.mode(.feeding))
        case .ate: behavior.startFeeding(isDrink: false)
        case .gift: behavior.send(.action("gift"))
        case .upgraded: behavior.send(.action("level_up"))
        case .aiReply: behavior.send(.action("ai_reply"))
        }
        if preferences.sound { sound?.notify(for:event) }
    }
}
