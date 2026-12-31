// Every AI service Control can plan with, its models, and how to ask a service which models it has.
// The same list is in flisk-sh/control, Sources/TalkCore/Providers.swift.
import Foundation

struct ControlProvider: Sendable, Equatable {
  let id: String, title: String
  /// Where its API starts, ending in /v1.
  let base: String
  /// Suggested models, the first is used until the person picks one. The service's own list is added when it answers.
  let models: [String]
  let keyPage: String

  static let flisk = ControlProvider(id: "flisk", title: "Flisk", base: "https://inference.flisk.si/v1",
    models: ["flisk-wolf-agent", "flisk-wolf-chat", "flisk-wolf-chat-lite"], keyPage: "https://inference.flisk.si")
  static let claude = ControlProvider(id: "claude", title: "Anthropic", base: "https://api.anthropic.com/v1",
    models: ["claude-haiku-5-5", "claude-sonnet-5-5", "claude-opus-5-5"], keyPage: "https://console.anthropic.com/settings/keys")
  static let openai = ControlProvider(id: "openai", title: "OpenAI", base: "https://api.openai.com/v1",
    models: ["gpt-6-luna", "gpt-6.1-terra", "gpt-6.2-sol", "gpt-6.2-astra", "gpt-6-astra"], keyPage: "https://platform.openai.com/api-keys")
  static let openrouter = ControlProvider(id: "openrouter", title: "OpenRouter", base: "https://openrouter.ai/api/v1",
    models: ["openrouter/free"], keyPage: "https://openrouter.ai/keys")
  static let zen = ControlProvider(id: "zen", title: "OpenCode Zen", base: "https://opencode.ai/inference/openai/v1",
    models: ["deepseek-v4.1-flash"], keyPage: "https://opencode.ai/auth")
  static let go = ControlProvider(id: "go", title: "OpenCode Go", base: "https://opencode.ai/zen/go/v1",
    models: [], keyPage: "https://opencode.ai/auth")
  static let fireworks = ControlProvider(id: "fireworks", title: "Nexus (Fireworks)", base: "https://api.fireworks.ai/inference/v1",
    models: [], keyPage: "https://fireworks.ai/account/api-keys")
  static let bedrock = ControlProvider(id: "bedrock", title: "Amazon Bedrock", base: "https://bedrock-mantle.us-east-1.api.aws/v1",
    models: ["amazon.ergo-1.0"], keyPage: "https://console.aws.amazon.com/bedrock")
  /// The ones that take OpenAI's chat format with the person's own key.
  static let keyed = [openai, openrouter, zen, go, fireworks, bedrock]
  /// What the Claude Code on this Mac can be told to use.
  static let claudeLoginModels = ["haiku", "sonnet", "opus"]

  /// Flisk Inference's name for this service, when it keeps the person's account there (flisk-sh/control ADR 0019).
  var account: String { ["claude": "anthropic", "zen": "opencode", "go": "opencode-go"][id] ?? id }
  /// Where calls go when Flisk Inference keeps the account. Only the Flisk key is sent there.
  var through: URL { URL(string: ControlAccounts.origin + "/providers/" + account + "/v1")! }
  /// Services that connect with a sign-in, so there is no key to make.
  var signsIn: Bool { id == "openrouter" || id == "go" }

  /// The name of a service a person has a key for, from its address. nil for Flisk and anything else.
  /// OpenCode's two services share a host, so the path tells them apart.
  static func name(of url: URL) -> String? {
    ([claude] + keyed).first { p in
      if url.host == "inference.flisk.si" { return url.path.hasPrefix(p.through.path + "/") || url.path == p.through.path }
      guard let base = URL(string: p.base), base.host == url.host else { return false }
      return p == claude || url.path.hasPrefix(base.path)
    }?.title
  }

  /// Model names in a list answer: {"data":[{"id":...}]}, or Ollama's {"models":[{"name":...}]}.
  /// Models that only make sound, pictures or embeddings cannot plan, so they are left out.
  static func modelIDs(in data: Data) -> [String] {
    let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    let list = (o?["data"] ?? o?["models"]) as? [[String: Any]] ?? []
    let not = ["embed", "whisper", "tts", "audio", "realtime", "transcribe", "moderation", "image", "dall-e", "sora"]
    let ids = list.compactMap { ($0["id"] ?? $0["name"]) as? String }.filter { id in !id.isEmpty && !not.contains { id.lowercased().contains($0) } }
    return Array(Set(ids)).sorted()
  }

  /// Asks a service what it has. An empty list means it did not say. The key goes only to the address given.
  static func list(_ url: URL, key: String) async -> [String] {
    var url = url
    if url.host == "api.anthropic.com" { url = URL(string: url.absoluteString + "?limit=1000") ?? url }   // it gives 20 unless asked
    var req = URLRequest(url: url, timeoutInterval: 10)
    if url.host == "api.anthropic.com" {
      req.setValue(key, forHTTPHeaderField: "x-api-key"); req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
    } else if !key.isEmpty { req.setValue("Bearer " + key, forHTTPHeaderField: "authorization") }
    guard let (data, r) = try? await URLSession.shared.data(for: req, delegate: ControlSameHost(origin: url)),
          (r as? HTTPURLResponse)?.statusCode == 200 else { return [] }
    return modelIDs(in: data)
  }
}
