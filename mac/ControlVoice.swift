// Hears the person, for Control. From flisk-sh/control (Sources/TalkMac/Listener.swift). Apple's on-device recognizer only: if the language is not downloaded we say so, we never
// fall back to Apple's servers. Audio stays in memory and is never written to disk.
import AVFoundation
import Speech

/// Turns whatever the microphone gives (and gives later, after a device change) into 16 kHz mono for the recognizer.
private final class Feeder: @unchecked Sendable {
  private let request: SFSpeechAudioBufferRecognitionRequest
  private let target = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
  private let lock = NSLock()
  private var converter: AVAudioConverter?
  init(_ r: SFSpeechAudioBufferRecognitionRequest) { request = r }

  func setInput(_ f: AVAudioFormat) { lock.lock(); converter = AVAudioConverter(from: f, to: target); lock.unlock() }

  func feed(_ buf: AVAudioPCMBuffer) {
    lock.lock(); let c = converter; lock.unlock()
    guard let c, c.inputFormat == buf.format else { return }
    let cap = AVAudioFrameCount(Double(buf.frameLength) * 16_000 / buf.format.sampleRate) + 32
    guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: cap) else { return }
    var given = false
    var err: NSError?
    c.convert(to: out, error: &err) { _, status in
      if given { status.pointee = .noDataNow; return nil }
      given = true; status.pointee = .haveData; return buf
    }
    if err == nil, out.frameLength > 0 { request.append(out) }
  }
}

/// Why listening ended without words.
enum ControlDeaf: Equatable { case quiet, dictationOff, failed(String) }

/// What the panel needs from something that hears. The self-test puts words in without a microphone.
@MainActor protocol ControlHearing: AnyObject {
  func start(onPartial: @escaping @MainActor (String) -> Void, onTurn: @escaping @MainActor (String) -> Void, onDeaf: @escaping @MainActor (ControlDeaf) -> Void) throws
  func cancel()
}

/// Knows when the person is done: they said something and then paused. Says so too when nobody speaks for a while.
@MainActor final class ControlTurn {
  private let pause: TimeInterval, quick: TimeInterval, patience: TimeInterval
  private let done: @MainActor (String) -> Void, quiet: @MainActor () -> Void
  private var last = "", timer: DispatchWorkItem?
  /// quick: the shorter pause after a complete simple command such as "scroll down".
  init(pause: TimeInterval = 0.9, quick: TimeInterval = 0.4, patience: TimeInterval = 20, done: @escaping @MainActor (String) -> Void, quiet: @escaping @MainActor () -> Void) {
    self.pause = pause; self.quick = quick; self.patience = patience; self.done = done; self.quiet = quiet
    arm(patience) { quiet() }
  }
  func heard(_ t: String) {
    let t = t.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !t.isEmpty, t != last else { return }
    last = t; arm(controlIsWhole(t) ? quick : pause) { [weak self] in self?.finish() }
  }
  func finish() { end(); if last.isEmpty { quiet() } else { done(last) } }
  func end() { timer?.cancel(); timer = nil }
  private func arm(_ s: TimeInterval, _ f: @escaping @MainActor () -> Void) {
    timer?.cancel()
    let w = DispatchWorkItem { MainActor.assumeIsolated { f() } }
    timer = w; DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: w)
  }
}

@MainActor
final class ControlVoice: ControlHearing {
  private let locale: Locale
  private var engine: AVAudioEngine?
  private var request: SFSpeechAudioBufferRecognitionRequest?
  private var task: SFSpeechRecognitionTask?
  private var feeder: Feeder?
  private var observer: NSObjectProtocol?
  private var generation = 0
  private var turn: ControlTurn?
  private var onPartial: (@MainActor (String) -> Void)?, onDeaf: (@MainActor (ControlDeaf) -> Void)?

  init(locale: Locale) { self.locale = locale }

  func start(onPartial: @escaping @MainActor (String) -> Void, onTurn: @escaping @MainActor (String) -> Void, onDeaf: @escaping @MainActor (ControlDeaf) -> Void) throws {
    cancel()                                    // a second start() begins again cleanly
    guard SFSpeechRecognizer.authorizationStatus() == .authorized else {
      throw ControlError("Speech recognition is off. Turn it on in System Settings > Privacy & Security > Speech Recognition.")
    }
    guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
      throw ControlError("The microphone is off. Turn it on in System Settings > Privacy & Security > Microphone.")
    }
    let language = locale.localizedString(forIdentifier: locale.identifier) ?? locale.identifier
    guard let recognizer = SFSpeechRecognizer(locale: locale) else { throw ControlError("I cannot hear \(language) yet.") }
    guard recognizer.supportsOnDeviceRecognition else {
      throw ControlError("\(language) is not on this Mac yet. Add it in System Settings > Keyboard > Dictation and wait for the download. I never send your voice to Apple.")
    }
    guard recognizer.isAvailable else { throw ControlError("Speech recognition is not ready. Try again in a moment.") }

