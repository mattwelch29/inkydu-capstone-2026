import AVFoundation
import Combine
import CryptoKit
import Foundation

enum NarrationStyle {
    case story
    case prompt
    case feedback

    // tuned for pacing differences between narration vs prompts
    var rate: Float {
        switch self {
        case .story:
            return 0.31
        case .prompt:
            return 0.35
        case .feedback:
            return 0.34
        }
    }

    var pitchMultiplier: Float {
        switch self {
        case .story:
            return 1.12
        case .prompt:
            return 1.16
        case .feedback:
            return 1.1
        }
    }

    var preUtteranceDelay: TimeInterval {
        switch self {
        case .story:
            return 0.03
        case .prompt:
            return 0.02
        case .feedback:
            return 0.01
        }
    }

    var postUtteranceDelay: TimeInterval {
        switch self {
        case .story:
            return 0.14
        case .prompt:
            return 0.08
        case .feedback:
            return 0.06
        }
    }
}

final class NarrationManager: NSObject, ObservableObject, AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate {
    @Published private(set) var isSpeaking = false
    @Published private(set) var isPaused = false
    @Published private(set) var isMouthOpen = false
    // Real measured playback position, for word-by-word read-along highlighting —
    // driven by AVAudioPlayer's own clock, not a fabricated/estimated timer. Only
    // meaningful during pre-rendered playback; stays untouched during live
    // AVSpeechSynthesizer fallback (no alignment data exists for on-the-fly speech).
    @Published private(set) var currentPlaybackTime: TimeInterval = 0
    // Set whenever this exact line had no pre-rendered Sarah audio and fell back to
    // on-device AVSpeechSynthesizer — surfaced in the developer debug overlay
    // (final-ux-stabilization item #24) so missing Sarah assets/render gaps are caught
    // before a demo, not discovered live on stage.
    @Published private(set) var lastPlaybackUsedLocalFallback = false

    var duration: TimeInterval {
        audioPlayer?.duration ?? 0
    }

    var isPlaying: Bool {
        audioPlayer?.isPlaying ?? (synthesizer.isSpeaking && !synthesizer.isPaused)
    }

    private let synthesizer = AVSpeechSynthesizer()
    private var audioPlayer: AVAudioPlayer?
    private var finishHandler: (() -> Void)?
    private var currentStyle: NarrationStyle = .story
    private var mouthCloseTask: Task<Void, Never>?
    private var mouthLoopTask: Task<Void, Never>?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    // Every line spoken in this app is drawn from InkyduEngine's fixed approved-line
    // library or a story JSON's own fixed text (invariant 1) — never freeform generation
    // — so the full space of possible lines is enumerable ahead of time.
    // scripts/render-narration.py pre-renders each one as expressive narration audio,
    // keyed by a hash of its exact text; this looks that up first and only falls back to
    // live on-device synthesis if a given line hasn't been (or can't be) pre-rendered —
    // never stall (invariant 5).
    func speak(
        _ text: String,
        style: NarrationStyle = .story,
        onFinish: (() -> Void)? = nil
    ) {
        stop()

        finishHandler = onFinish
        currentStyle = style
        isSpeaking = true
        isPaused = false
        isMouthOpen = false

        configureAudioSessionForSpeech()

        if let url = Self.prerenderedAudioURL(for: text),
           let player = try? AVAudioPlayer(contentsOf: url),
           player.play() {
            lastPlaybackUsedLocalFallback = false
            player.delegate = self
            audioPlayer = player
            startMouthLoop()
            return
        }

        // Either there's no pre-rendered file for this exact text, or the bundled file
        // failed to load/start playback — fall back to live synthesis rather than stall
        // (invariant 5).
        lastPlaybackUsedLocalFallback = true
        speakLive(text, style: style)
    }

    // Plays each text in order, chained via onFinish, instead of joining them into
    // one string first. Each piece independently resolves its own pre-rendered
    // Sarah audio file — this is what keeps a runtime-assembled reply (e.g. a
    // template prefix + a story's own hint text) from silently falling back to
    // on-device AVSpeechSynthesizer just because the *combined* string was never
    // itself pre-rendered as a single asset (see InkyduTurnPlan.narrationSegments).
    func speakSequence(
        _ texts: [String],
        style: NarrationStyle = .story,
        onFinish: (() -> Void)? = nil
    ) {
        let cleaned = texts
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard let first = cleaned.first else {
            onFinish?()
            return
        }
        let remaining = Array(cleaned.dropFirst())
        speak(first, style: style) { [weak self] in
            self?.speakSequence(remaining, style: style, onFinish: onFinish)
        }
    }

    private func speakLive(_ text: String, style: NarrationStyle) {
        let utterance = AVSpeechUtterance(string: speechOptimizedText(from: text, style: style))
        utterance.voice = preferredSamanthaVoice()

        utterance.rate = style.rate
        utterance.pitchMultiplier = style.pitchMultiplier
        utterance.volume = 0.96
        utterance.preUtteranceDelay = style.preUtteranceDelay
        utterance.postUtteranceDelay = style.postUtteranceDelay

        synthesizer.speak(utterance)
    }

