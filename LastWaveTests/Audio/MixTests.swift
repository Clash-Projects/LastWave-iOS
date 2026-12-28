import Foundation
import Testing
@testable import LastWave

/// Kicks on every beat, louder on the first of a bar, and a hi-hat in between.
private func drums(bpm: Double, seconds: Double, offset: Double = 0, level: (Double) -> Double = { _ in 1 }) -> [Float] {
    let rate = SongAnalyzer.sampleRate
    var samples = [Float](repeating: 0, count: Int(seconds * rate))
    var noise = SystemRandomNumberGenerator()
    func hit(at time: Double, length: Double, _ sound: (Double) -> Double) {
        let start = Int(time * rate)
        for index in 0..<Int(length * rate) where samples.indices.contains(start + index) {
            let passed = Double(index) / rate
            samples[start + index] += Float(sound(passed) * exp(-passed * 30) * level(time))
        }
    }
    var beat = 0
    while offset + Double(beat) * 60 / bpm < seconds {
        let time = offset + Double(beat) * 60 / bpm
        hit(at: time, length: 0.15) { sin(2 * .pi * 60 * $0) * (beat % 4 == 0 ? 0.8 : 0.4) }
        hit(at: time, length: 0.03) { _ in Double.random(in: -0.1...0.1, using: &noise) }
        hit(at: time + 30 / bpm, length: 0.03) { _ in Double.random(in: -0.05...0.05, using: &noise) }
        beat += 1
    }
    return samples
}

struct SongAnalyzerTests {
    @Test(arguments: [92.0, 120, 128, 150])
    func findsTempoAndBars(bpm: Double) throws {
        let analysis = try #require(SongAnalyzer.analyze(drums(bpm: bpm, seconds: 30, offset: 0.3), from: 100))
        let grid = try #require(analysis.grid)
        #expect(abs(grid.bpm - bpm) < 0.4)
        #expect(grid.confidence > 0.6)
        #expect(abs((grid.downbeat - 100.3).remainder(dividingBy: grid.bar)) < 0.05)
    }

    @Test func noiseHasNoCertainBeat() throws {
        var generator = SystemRandomNumberGenerator()
        let noise = (0..<Int(20 * SongAnalyzer.sampleRate)).map { _ in Float.random(in: -0.3...0.3, using: &generator) }
        #expect(SongAnalyzer.analyze(noise, from: 0)?.grid?.confidence ?? 0 < 0.6)
        #expect(SongAnalyzer.analyze([], from: 0) == nil)
    }

    @Test func tellsEndingsApart() throws {
        let cold = try #require(SongAnalyzer.analyze(drums(bpm: 120, seconds: 30) { $0 < 25 ? 1 : 0 }, from: 0))
        #expect(cold.ending == .cold)
        #expect(cold.startsCold)
        #expect(abs((cold.audible?.upperBound ?? 0) - 25) < 0.7)
        let faded = try #require(SongAnalyzer.analyze(drums(bpm: 120, seconds: 30) { $0 < 15 ? 1 : pow(10, -(min($0, 27) - 15) * 0.12) }, from: 0))
        guard case .fadeOut(let start) = faded.ending else { Issue.record("No fade in \(faded.ending)"); return }
        #expect((14...19).contains(start))
    }

    @Test func hearsEnergy() throws {
        let analysis = try #require(SongAnalyzer.analyze(drums(bpm: 120, seconds: 30) { $0 < 10 ? 0.04 : 1 }, from: 0))
        #expect((analysis.energy(at: 5) ?? 0) < -15)
        #expect((analysis.energy(at: 20) ?? -99) > -6)
        #expect(abs((analysis.firstLoud(after: 0) ?? 0) - 10) < 1.5)
        #expect(analysis.lastLoud(before: 30) != nil)
    }

