// The files of the speech model that runs on this Mac (flisk-sh/control ADR 0020, also its VoicePack.swift). Flisk Inference serves them, cut in parts. Each file is checked
// against the checksum written here before it is used. The list is inference's services/app/web/src/voice-files.json.
import CryptoKit
import Foundation

enum ControlVoicePack {
  static let path = "c2e03f26442ab2e4b9e14c3919a85eede2f86d84-4m"
  static let partBytes = 4194304
  static let vad = "silero_vad.onnx.gz"
  static let files: [String: (bytes: Int, sha256: String)] = [
    "silero_vad.onnx.gz": (bytes: 1936861, sha256: "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13"),
    "bg-sr-hr-bs-sl-mk.tzf.gz": (bytes: 36792926, sha256: "633afa5ce0d5f8395bf340c40d74135e8c688e9039d7a29b2f3793ceb1fe55a9"),
    "en-es-it-pt.tzf.gz": (bytes: 32201841, sha256: "7f2dcfcf16abd076769291aff538afa48ae08697c1ec69b90c7b9896f28b2e20"),
    "en-ru-uk.tzf.gz": (bytes: 33400935, sha256: "5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53"),
    "fr-de.tzf.gz": (bytes: 32274593, sha256: "bad824503ae2250abab9004e36e863746e540209e01200a2294314e185a6b226"),
    "hi-mr-ur.tzf.gz": (bytes: 31845599, sha256: "5f537351717b1770462a9d5b5c073e02a8f861b7610afcf517f7b7127cff3840"),
    "nl-sv-no-da-is-af.tzf.gz": (bytes: 38278216, sha256: "f3953e13b986071c11fc333ae6d9ca973fc0a67e9364fb5203e4ac7082e8d234"),
    "pl-cs-sk.tzf.gz": (bytes: 31813790, sha256: "571550b959e5214de3d8426db75cf108eda63bb532795200c32f0838fbb91849"),
    "tr-az.tzf.gz": (bytes: 31313514, sha256: "84120b4649fa4d0d44888ef149d03cac9e4cdfd895d3dd17739f07cc63c85f67")
  ]
  /// Which pack hears which language.
  static let packs: [String: String] = ["en": "en-ru-uk.tzf.gz", "ru": "en-ru-uk.tzf.gz", "uk": "en-ru-uk.tzf.gz", "es": "en-es-it-pt.tzf.gz", "it": "en-es-it-pt.tzf.gz", "pt": "en-es-it-pt.tzf.gz", "fr": "fr-de.tzf.gz", "de": "fr-de.tzf.gz", "pl": "pl-cs-sk.tzf.gz", "cs": "pl-cs-sk.tzf.gz", "sk": "pl-cs-sk.tzf.gz", "bg": "bg-sr-hr-bs-sl-mk.tzf.gz", "sr": "bg-sr-hr-bs-sl-mk.tzf.gz", "hr": "bg-sr-hr-bs-sl-mk.tzf.gz", "bs": "bg-sr-hr-bs-sl-mk.tzf.gz", "sl": "bg-sr-hr-bs-sl-mk.tzf.gz", "mk": "bg-sr-hr-bs-sl-mk.tzf.gz", "nl": "nl-sv-no-da-is-af.tzf.gz", "sv": "nl-sv-no-da-is-af.tzf.gz", "da": "nl-sv-no-da-is-af.tzf.gz", "is": "nl-sv-no-da-is-af.tzf.gz", "af": "nl-sv-no-da-is-af.tzf.gz", "tr": "tr-az.tzf.gz", "az": "tr-az.tzf.gz", "hi": "hi-mr-ur.tzf.gz", "mr": "hi-mr-ur.tzf.gz", "ur": "hi-mr-ur.tzf.gz"]

  /// The languages this Mac can hear by itself.
  static let languages: [String] = packs.keys.sorted()
  static func pack(_ language: String) -> String? { packs[language] }
  /// The first language of the Mac that has a pack. "" when none has one: Flisk hears then.
  static func usual(_ preferred: [String] = Locale.preferredLanguages) -> String {
    preferred.map { String($0.prefix(2)).lowercased() }.first { packs[$0] != nil } ?? ""
  }

  /// One file from Flisk, whole and checked. nil: not now.
  static func fetch(_ name: String, session: URLSession = .shared) async -> Data? {
    guard let f = files[name] else { return nil }
    var whole = Data()
    for i in 0..<((f.bytes + partBytes - 1) / partBytes) {
      let url = URL(string: ControlAccounts.origin + "/voice/tinyasr/\(path)/\(name).\(i)")!
      guard let (data, r) = try? await session.data(from: url, delegate: ControlSameHost(origin: url)),
            (r as? HTTPURLResponse)?.statusCode == 200 else { return nil }
      whole += data
    }
    return checked(whole, name) ? whole : nil
  }

  static func checked(_ data: Data, _ name: String) -> Bool {
    guard let f = files[name], data.count == f.bytes else { return false }
    return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() == f.sha256
  }
}

/// The sound inside the plain WAV that `wav` writes, as numbers from -1 to 1.
func controlSamples(_ wav: Data) -> [Float] {
  let body = [UInt8](wav.dropFirst(44))
  return stride(from: 0, to: body.count - 1, by: 2).map { Float(Int16(bitPattern: UInt16(body[$0]) | UInt16(body[$0 + 1]) << 8)) / 32768 }
}