    func pause() {
        if let player = audioPlayer {
            guard player.isPlaying else { return }
            player.pause()
            isPaused = true
            mouthLoopTask?.cancel()
            mouthLoopTask = nil
            isMouthOpen = false
            return
        }

        guard synthesizer.isSpeaking, !synthesizer.isPaused else { return }
        _ = synthesizer.pauseSpeaking(at: .word)
    }

    // Used specifically when handing audio off to a live ElevenLabs conversation
    // (AudioConversationCoordinator.enterLiveConversation). An AVAudioPlayer is
    // paused normally (preserves currentTime for an exact-position resume). A live
    // AVSpeechSynthesizer utterance is fully STOPPED instead of paused:
    // pauseSpeaking(at:) only suspends output, it does not tear down the
    // synthesizer's own internal AVAudioEngine, which can keep holding the
    // input/output hardware path — a plausible contributor to the physically
    // observed "AUIOClient_StartIO failed (561145187)" / "!rec" failure when
    // LiveKit's engine then tries to start recording. The caller must replay the
    // current prompt from scratch afterward (isPaused is false here, exactly like
    // stop()) — continueSpeaking() has nothing to continue once stopped.
    func pauseForLiveConversation() {
        if audioPlayer != nil {
            pause()
            return
        }
        stop()
    }

    func resume() {
        if let player = audioPlayer {
            guard isPaused else { return }
            configureAudioSessionForSpeech()
            isPaused = false
            player.play()
            startMouthLoop()
            return
        }

        guard synthesizer.isPaused else { return }
        configureAudioSessionForSpeech()
        _ = synthesizer.continueSpeaking()
    }

