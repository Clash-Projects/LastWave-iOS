import AVFoundation

/// Turns one player down and the other up. Lives as long as both are needed.
@MainActor
final class RunningMix {
    typealias Side = (player: AVQueuePlayer, song: PreparedSong)

    private let plan: MixPlan
    private let old: Side
    private let new: Side
    private let rate: Float
    private let start: ContinuousClock.Instant
    private var isOldGone = false
    private var steps: Task<Void, Never>?

    /// `delay` seconds are left until the mix begins. The new player has been told already.
    init(_ plan: MixPlan, from old: Side, to new: Side, rate: Float, delay: TimeInterval, onEnd: @escaping @MainActor () -> Void) {
        self.plan = plan
        self.old = old
        self.new = new
        self.rate = rate
        start = .now + .seconds(delay)
        step()
        steps = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if step() { return onEnd() }
                try? await Task.sleep(for: .milliseconds(30))
            }
        }
    }

    /// True when nothing is left to do.
    @discardableResult
    private func step() -> Bool {
        let time = (ContinuousClock.now - start) / .seconds(1)
        let progress = time * Double(rate) / plan.length
        if !isOldGone {
            let volume = plan.volumes(at: progress), bass = plan.bass(at: progress)
            old.player.volume = Float(volume.outgoing)
            new.player.volume = Float(volume.incoming)
            if plan.bassSwap != nil {
                let cutoff = plan.cutoff(at: progress)
                old.song.equalizer.setBass(bass.outgoing, below: cutoff.outgoing)
                new.song.equalizer.setBass(bass.incoming, below: cutoff.incoming)
            }
            if plan.echoAmount > 0 {
                // Echo-out builds over the last half of the blend.
                let ramp = min(max((progress - 0.45) / 0.55, 0), 1)
                old.song.equalizer.setEcho(amount: plan.echoAmount * ramp * ramp, seconds: plan.echoSeconds)
            }
            guard progress >= 1 else { return false }
            silenceOld()
        }
        let after = time - plan.length / Double(rate)
        guard plan.tempo != 1, after < plan.glideSeconds else { return true }
        let tempo = rate * Float(plan.tempo(after: after))
        if new.player.rate != 0, abs(new.player.rate - tempo) > 0.0005 { new.player.rate = tempo }
        return false
    }

    private func silenceOld() {
        isOldGone = true
        old.player.pause()
        old.player.removeAllItems()
        new.player.volume = 1
        new.song.equalizer.setBass(0)
        old.song.equalizer.setEcho(amount: 0)
    }

    /// Leaves the new song alone and as it should be, wherever the mix is.
    func finish() {
        steps?.cancel()
        silenceOld()
        if new.player.rate != 0, new.player.rate != rate { new.player.rate = rate }
        new.player.automaticallyWaitsToMinimizeStalling = true
    }
}