    @Test func findsTheKey() throws {
        // C, F, G, C: the chords of C major.
        let chords: [[Double]] = [[261.6, 329.6, 392], [349.2, 440, 523.3], [392, 493.9, 587.3], [261.6, 329.6, 392]]
        let rate = SongAnalyzer.sampleRate
        let samples = (0..<Int(16 * rate)).map { index -> Float in
            let time = Double(index) / rate
            return Float(chords[Int(time) % 4].reduce(0) { $0 + sin(2 * .pi * $1 * time) } * 0.1)
        }
        #expect(SongAnalyzer.analyze(samples, from: 0)?.key?.number == 8)
        #expect(SongKey(tonic: 9, isMinor: true) == SongKey(tonic: 9, isMinor: true))
        #expect(SongKey(tonic: 9, isMinor: true).number == 8)
        #expect(SongKey(tonic: 7, isMinor: false).number == 9)
        #expect(!SongKey(tonic: 0, isMinor: false).clashes(with: SongKey(tonic: 0, isMinor: true)))
        #expect(SongKey(tonic: 0, isMinor: false).clashes(with: SongKey(tonic: 6, isMinor: false)))
    }
}

struct MixPlannerTests {
    private func ending(bpm: Double, confidence: Double = 1) -> SongAnalysis {
        SongAnalysis(range: 100...200, grid: BeatGrid(bpm: bpm, downbeat: 160, confidence: confidence), audible: 100...199)
    }

    private func opening(bpm: Double) -> SongAnalysis {
        SongAnalysis(range: 0...80, grid: BeatGrid(bpm: bpm, downbeat: 0.5, confidence: 1), audible: 0.4...80)
    }

    @Test func matchesBeatsWhenTheTemposAreClose() throws {
        let old = MixPlanner.Song(duration: 200, analysis: ending(bpm: 120)), new = MixPlanner.Song(duration: 180, analysis: opening(bpm: 124))
        let plan = try #require(MixPlanner.plan(from: old, to: new, style: .automatic(length: nil, matchesBeats: true, intensity: .balanced)))
        #expect(abs(plan.tempo - 120.0 / 124) < 0.0001)
        #expect(plan.length == 24)
        // Bar starts in both songs.
        #expect((plan.cueOut - 160).truncatingRemainder(dividingBy: 2) == 0)
        #expect(abs(plan.cueIn - 0.5) < 0.0001)
        #expect(plan.cueOut + plan.length <= 199)
        #expect(plan.notes.outcome == .matched(bars: 12) && plan.notes.oldBPM == 120 && plan.notes.newBPM == 124)
        #expect(MixPlanner.plan(from: old, to: new, style: .automatic(length: nil, matchesBeats: false, intensity: .balanced))?.tempo == 1)
    }

    @Test func intensitySetsTheBlendLength() throws {
        // Tempos within 1%: an excellent fit earns the longest blend each intensity allows.
        let old = MixPlanner.Song(duration: 200, analysis: ending(bpm: 120)), new = MixPlanner.Song(duration: 180, analysis: opening(bpm: 121))
        for (intensity, bars) in [(AutomixIntensity.subtle, 8), (.balanced, 16), (.dj, 32)] {
            let plan = try #require(MixPlanner.plan(from: old, to: new, style: .automatic(length: nil, matchesBeats: true, intensity: intensity)))
            #expect(plan.notes.outcome == .matched(bars: bars))
            #expect(plan.bassDepth == intensity.bassDepth)
        }
    }

