// Hears the person, for Control. Also in flisk-sh/control (Sources/TalkCore/Hearing.swift and Sources/TalkMac/Listener.swift).
// This Mac finds where somebody speaks. Only those pieces go to Flisk inference, which turns them into words and does not keep them.
// Nothing is written to disk, and no Apple speech service or setting is used.
import AVFoundation

/// Why listening ended without words.
enum ControlDeaf: Equatable, Error { case quiet, limit, failed(String) }

/// What the panel needs from something that hears. The self-test puts words in without a microphone.
@MainActor protocol ControlHearing: AnyObject {
  func start(onPartial: @escaping @MainActor (String) -> Void, onTurn: @escaping @MainActor (String) -> Void, onDeaf: @escaping @MainActor (ControlDeaf) -> Void) throws
  func cancel()
  var hasSpeech: Bool { get }
  func finish()
}
extension ControlHearing {
  var hasSpeech: Bool { false }
  func finish() {}
}

/// Finds speech in 16 kHz sound and says when to ask for its words. Silence never leaves this type.
struct ControlEars {
  static let rate = 16_000
  private static let frame = 320                // 20 ms
  private(set) var clip: [Int16] = []           // the speech so far, from just before its first sound
  private(set) var silence = 0.0                // seconds since the last voice
  private(set) var covered = false              // the last piece sent holds everything said
  private(set) var full = false
  private(set) var peak = 0.0
  private var rest: [Int16] = [], before: [Int16] = []
  private var floor = 0.0, calm = 0, run = 0, voiced = 0, asked = 0
  var talking: Bool { !clip.isEmpty }

  /// Somebody said something, long enough to be a word.
  var spoke: Bool { voiced >= 8 }
  /// The person says they are done: true when there is speech that has not been sent yet.
  mutating func flush() -> Bool {
    guard spoke, !covered else { return false }
    covered = true; asked = clip.count; return true
  }

  /// True when the clip should be sent now.
  mutating func take(_ s: [Int16]) -> Bool {
    rest += s
    var send = false, at = 0
    while rest.count - at >= Self.frame { if step(rest[at..<at + Self.frame]) { send = true }; at += Self.frame }
    rest.removeFirst(at)
    return send
  }
  mutating func clear() { clip = []; before = []; silence = 0; covered = false; full = false; run = 0; voiced = 0; asked = 0 }

  private mutating func step(_ f: ArraySlice<Int16>) -> Bool {
    let level = (f.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(Self.frame)).squareRoot()
    peak = max(peak, level)
    // How loud the room is: the quietest of the first moments, then it follows slowly.
    if calm < 10 { if level >= 1 { floor = calm == 0 ? min(level, 300) : min(floor, level); calm += 1 } }
    else if level < floor { floor = floor * 0.8 + level * 0.2 }
    else { floor = min(1500, floor * 1.002 + 0.02) }
    let loud = level > max(floor * 3, 90)
    run = loud ? run + 1 : 0
    if !talking {
      before += f
      if before.count > Self.rate * 2 / 5 { before.removeFirst(Self.frame) }
      if run >= 3 { clip = before; voiced = run; silence = 0 }
      return false
    }
    if full { return false }
    clip += f
    if loud { voiced += 1 }
    if run >= 2 { silence = 0; covered = false } else { silence += 0.02 }
    if clip.count >= Self.rate * 14 { full = true; covered = true; return true }
    if silence >= 0.24, !covered {
      if voiced < 8 { if silence >= 0.6 { clear() }; return false }   // a click or a knock
      covered = true; asked = clip.count; return true
    }
    // While they talk: after two seconds, then less and less often, because every piece counts for the daily limit.
    if run >= 2, voiced >= 8, clip.count >= max(Self.rate * 2, asked * 5 / 2) { asked = clip.count; return true }
    return false
  }
}

/// Plain 16 kHz mono 16 bit WAV, the one format Flisk takes.
func controlWav(_ s: [Int16]) -> Data {
  func le<T: FixedWidthInteger>(_ v: T) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }
  let sound = s.withUnsafeBytes { Data($0) }, n = UInt32(sound.count), rate = UInt32(ControlEars.rate)
  var d = Data("RIFF".utf8) + le(36 + n) + Data("WAVEfmt ".utf8) + le(UInt32(16)) + le(UInt16(1)) + le(UInt16(1))
  d += le(rate) + le(rate * 2) + le(UInt16(2)) + le(UInt16(16)) + Data("data".utf8) + le(n)
  return d + sound
}

