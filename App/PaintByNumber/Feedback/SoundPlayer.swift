import AVFoundation
import Foundation
import os

/// Soft, musical feedback sounds, synthesized the first time they're needed (when a painting
/// screen first appears, or at the first sound; no audio assets).
///
/// Painting plays one tune (`PaintingMelody`, kept by `FeedbackEngine`, which hands over each
/// note), a note per fill whatever the color, on a pentatonic scale so its notes can never
/// clash. Each sky (`Sky`) has its own voice: by Sun a
/// bright kalimba, by Moon a celesta-like bell on the same five notes, lower and minor, with a
/// quiet twinkle where a phrase comes to rest; finishing a color or the painting plays the
/// sky's own flourish. A sky's notes are synthesized the first time it plays. Uses the ambient
/// session category: it mixes with the user's music and respects the silent switch.
///
/// The engine and everything below live on `queue`, which plays the sounds in the order they're
/// asked for: starting the engine blocks its caller, on CI's simulator long enough that a
/// painting screen starting it on the main thread stopped answering. Making the engine and its
/// nodes waits on Audio Toolbox's lock too, seconds on CI's simulator while another player's
/// engine started, so they are made on `queue` as well, the first time a sound sets up,
/// not where the player is made (the main thread, as the painting screen first appears).
nonisolated final class SoundPlayer: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.pbordjadze.paintbynumber.sounds", qos: .userInitiated)
    private var madeEngine: AVAudioEngine?
    /// Made at its first use, on `queue` (a `lazy` property is refused in a `nonisolated` type).
    private var engine: AVAudioEngine {
        if let madeEngine { return madeEngine }
        let made = AVAudioEngine()
        madeEngine = made
        return made
    }
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
    private var voices: [AVAudioPlayerNode] = []
    private var nextVoice = 0
    /// Each sky's notes, once it has played (`notes(of:)`).
    private var made: [Sky: [AVAudioPCMBuffer]] = [:]
    /// The Moon's twinkles: each of its notes an octave up.
    private var twinkles: [AVAudioPCMBuffer] = []
    private var thud: AVAudioPCMBuffer?
    #if UNRELEASED
    /// The hidden modes' sounds (`EraVoice`), each synthesized the first time it plays.
    private var eraMade: [EraVoice: AVAudioPCMBuffer] = [:]
    /// The voice of the hidden modes' long sounds (a passage, an era's bell, a finish), so the
    /// short ones going round `voices` never cut one off.
    private var madeLongVoice: AVAudioPlayerNode?
    private var longVoice: AVAudioPlayerNode {
        if let madeLongVoice { return madeLongVoice }
        let made = AVAudioPlayerNode()
        madeLongVoice = made
        return made
    }
    #endif
    private var isBuilt = false
    private var isSetUp = false
    private let clock = ContinuousClock()
    /// When the last sound was asked for: the engine rests once nothing has played for `restAfter`.
    private var lastSound: ContinuousClock.Instant?
    /// Longer than any sound and its delay. Running, the engine kept the audio hardware awake and
    /// the app at about 1% CPU on the gallery after any painting (Mac's sweep, painting-company
    /// row 263); `setUpIfNeeded` starts it again for the next sound.
    private static let restAfter: Duration = .seconds(8)
    /// The voices sounds take in turn.
    private static let roundVoices = 10
    private let playsAloud: Bool

    /// `playsAloud` false keeps the audio engine off: a test sees what would play (`played()`) and
    /// hears nothing.
    init(playsAloud: Bool = true) {
        self.playsAloud = playsAloud
    }

    /// Sun: D major pentatonic over two octaves from D4, a tone above the C the app first played.
    static let sunScale: [Double] = [293.66, 329.63, 369.99, 440.00, 493.88, 587.33, 659.26, 739.99, 880.00, 987.77, 1174.66, 1318.51]
    /// Moon: the same five notes as their minor, from the B below, so the tune sits lower.
    static let moonScale: [Double] = [246.94] + sunScale.dropLast()

    static func scale(of sky: Sky) -> [Double] {
        switch sky {
        case .sun: sunScale
        case .moon: moonScale
        }
    }

    /// The bell rings longer than the kalimba, so it plays a little softer.
    private static func level(of sky: Sky) -> Float {
        switch sky {
        case .sun: 1
        case .moon: 0.85
        }
    }

    /// Starts the engine and synthesizes `sky`'s notes, so the first stroke isn't late.
    func prepare(sky: Sky) {
        queue.async { [self] in
            guard setUpIfNeeded() else { return }
            _ = notes(of: sky)
            restWhenQuiet()
        }
    }

    /// One sound of a moment: which of the player's buffers, how loud, and how long after the
    /// moment it starts.
    struct Cue: Equatable, Sendable {
        enum Voice: Equatable, Sendable {
            /// The note at `index` of `sky`'s scale, in the sky's voice.
            case note(Sky, index: Int)
            /// The twinkle an octave above the Moon's note at `index`.
            case twinkle(index: Int)
            case thud
            #if UNRELEASED
            /// One of the hidden modes' sounds (`EraSounds`), whole in one buffer.
            case era(EraVoice)
            #endif
        }
        var voice: Voice
        var volume: Float
        var delay: TimeInterval = 0
    }

    /// Plays the tune's `note`, and the Moon's twinkle where its phrase rests. `velocity` 0…1.
    func paint(_ note: PaintingMelody.Note, velocity: Float) {
        perform(Self.paintCues(note, velocity: velocity))
    }

    static func paintCues(_ note: PaintingMelody.Note, velocity: Float) -> [Cue] {
        let volume = (0.18 + 0.22 * min(max(velocity, 0), 1)) * level(of: note.sky)
        var cues = [Cue(voice: .note(note.sky, index: note.index), volume: volume)]
        if note.sky == .moon, note.endsPhrase {
            cues.append(Cue(voice: .twinkle(index: note.index), volume: volume * 0.35, delay: 0.12))
        }
        return cues
    }

    func reject() {
        perform(Self.rejectCues)
    }

    static let rejectCues = [Cue(voice: .thud, volume: 0.35)]

    /// A little rising arpeggio from the tune's latest note `latest`, in `sky`; the Moon's is slower.
    func colorComplete(sky: Sky, from latest: Int) {
        perform(Self.colorCompleteCues(sky: sky, from: latest))
    }

    static func colorCompleteCues(sky: Sky, from latest: Int) -> [Cue] {
        let root = min(latest, scale(of: sky).count - 5)
        let (start, step) = sky == .sun ? (0.12, 0.085) : (0.14, 0.12)
        return [0, 2, 4].enumerated().map { k, interval in
            Cue(voice: .note(sky, index: root + interval), volume: 0.3 * level(of: sky), delay: start + step * Double(k))
        }
    }

    /// A glass poured into a Stained Glass window (painting-company row 366): a clear bell, the
    /// twinkle an octave above the Moon's note at `index` (`glassNote`), with that note soft under
    /// it. `velocity` 0…1.
    func glass(index: Int, velocity: Float) {
        perform(Self.glassCues(index: index, velocity: velocity))
    }

    static func glassCues(index: Int, velocity: Float) -> [Cue] {
        let i = min(max(index, 0), moonScale.count - 1), v = min(max(velocity, 0), 1)
        return [Cue(voice: .twinkle(index: i), volume: 0.16 + 0.14 * v),
                Cue(voice: .note(.moon, index: i), volume: (0.06 + 0.06 * v) * level(of: .moon), delay: 0.02)]
    }

    /// The note a glass rings at: pale glass high, deep glass low, on the Moon's scale.
    static func glassNote(lightness: Float) -> Int {
        let t = min(max((lightness - 0.35) / 0.5, 0), 1)
        return Int((t * Float(moonScale.count - 1)).rounded())
    }

    /// The finale in `sky`. Sun: a bright run up every note to an open, sunlit chord. Moon: a
    /// slower, softer run down that settles on a warm low chord, one star left ringing above it.
    func celebrate(sky: Sky) {
        perform(Self.celebrateCues(sky: sky))
    }

    static func celebrateCues(sky: Sky) -> [Cue] {
        let count = scale(of: sky).count
        var cues: [Cue] = []
        switch sky {
        case .sun:
            for i in 0..<count {
                cues.append(Cue(voice: .note(.sun, index: i), volume: 0.22 + 0.01 * Float(i), delay: 0.07 * Double(i)))
            }
            for i in [5, 7, 9, 11] {
                cues.append(Cue(voice: .note(.sun, index: i), volume: 0.28, delay: 0.07 * Double(count) + 0.12))
            }
        case .moon:
            let soft = level(of: .moon)
            for (k, i) in (0..<count).reversed().enumerated() {
                cues.append(Cue(voice: .note(.moon, index: i), volume: (0.24 - 0.005 * Float(k)) * soft, delay: 0.1 * Double(k)))
            }
            let chord = 0.1 * Double(count) + 0.15
            for i in [0, 1, 3, 4] {
                cues.append(Cue(voice: .note(.moon, index: i), volume: 0.26 * soft, delay: chord))
            }
            cues.append(Cue(voice: .twinkle(index: 5), volume: 0.2, delay: chord + 0.35))
        }
        return cues
    }

    #if UNRELEASED
    /// Plays one of the hidden modes' sounds (`EraSounds`).
    func play(_ voice: EraVoice, volume: Float, delay: TimeInterval = 0) {
        perform([Cue(voice: .era(voice), volume: volume, delay: delay)])
    }

    /// Starts the engine and synthesizes `voices` ahead, so the first of them isn't late.
    func prepare(_ voices: [EraVoice]) {
        queue.async { [self] in
            guard setUpIfNeeded() else { return }
            for voice in voices { _ = eraBuffer(voice) }
            restWhenQuiet()
        }
    }

    private func eraBuffer(_ voice: EraVoice) -> AVAudioPCMBuffer {
        if let made = eraMade[voice] { return made }
        let made = buffer(EraSynth.samples(of: voice, sampleRate: format.sampleRate))
        eraMade[voice] = made
        return made
    }
    #endif

    #if DEBUG
    /// The cues asked to play, in order, whether or not the engine could start (on `queue`): `played()`.
    private var asked: [Cue] = []

    /// What was asked to play so far, once the work asked before this call has run.
    func played() -> [Cue] { queue.sync { asked } }

    /// The samples a cue's voice plays: the buffer `perform` hands the engine for it (the thud, made
    /// with the engine's graph, is made here for a player whose engine never starts).
    func samples(of voice: Cue.Voice) -> [Float]? {
        queue.sync {
            if thud == nil { thud = buffer(ToneSynth.thud(sampleRate: format.sampleRate)) }
            guard let buffer = buffer(of: voice), let channel = buffer.floatChannelData?[0] else { return nil }
            return Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
        }
    }
    #endif

    // MARK: Engine (on `queue`)

    /// Plays `cues` in order, on `queue`.
    private func perform(_ cues: [Cue]) {
        queue.async { [self] in
            #if DEBUG
            asked.append(contentsOf: cues)
            #endif
            guard setUpIfNeeded() else { return }
            for cue in cues {
                guard let buffer = buffer(of: cue.voice) else { continue }
                #if DEBUG
                TourLog.trace("sound", "frames=%d\tvolume=%.3f\tdelay=%.3f", buffer.frameLength, cue.volume, cue.delay)
                #endif
                play(buffer, volume: cue.volume, delay: cue.delay, on: node(for: cue.voice))
            }
        }
    }

    private func buffer(of voice: Cue.Voice) -> AVAudioPCMBuffer? {
        switch voice {
        case let .note(sky, index): notes(of: sky)[index]
        case let .twinkle(index): twinkle(index)
        case .thud: thud
        #if UNRELEASED
        case let .era(voice): eraBuffer(voice)
        #endif
        }
    }

    private func setUpIfNeeded() -> Bool {
        guard playsAloud else { return false }
        if isSetUp {
            if !engine.isRunning { try? engine.start() }
            return engine.isRunning
        }
        let start = clock.now
        // The graph is built once: a start that fails (a call holding the audio session) is retried
        // by the next sound without attaching another ten nodes.
        if !isBuilt {
            for _ in 0..<Self.roundVoices {
                let voice = AVAudioPlayerNode()
                engine.attach(voice)
                engine.connect(voice, to: engine.mainMixerNode, format: format)
                voices.append(voice)
            }
            #if UNRELEASED
            engine.attach(longVoice)
            engine.connect(longVoice, to: engine.mainMixerNode, format: format)
            voices.append(longVoice)
            #endif
            engine.mainMixerNode.outputVolume = 0.8
            thud = buffer(ToneSynth.thud(sampleRate: format.sampleRate))
            isBuilt = true
        }
        do {
            try AVAudioSession.sharedInstance().setCategory(.ambient, options: [.mixWithOthers])
            engine.prepare()
            try engine.start()
            for voice in voices { voice.play() }
            isSetUp = true
            let took = clock.now - start
            Log.feedback.notice("Sounds ready in \(String(describing: took), privacy: .public)")
            return true
        } catch {
            Log.feedback.error("Sounds unavailable: \(String(describing: error), privacy: .public)")
            return false
        }
    }

    /// `sky`'s notes, synthesized the first time they're asked for.
    private func notes(of sky: Sky) -> [AVAudioPCMBuffer] {
        if let notes = made[sky] { return notes }
        let rate = format.sampleRate
        let notes = Self.scale(of: sky).map { frequency in
            buffer(sky == .sun ? ToneSynth.kalimba(frequency: frequency, sampleRate: rate)
                               : ToneSynth.celesta(frequency: frequency, sampleRate: rate))
        }
        made[sky] = notes
        return notes
    }

    /// The twinkle an octave above the Moon's note `index`.
    private func twinkle(_ index: Int) -> AVAudioPCMBuffer {
        if twinkles.isEmpty {
            twinkles = Self.moonScale.map { buffer(ToneSynth.twinkle(frequency: 2 * $0, sampleRate: format.sampleRate)) }
        }
        return twinkles[index]
    }

    /// The voice a cue plays on: the next of `voices` going round, or the long sounds' own.
    private func node(for voice: Cue.Voice) -> AVAudioPlayerNode? {
        #if UNRELEASED
        switch voice {
        case .era(.passage), .era(.lit), .era(.finale): return longVoice
        default: return nil
        }
        #else
        return nil
        #endif
    }

    private func play(_ buffer: AVAudioPCMBuffer, volume: Float, delay: TimeInterval = 0, on node: AVAudioPlayerNode? = nil) {
        let voice: AVAudioPlayerNode
        if let node {
            voice = node
        } else {
            // The long sounds' voice is last in `voices` and never taken going round.
            voice = voices[nextVoice]
            nextVoice = (nextVoice + 1) % Self.roundVoices
        }
        voice.volume = volume
        if delay > 0, let nodeTime = voice.lastRenderTime, let playerTime = voice.playerTime(forNodeTime: nodeTime) {
            let start = AVAudioTime(
                sampleTime: playerTime.sampleTime + AVAudioFramePosition(delay * format.sampleRate),
                atRate: format.sampleRate)
            voice.scheduleBuffer(buffer, at: start, options: [], completionHandler: nil)
        } else if delay > 0 {
            // An engine just started again after resting has no render time yet: the note waits on
            // the queue instead, so a flourish keeps its rhythm rather than sounding as one chord.
            let held = Held(buffer: buffer)
            queue.asyncAfter(deadline: .now() + delay) { [self] in
                play(held.buffer, volume: volume, on: node)
            }
            return
        } else {
            voice.scheduleBuffer(buffer, at: nil, options: .interrupts, completionHandler: nil)
        }
        if !voice.isPlaying { voice.play() }
        restWhenQuiet()
    }

    /// Pauses the engine now: the app left the foreground, where it kept rendering (the Mac's
    /// interruptions round, painting-company row 263). The next sound starts it again.
    func rest() {
        queue.async { [self] in
            if isBuilt, engine.isRunning { engine.pause() }
        }
    }

    /// A buffer carried to a later turn of `queue`, which alone touches it.
    private struct Held: @unchecked Sendable {
        let buffer: AVAudioPCMBuffer
    }

    /// Pauses the engine once `restAfter` has passed with no sound asked for.
    private func restWhenQuiet() {
        lastSound = clock.now
        queue.asyncAfter(deadline: .now() + .milliseconds(8_500)) { [self] in
            guard let lastSound, clock.now - lastSound >= Self.restAfter, engine.isRunning else { return }
            engine.pause()
        }
    }

    private func buffer(_ samples: [Float]) -> AVAudioPCMBuffer {
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))!
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { src in
            buffer.floatChannelData![0].update(from: src.baseAddress!, count: samples.count)
        }
        return buffer
    }
}