    let req = SFSpeechAudioBufferRecognitionRequest()
    req.requiresOnDeviceRecognition = true      // always
    req.shouldReportPartialResults = true
    req.taskHint = .dictation
    req.addsPunctuation = true
    let feeder = Feeder(req)

    let engine = AVAudioEngine()
    let format = engine.inputNode.outputFormat(forBus: 0)
    guard format.sampleRate > 0, format.channelCount > 0 else { throw ControlError("I cannot find a microphone.") }
    feeder.setInput(format)
    Self.installTap(engine, format, feeder)
    engine.prepare()
    do { try engine.start() } catch {
      engine.inputNode.removeTap(onBus: 0)
      throw ControlError("I could not start the microphone.")
    }

    generation += 1
    let gen = generation
    self.onPartial = onPartial; self.onDeaf = onDeaf
    turn = ControlTurn(done: { [weak self] t in self?.cancel(); onTurn(t) }, quiet: { [weak self] in self?.cancel(); onDeaf(.quiet) })
    self.engine = engine; request = req; self.feeder = feeder
    task = Self.makeTask(recognizer, req) { [weak self] t, final, deaf in
      Task { @MainActor in self?.heard(gen, t, final, deaf) }
    }
    // The microphone or its format changed (headphones, another device): carry on with the new format.
    observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated { self?.reconfigure(gen) }
    }
  }

  /// Stops listening and drops what was heard.
  func cancel() { halt(); teardown() }

  // MARK: inside

  private func heard(_ gen: Int, _ t: String?, _ final: Bool, _ deaf: ControlDeaf?) {
    guard gen == generation else { return }
    if let t { onPartial?(t); turn?.heard(t) }
    if let deaf, deaf != .quiet { let f = onDeaf; cancel(); f?(deaf) } else if final { turn?.finish() }
  }

  private func halt() {
    if let o = observer { NotificationCenter.default.removeObserver(o); observer = nil }
    engine?.stop()
    engine?.inputNode.removeTap(onBus: 0)
  }

  private func teardown() {
    generation += 1                             // late results from the old task are ignored
    task?.cancel(); task = nil
    turn?.end(); turn = nil
    request = nil; engine = nil; feeder = nil; onPartial = nil; onDeaf = nil
  }

  private func reconfigure(_ gen: Int) {
    guard gen == generation, let engine, let feeder else { return }
    engine.inputNode.removeTap(onBus: 0)
    let f = engine.inputNode.outputFormat(forBus: 0)
    guard f.sampleRate > 0, f.channelCount > 0 else { return }   // device gone: wait for the next change
    feeder.setInput(f)
    Self.installTap(engine, f, feeder)
    if !engine.isRunning { engine.prepare(); try? engine.start() }
  }

  // Built outside the main actor on purpose: these closures run on audio and recognizer threads.
  private nonisolated static func installTap(_ engine: AVAudioEngine, _ f: AVAudioFormat, _ feeder: Feeder) {
    engine.inputNode.installTap(onBus: 0, bufferSize: 2048, format: f) { buf, _ in feeder.feed(buf) }
  }
  private nonisolated static func makeTask(_ r: SFSpeechRecognizer, _ req: SFSpeechAudioBufferRecognitionRequest,
                                           _ out: @escaping @Sendable (String?, Bool, ControlDeaf?) -> Void) -> SFSpeechRecognitionTask {
    r.recognitionTask(with: req) { result, error in
      if let result { out(result.bestTranscription.formattedString, result.isFinal, nil) }
      else if let error { out(nil, true, why(error as NSError)) }
    }
  }

  /// Apple's recognizer works only while Siri or Dictation is on, even offline. With both off it accepts the sound and then answers with error 201.
  nonisolated static func why(_ e: NSError) -> ControlDeaf {
    if e.code == 201 || e.localizedDescription.localizedCaseInsensitiveContains("dictation") { return .dictationOff }
    if e.domain == "kAFAssistantErrorDomain", e.code == 1110 { return .quiet }   // no speech detected
    return .failed(e.localizedDescription)
  }

  // MARK: permission, asked the first time the person opens Control

  static func allowed() async -> Bool {
    switch AVCaptureDevice.authorizationStatus(for: .audio) {
    case .authorized: break
    case .notDetermined: guard await AVCaptureDevice.requestAccess(for: .audio) else { return false }
    default: return false
    }
    switch SFSpeechRecognizer.authorizationStatus() {
    case .authorized: return true
    case .notDetermined: return await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) } }
    default: return false
    }
  }
  static func hears(_ l: Locale) -> Bool { SFSpeechRecognizer.supportedLocales().contains { $0.identifier(.bcp47) == l.identifier(.bcp47) } }
  static var asked: Bool { AVCaptureDevice.authorizationStatus(for: .audio) != .notDetermined && SFSpeechRecognizer.authorizationStatus() != .notDetermined }
}