    @Test func quietIntrosAreCuedPastAndSingersGivenRoom() throws {
        var quiet = opening(bpm: 124)
        quiet.energy = Array(repeating: -25.0, count: 12) + Array(repeating: -2.0, count: 68)
        let old = MixPlanner.Song(duration: 200, analysis: ending(bpm: 120))
        let plan = try #require(MixPlanner.plan(
            from: old, to: .init(duration: 180, analysis: quiet), style: .automatic(length: nil, matchesBeats: true, intensity: .balanced)
        ))
        #expect(plan.cueIn > 6)

        let sung = MixPlanner.Song(duration: 200, analysis: ending(bpm: 120), singing: [190...198])
        let held = try #require(MixPlanner.plan(
            from: sung, to: .init(duration: 180, analysis: opening(bpm: 124)), style: .automatic(length: nil, matchesBeats: true, intensity: .balanced)
        ))
        // The bass changes hands late so the old singer finishes the line at full level.
        #expect((held.bassSwap?.at ?? 0) > 0.55 && held.fadeBias > 0.5)
    }

    @Test func tempoReturnsSmoothly() {
        var plan = MixPlan(cueOut: 0, length: 16, tempo: 0.92)
        plan.glideSeconds = 11
        #expect(plan.tempo(after: 0) == 0.92)
        #expect(abs(plan.tempo(after: 5.5) - 0.96) < 0.001)
        #expect(plan.tempo(after: 11) == 1)
    }

    @Test func fadesWhenUnsure() throws {
        let new = MixPlanner.Song(duration: 180, analysis: opening(bpm: 124))
        for bpm in [120.0, 100] {
            let old = MixPlanner.Song(duration: 200, analysis: ending(bpm: bpm, confidence: bpm == 120 ? 0.3 : 1))
            let plan = try #require(MixPlanner.plan(from: old, to: new, style: .automatic(length: nil, matchesBeats: true, intensity: .balanced)))
            #expect(plan.tempo == 1)
            #expect(abs(plan.cueOut + plan.length - 199) < 0.0001)
            #expect(plan.notes.outcome == (bpm == 120 ? .noBeat : .temposApart))
            // The new song's first bar begins at 0.5 and lands on a bar of the old one.
            if bpm == 100 { #expect(abs((plan.cueOut + 0.5 - plan.cueIn - 160).remainder(dividingBy: 2.4)) < 0.0001) }
        }
        let unknown = try #require(MixPlanner.plan(from: .init(duration: 200), to: .init(duration: 200), style: .automatic(length: nil, matchesBeats: true, intensity: .balanced)))
        #expect(unknown.cueOut == 188)
        #expect(MixPlanner.plan(from: .init(duration: 20), to: .init(duration: 200), style: .automatic(length: nil, matchesBeats: true, intensity: .balanced)) == nil)
    }

    @Test func lastHitsAndSingersAreHeardOut() throws {
        var analysis = ending(bpm: 120, confidence: 0)
        analysis.ending = .cold
        let cold = try #require(MixPlanner.plan(from: .init(duration: 200, analysis: analysis), to: .init(duration: 200), style: .automatic(length: nil, matchesBeats: true, intensity: .balanced)))
        #expect(cold.shape == .holdOutgoing)
        #expect(cold.length == 2)
        analysis.ending = .natural
        let sung = MixPlanner.Song(duration: 200, analysis: analysis, singing: [190...195])
        let plan = try #require(MixPlanner.plan(from: sung, to: .init(duration: 200), style: .automatic(length: nil, matchesBeats: true, intensity: .balanced)))
        #expect(plan.cueOut == 195)
    }

    @Test func aChosenLengthIsKept() throws {
        let old = MixPlanner.Song(duration: 200, analysis: ending(bpm: 120)), new = MixPlanner.Song(duration: 180, analysis: opening(bpm: 124))
        // Without the silence on both sides.
        let fade = try #require(MixPlanner.plan(from: old, to: new, style: .fade(5)))
        #expect(fade == MixPlan(cueOut: 194, cueIn: 0.4, length: 5))
        // A bar lasts two seconds.
        for (wanted, length) in [(4.0, 4.0), (9, 8), (15, 16), (23, 24)] {
            let plan = try #require(MixPlanner.plan(from: old, to: new, style: .automatic(length: wanted, matchesBeats: true, intensity: .balanced)))
            #expect(plan.length == length && plan.tempo != 1)
        }
        let free = try #require(MixPlanner.plan(from: old, to: new, style: .automatic(length: 30, matchesBeats: false, intensity: .balanced)))
        #expect(free.length == 30 && free.tempo == 1 && free.cueOut == 169)
        #expect(MixPlanner.plan(from: .init(duration: 60), to: .init(duration: 200), style: .automatic(length: 30, matchesBeats: true, intensity: .balanced))?.length == 20)
    }

    @Test func volumesNeverAddUpToClipping() {
        for shape in [MixPlan.Shape.equalPower, .holdOutgoing, .bassSwap] {
            let plan = MixPlan(cueOut: 0, length: 10, shape: shape, bassSwap: (0.5, 1))
            for step in 0...100 {
                let volume = plan.volumes(at: Double(step) / 100)
                #expect(volume.outgoing + volume.incoming <= 1.4001)
                #expect(volume.outgoing + volume.incoming >= 0.99)
            }
            #expect(plan.volumes(at: 0).outgoing == 1 && plan.volumes(at: 0).incoming == 0)
            #expect(plan.volumes(at: 1).outgoing < 0.0001 && plan.volumes(at: 1).incoming > 0.999)
            let cutoff = (plan.cutoff(at: 0), plan.cutoff(at: 1))
            #expect(shape == .bassSwap ? cutoff.0 == (150, 1_200) && cutoff.1 == (2_400, 150) : cutoff.0 == (150, 150))
            #expect(plan.bass(at: 0) == (0, -24) && plan.bass(at: 1) == (-24, 0))
        }
        #expect(MixPlan.fade(12, from: 30, to: 15).length == 5)
    }

    @Test func aMixCanBeWatched() {
        let start = Date(timeIntervalSince1970: 1_000)
        var plan = MixPlan(cueOut: 0, length: 16, shape: .bassSwap, tempo: 0.96, bassSwap: (0.5, 1))
        var mix = MixStatus(plan: plan, isAutomatic: true, old: stubTrack("A", by: "B"), new: stubTrack("C", by: "D"), start: start, rate: 2)
        #expect(mix.time(at: start - 1) == -2 && mix.time(at: start + 4) == 8)
        mix.isRunning = false
        #expect(mix.time(at: start) == nil)

        // The new song has 62.5 beats a minute, so it counts double.
        plan.notes = MixNotes(oldBPM: 120, newBPM: 62.5, outcome: .matched(bars: 8))
        let course = MixCourse(plan)
        #expect(course.newBPM == 125 && course.range.upperBound == 24)
        #expect(course.newTempo(at: course.range.lowerBound) == 125)
        #expect(course.newTempo(at: 0) == 120 && course.newTempo(at: 16) == 120)
        // Six seconds to return to its own tempo.
        #expect(course.newTempo(at: 19) == 122.5 && course.newTempo(at: 24) == 125)

        plan.notes.outcome = .temposApart
        let apart = MixCourse(plan)
        #expect(apart.newTempo(at: 8) == 62.5 && apart.meeting(at: 8) == 0)
        #expect(SongKey(tonic: 9, isMinor: true).name == "A minor" && SongKey(tonic: 0, isMinor: false).name == "C major")
        #expect(SongKey(tonic: 4, isMinor: true).name == "E minor" && SongKey(tonic: 7, isMinor: false).name == "G major")
        #expect(abs(MixPlanner.tempo(from: 86, to: 172) - 1) < 0.0001)
    }
}