/// Whisper was trained on films: for noise it can write their closing credits. No request sounds like these.
func controlMadeUp(_ t: String) -> Bool {
  let credits = #"dimatorzok|amara\.org|subtitles by|(thanks|thank you) for watching|дякую за перегляд|спасибо за просмотр|продолжение следует|редактор субтитров|субтитр\S* (созда|сдела|подготов|підготу|делал)"#
  return t.range(of: credits, options: [.regularExpression, .caseInsensitive]) != nil
    || t.range(of: #"^\W*(thank you|thanks|you|bye|ok|okay|ок|окей|hm+|mm+|uh+|um+|дякую|спасибо)\W*$"#, options: [.regularExpression, .caseInsensitive]) != nil
}

/// Turns sound into words while the person talks, and says when they are done. The clock is the sound itself, so tests need no waiting.
@MainActor final class ControlHearer {
  private let ask: @Sendable (Data) async throws -> String
  private let onPartial: @MainActor (String) -> Void, onTurn: @MainActor (String) -> Void, onDeaf: @MainActor (ControlDeaf) -> Void
  private var ears = ControlEars()
  private var time = 0.0, sent = 0, shown = 0, words = "", over = false
  static let patience = 20.0

  init(ask: @escaping @Sendable (Data) async throws -> String, onPartial: @escaping @MainActor (String) -> Void,
       onTurn: @escaping @MainActor (String) -> Void, onDeaf: @escaping @MainActor (ControlDeaf) -> Void) {
    self.ask = ask; self.onPartial = onPartial; self.onTurn = onTurn; self.onDeaf = onDeaf
  }
  func end() { over = true }
  private var finishing = false
  /// Is there anything to act on if the person stops now?
  var hasSpeech: Bool { !words.isEmpty || ears.spoke }
  /// Stop listening, hear the whole of what was said, then act on it.
  func finish() {
    guard !over, !finishing else { return }
    finishing = true
    if ears.flush() { send() }
    settle()
  }

  func take(_ s: [Int16]) {
    guard !over, !finishing else { return }
    time += Double(s.count) / Double(ControlEars.rate)
    if ears.take(s) { send() }
    settle()
  }
  private func send() {
    sent += 1
    let n = sent, ask = ask, sound = controlWav(ears.clip)
    Task { [weak self] in
      do { let t = try await ask(sound); self?.answered(n, t.trimmingCharacters(in: .whitespacesAndNewlines)) }
      catch { self?.failed(n, error as? ControlDeaf ?? .failed(error.localizedDescription)) }
    }
  }

  private func answered(_ n: Int, _ heard: String) {
    guard !over, n > shown else { return }      // an older piece that came late
    let t = controlMadeUp(heard) ? "" : heard
    shown = n
    if !t.isEmpty { words = t; onPartial(t) } else if n == sent, ears.covered { words = ""; ears.clear() }   // it was not speech
    settle()
  }
  private func failed(_ n: Int, _ why: ControlDeaf) {
    guard !over, n > shown else { return }
    if why == .limit || (n == sent && (ears.covered || finishing)) { end(); onDeaf(why) }   // a later piece will bring the words of one lost on the way
  }
  private func settle() {
    guard !over else { return }
    if finishing {
      guard shown == sent else { return }   // the answer is on its way
      end(); return words.isEmpty ? onDeaf(.quiet) : onTurn(words)
    }
    if shown == sent, !words.isEmpty, ears.covered, ears.full || ears.silence >= (controlIsWhole(words) ? 0.3 : 0.7) { end(); return onTurn(words) }
    if time > 3, ears.peak < 1 { end(); return onDeaf(.failed(L("control.no_sound"))) }
    if time > Self.patience, words.isEmpty, shown == sent { end(); onDeaf(.quiet) }
  }
}

/// Speech to text on Flisk inference: no key, no account.
func controlFliskWords(_ url: URL = ControlModelConfig.fliskGuestURL.appendingPathComponent("transcribe")) -> @Sendable (Data) async throws -> String {
  { sound in
    var r = URLRequest(url: url, timeoutInterval: 15)
    r.httpMethod = "POST"; r.setValue("audio/wav", forHTTPHeaderField: "content-type"); r.httpBody = sound
    let (data, res) = try await controlVoiceSession.data(for: r)
    let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    if (res as? HTTPURLResponse)?.statusCode == 200, let t = body?["text"] as? String { return t }
    let code = (body?["error"] as? [String: Any])?["code"] as? String ?? ""
    throw code.hasSuffix("daily_limit") ? ControlDeaf.limit : ControlDeaf.failed(L("control.voice_busy"))
  }
}
private let controlVoiceSession = URLSession(configuration: .ephemeral)

/// Turns whatever the microphone gives (and gives later, after a device change) into 16 kHz mono.
private final class Feeder: @unchecked Sendable {
  private let target = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(ControlEars.rate), channels: 1, interleaved: true)!
  private let out: @Sendable ([Int16]) -> Void
  private let lock = NSLock()
  private var converter: AVAudioConverter?
  init(_ out: @escaping @Sendable ([Int16]) -> Void) { self.out = out }

  func setInput(_ f: AVAudioFormat) { lock.lock(); converter = AVAudioConverter(from: f, to: target); lock.unlock() }

  func feed(_ buf: AVAudioPCMBuffer) {
    lock.lock(); let c = converter; lock.unlock()
    guard let c, c.inputFormat == buf.format else { return }
    let cap = AVAudioFrameCount(Double(buf.frameLength) * target.sampleRate / buf.format.sampleRate) + 32
    guard let o = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: cap) else { return }
    var given = false
    var err: NSError?
    c.convert(to: o, error: &err) { _, status in
      if given { status.pointee = .noDataNow; return nil }
      given = true; status.pointee = .haveData; return buf
    }
    if err == nil, o.frameLength > 0, let p = o.int16ChannelData { out(Array(UnsafeBufferPointer(start: p[0], count: Int(o.frameLength)))) }
  }
}