    func stop() {
        mouthCloseTask?.cancel()
        mouthCloseTask = nil
        mouthLoopTask?.cancel()
        mouthLoopTask = nil

        if let player = audioPlayer {
            player.stop()
            audioPlayer = nil
        }

        if synthesizer.isSpeaking || synthesizer.isPaused {
            synthesizer.stopSpeaking(at: .immediate)
        }

        isSpeaking = false
        isPaused = false
        isMouthOpen = false
        currentPlaybackTime = 0
        finishHandler = nil
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        guard player === audioPlayer else { return }
        finishPrerenderedPlayback()
    }

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        guard player === audioPlayer else { return }
        finishPrerenderedPlayback()
    }

    private func finishPrerenderedPlayback() {
        mouthLoopTask?.cancel()
        mouthLoopTask = nil
        audioPlayer = nil
        isSpeaking = false
        isPaused = false
        isMouthOpen = false

        let handler = finishHandler
        finishHandler = nil
        handler?()
    }

    // No per-word timing is available for pre-rendered playback (unlike
    // AVSpeechSynthesizerDelegate's willSpeakRangeOfSpeechString), so this approximates
    // the same "still alive, still talking" mouth-open/closed cue with a steady toggle
    // for as long as playback continues.
    // Also publishes currentPlaybackTime on the same tick — one shared loop, not a
    // second timer dedicated to read-along highlighting.
    private func startMouthLoop() {
        mouthLoopTask?.cancel()
        mouthLoopTask = Task { @MainActor in
            while !Task.isCancelled {
                guard let player = self.audioPlayer, player.isPlaying else { break }
                self.isMouthOpen.toggle()
                self.currentPlaybackTime = player.currentTime
                try? await Task.sleep(nanoseconds: 180_000_000)
            }
        }
    }

    // Static: pure functions of `text`, no instance state — and exposed so
    // audit/coverage tests can check asset coverage using the exact same
    // resolution `speak(_:)` uses internally, instead of duplicating the hash
    // scheme (must stay in sync with scripts/render-narration.py's `audio_key`).
    static func prerenderedAudioKey(for text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let digest = SHA256.hash(data: Data(trimmed.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return String(hex.prefix(20))
    }

    static func prerenderedAudioURL(for text: String) -> URL? {
        let key = prerenderedAudioKey(for: text)
        return Bundle.main.url(forResource: key, withExtension: "mp3", subdirectory: "NarrationAudio")
    }

    /// Whether `text` has a bundled, pre-rendered Sarah audio file.
    static func hasPrerenderedAudio(for text: String) -> Bool {
        prerenderedAudioURL(for: text) != nil
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        isSpeaking = true
        isPaused = false
        isMouthOpen = false
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didPause utterance: AVSpeechUtterance) {
        mouthCloseTask?.cancel()
        mouthCloseTask = nil
        isSpeaking = true
        isPaused = true
        isMouthOpen = false
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didContinue utterance: AVSpeechUtterance) {
        isSpeaking = true
        isPaused = false
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        mouthCloseTask?.cancel()
        mouthCloseTask = nil
        isSpeaking = false
        isPaused = false
        isMouthOpen = false

        let handler = finishHandler
        finishHandler = nil
        handler?()
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        mouthCloseTask?.cancel()
        mouthCloseTask = nil
        isSpeaking = false
        isPaused = false
        isMouthOpen = false
        finishHandler = nil
    }

    func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer,
        willSpeakRangeOfSpeechString characterRange: NSRange,
        utterance: AVSpeechUtterance
    ) {
        let utteranceText = utterance.speechString as NSString
        let token = utteranceText.substring(with: characterRange)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !token.isEmpty else { return }

        // Ignore punctuation tokens so the mouth doesn't flicker
        if token.rangeOfCharacter(from: .alphanumerics) == nil {
            mouthCloseTask?.cancel()
            mouthCloseTask = nil
            isMouthOpen = false
            return
        }

        isMouthOpen = true
        scheduleMouthClose(for: token)
    }

    // Plain playback, not .playAndRecord — this manager only ever plays pre-rendered or
    // synthesized narration, it never records. Requesting record capability it doesn't
    // need was unnecessary session ownership that could conflict with
    // AudioConversationCoordinator's mutual-exclusion contract (final-ux-stabilization
    // item #21: "NarrationManager should not unnecessarily use .playAndRecord for
    // ordinary pre-rendered narration").
    // Set once by StoryExperienceViewModel after both this manager and
    // AudioConversationCoordinator exist. `configureAudioSessionForSpeech()` skips
    // touching AVAudioSession entirely when this returns false — a live
    // ElevenLabs conversation (or a transition into/out of one) owns audio, and
    // per the fix spec, NarrationManager "must not call setCategory(.playback) /
    // setActive(...) / setMode(.spokenAudio)" during those states. This is
    // enforced here structurally, not just assumed from call-site ordering.
    var isOwnedByLocalPlayback: () -> Bool = { true }

    private func configureAudioSessionForSpeech() {
        guard isOwnedByLocalPlayback() else { return }
        do {
            let audioSession = AVAudioSession.sharedInstance()
            try audioSession.setCategory(
                .playback,
                mode: .spokenAudio,
                options: [.duckOthers]
            )
            try audioSession.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            print("Audio session setup failed: \(error.localizedDescription)")
        }
    }

    private func speechOptimizedText(from text: String, style: NarrationStyle) -> String {
        var spokenText = text.trimmingCharacters(in: .whitespacesAndNewlines)

        // avoid awkward TTS pronunciations/pacing issues
        spokenText = spokenText.replacingOccurrences(of: " VS ", with: " versus ")
        spokenText = spokenText.replacingOccurrences(of: "&", with: " and ")
        spokenText = spokenText.replacingOccurrences(of: "McFluff's", with: "McFluffs")
        spokenText = spokenText.replacingOccurrences(of: "PUT THOSE RIGHT BACK!", with: "Put those right back!")

        spokenText = spokenText.replacingOccurrences(of: ": ", with: ". ")
        spokenText = spokenText.replacingOccurrences(of: " - ", with: ", ")
        spokenText = spokenText.replacingOccurrences(of: "—", with: ", ")
        spokenText = spokenText.replacingOccurrences(of: ";", with: ".")

        if style == .story {
            spokenText = spokenText.replacingOccurrences(of: "! ", with: "!  ")
            spokenText = spokenText.replacingOccurrences(of: "? ", with: "?  ")
            spokenText = spokenText.replacingOccurrences(of: ". ", with: ".  ")
        }

        while spokenText.contains("   ") {
            spokenText = spokenText.replacingOccurrences(of: "   ", with: "  ")
        }

        return spokenText
    }

    private func preferredSamanthaVoice() -> AVSpeechSynthesisVoice? {
        let samanthaVoices = AVSpeechSynthesisVoice.speechVoices()
            .filter { voice in
                voice.name == "Samantha" && voice.language.hasPrefix("en-US")
            }
            .sorted { qualityRank(for: $0.quality) > qualityRank(for: $1.quality) }

        return samanthaVoices.first
            ?? AVSpeechSynthesisVoice(identifier: "com.apple.voice.compact.en-US.Samantha")
            ?? AVSpeechSynthesisVoice(language: "en-US")
    }

    private func qualityRank(for quality: AVSpeechSynthesisVoiceQuality) -> Int {
        switch quality {
        case .premium:
            return 3
        case .enhanced:
            return 2
        default:
            return 1
        }
    }

    private func scheduleMouthClose(for token: String) {
        mouthCloseTask?.cancel()

        let delay = estimatedMouthOpenDuration(for: token)
        mouthCloseTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            guard self.isSpeaking, !self.isPaused else { return }
            self.isMouthOpen = false
        }
    }

    private func estimatedMouthOpenDuration(for token: String) -> TimeInterval {
        let cleanedCount = token
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .joined()
            .count

        let baseDuration: TimeInterval
        switch currentStyle {
        case .story:
            baseDuration = 0.18
        case .prompt:
            baseDuration = 0.15
        case .feedback:
            baseDuration = 0.14
        }

        let extraDuration = min(Double(cleanedCount), 10.0) * 0.012
        return min(max(baseDuration + extraDuration, 0.14), 0.34)
    }
}