struct SmartArrangeTests {
    @Test func chainsByTempo() {
        let current = stubTrack("Now", by: "A")
        let entries = [90.0, 121, 150].enumerated().map { index, _ in QueueEntry(track: stubTrack("T\(index)", by: "B\(index)")) }
        var facts: [Track.ID: TrackFacts] = [:]
        for (entry, bpm) in zip(entries, [90.0, 121, 150]) { facts[entry.track.id] = TrackFacts(bpm: bpm) }
        let arranged = SmartArrange.order(current: current, currentFacts: TrackFacts(bpm: 120), upcoming: entries, facts: facts)
        #expect(arranged.first?.track.id == entries[1].track.id)
        #expect(arranged.count == 3)
    }
}

struct SongListenerTests {
    private func song(_ source: StreamSource, media: StreamedMedia? = nil, duration: Double) -> SongListener.Song {
        SongListener.Song(track: stubTrack("Song", by: "Artist"), source: source, media: media, duration: duration)
    }

    @Test func aStreamedSongIsReadOnlyWhereNeeded() async throws {
        // Long enough for its end to be a small part of it.
        let long = try LongSong("aac-clear", seconds: 600, hasIndex: true)
        let site = try StubServer.host(StubServer.Site(data: Data(long.bytes)))
        let media = StreamedMedia(site, headers: [:], session: StubServer.session)
        let samples = try await SongListener.samples(of: song(.remote(site, headers: [:]), media: media, duration: long.duration), in: 560...600)
        #expect(abs(Double(samples.count) / SongAnalyzer.sampleRate - min(40, long.duration - 560)) < 0.5)
        #expect(samples.contains { abs($0) > 0.01 })
        #expect(try #require(StubServer.site(site)).served < long.bytes.count * 2 / 3)
    }

    @Test func filesAreReadDirectly() async throws {
        let samples = try await SongListener.samples(of: song(.file(try Fixture.url("flac-clear")), duration: 3), in: 1...3)
        #expect(abs(Double(samples.count) / SongAnalyzer.sampleRate - 2) < 0.2)
    }
}