@MainActor
final class ControlVoice: ControlHearing {
  private var engine: AVAudioEngine?
  private var feeder: Feeder?
  private var observer: NSObjectProtocol?
  private var hearer: ControlHearer?

  func start(onPartial: @escaping @MainActor (String) -> Void, onTurn: @escaping @MainActor (String) -> Void, onDeaf: @escaping @MainActor (ControlDeaf) -> Void) throws {
    cancel()                                    // a second start() begins again cleanly
    guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { throw ControlError(L("control.mic_off")) }
    let h = ControlHearer(ask: ControlLocalVoice.words(), onPartial: onPartial,
                          onTurn: { [weak self] t in self?.cancel(); onTurn(t) }, onDeaf: { [weak self] d in self?.cancel(); onDeaf(d) })
    let feeder = Feeder { [weak h] s in DispatchQueue.main.async { MainActor.assumeIsolated { h?.take(s) } } }
    let engine = AVAudioEngine()
    let format = engine.inputNode.outputFormat(forBus: 0)
    guard format.sampleRate > 0, format.channelCount > 0 else { throw ControlError(L("control.no_mic")) }
    feeder.setInput(format)
    Self.installTap(engine, format, feeder)
    engine.prepare()
    do { try engine.start() } catch {
      engine.inputNode.removeTap(onBus: 0)
      throw ControlError(L("control.no_mic"))
    }
    self.engine = engine; self.feeder = feeder; hearer = h
    // The microphone or its format changed (headphones, another device): carry on with the new format.
    observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated { self?.reconfigure() }
    }
  }

  var hasSpeech: Bool { hearer?.hasSpeech ?? false }
  /// Stop the microphone, then act on everything that was said.
  func finish() {
    engine?.stop()
    hearer?.finish()
  }

  /// Stops listening and drops what was heard.
  func cancel() {
    if let o = observer { NotificationCenter.default.removeObserver(o); observer = nil }
    engine?.stop()
    engine?.inputNode.removeTap(onBus: 0)
    hearer?.end(); hearer = nil; engine = nil; feeder = nil
  }

  private func reconfigure() {
    guard let engine, let feeder else { return }
    engine.inputNode.removeTap(onBus: 0)
    let f = engine.inputNode.outputFormat(forBus: 0)
    guard f.sampleRate > 0, f.channelCount > 0 else { return }   // device gone: wait for the next change
    feeder.setInput(f)
    Self.installTap(engine, f, feeder)
    if !engine.isRunning { engine.prepare(); try? engine.start() }
  }

  // Built outside the main actor on purpose: this closure runs on an audio thread.
  private nonisolated static func installTap(_ engine: AVAudioEngine, _ f: AVAudioFormat, _ feeder: Feeder) {
    engine.inputNode.installTap(onBus: 0, bufferSize: 2048, format: f) { buf, _ in feeder.feed(buf) }
  }

  // MARK: permission, asked the first time the person opens Control

  static func allowed() async -> Bool { await AVCaptureDevice.requestAccess(for: .audio) }
  static var asked: Bool { AVCaptureDevice.authorizationStatus(for: .audio) != .notDetermined }
}
