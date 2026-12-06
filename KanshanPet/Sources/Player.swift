import AppKit

final class Player {
    let assets: Resources
    private(set) var clip: Clip
    private(set) var index = 0
    private(set) var phase: IdlePlaybackPhase = .single
    var render: (() -> Void)?
    var finished: (() -> Void)?
    var onPhaseChanged: ((IdlePlaybackPhase) -> Void)?
    private var timer: Timer?
    private var deadline = 0.0
    private var remainder = 0.0
    private var once = false
    private var sustainedTracker: SustainedPhaseTracker?
    private var speedMultiplier = 1.0
    private(set) var paused = true
    private(set) var draws = 0

    init(_ assets: Resources) { self.assets = assets; clip = assets.byID["idle"]! }

    var cursor: (Int,Double) {
        (index,paused ? remainder:max(0.001,deadline-ProcessInfo.processInfo.systemUptime))
    }

    var isInSustainedLoopOrEnter: Bool {
        sustainedTracker?.isInterruptibleSustained ?? false
    }

    private func setPhase(_ next: IdlePlaybackPhase) {
        if phase != next {
            phase = next
            onPhaseChanged?(next)
        }
    }

    func play(_ id: String, once: Bool, from cursor: (Int,Double)? = nil) {
        guard let next = assets.byID[id] else { return }
        timer?.invalidate()
        self.once = once
        self.sustainedTracker = nil
        self.speedMultiplier = 1.0
        clip = next
        index = cursor?.0 ?? 0
        remainder = cursor?.1 ?? Double(next.durations_ms[index])/1000
        setPhase(.single)
        if !paused { present(); schedule(remainder) }
    }

    /// Plays a 3-phase sustained clip (`enter -> loop for holdDuration -> exit`) when `loopStartFrame`/`loopEndFrame`
    /// metadata is present, or gracefully falls back to normal one-shot playback otherwise.
    func playSustained(_ id: String, holdDuration: Double) {
        guard let next = assets.byID[id] else { return }
        guard let lr = next.sustainedLoopRange else {
            play(id, once: true)
            return
        }
        timer?.invalidate()
        self.once = true
        self.speedMultiplier = 1.0
        clip = next
        index = 0
        let tracker = SustainedPhaseTracker(
            frameCount: next.runtime_frames.count,
            loopRange: lr,
            holdDuration: holdDuration
        )
        tracker.beginLoopClock(at: ProcessInfo.processInfo.systemUptime)
        self.sustainedTracker = tracker
        setPhase(tracker.phase)
        remainder = Double(next.durations_ms[0]) / 1000.0
        if !paused { present(); schedule(remainder) }
    }

    /// Requests a natural early exit from a sustained idle loop (e.g., user clicks while sitting/dozing).
    /// Immediately transitions smoothly into the exit phase at `speedMultiplier`.
    @discardableResult
    func requestEarlyExit(speedMultiplier: Double = 1.85) -> Bool {
        guard let tracker = sustainedTracker, tracker.isInterruptibleSustained else { return false }
        self.speedMultiplier = max(1.0, speedMultiplier)
        if let jumpIdx = tracker.requestEarlyExit(speedMultiplier: self.speedMultiplier) {
            timer?.invalidate()
            index = min(max(0, jumpIdx), clip.runtime_frames.count - 1)
            setPhase(tracker.phase)
            remainder = max(0.016, (Double(clip.durations_ms[index]) / 1000.0) / self.speedMultiplier)
            if !paused { present(); schedule(remainder) }
        }
        return true
    }

    func visibility(_ visible: Bool) {
        guard visible == paused else { return }
        paused = !visible
        if visible {
            present()
            schedule(remainder > 0 ? remainder : Double(clip.durations_ms[index])/1000)
        } else {
            remainder = max(0.001,deadline-ProcessInfo.processInfo.systemUptime)
            timer?.invalidate()
        }
    }
    private func present() {
        draws += 1
        render?()
        let paths = clip.baseFrames ?? clip.runtime_frames
        _ = assets.image(paths[(index+1)%paths.count])
    }
    private func schedule(_ delay: Double) {
        deadline = ProcessInfo.processInfo.systemUptime + delay
        let t = Timer(timeInterval: max(0.001,delay), repeats:false) { [weak self] _ in self?.advance() }
        timer = t
        RunLoop.main.add(t,forMode:.common)
    }
    private func advance() {
        let previous = deadline
        let now = ProcessInfo.processInfo.systemUptime
        if let tracker = sustainedTracker {
            let step = tracker.advance(from: index, now: now, loopSingleClip: false)
            speedMultiplier = step.speedMultiplier
            setPhase(step.nextPhase)
            if step.finished {
                index = step.nextIndex
                sustainedTracker = nil
                speedMultiplier = 1.0
                finished?()
                return
            }
            index = step.nextIndex
            present()
            let frameDur = (Double(clip.durations_ms[index]) / 1000.0) / max(1.0, speedMultiplier)
            schedule(max(0.008, previous + frameDur - now))
            return
        }

        index += 1
        if index == clip.runtime_frames.count {
            if once || !clip.loop { index -= 1; finished?(); return }
            index = 0
        }
        present()
        schedule(max(0.001,previous + Double(clip.durations_ms[index])/1000 - now))
    }
}
