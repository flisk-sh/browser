// The person's AI accounts, which Flisk Inference keeps (flisk-sh/control ADR 0019, also flisk-sh/control Accounts.swift).
// Every request carries the Flisk key and goes to Flisk only.
import Foundation

enum ControlAccounts {
  static let origin = "https://inference.flisk.si"

  private static func send(_ path: String, _ method: String, key: String, body: [String: Any]? = nil) async -> Data? {
    guard !key.isEmpty, let url = URL(string: origin + "/v1/ai-accounts" + path) else { return nil }
    var req = URLRequest(url: url, timeoutInterval: 20)
    req.httpMethod = method
    req.setValue("Bearer " + key, forHTTPHeaderField: "authorization")
    if let body {
      req.setValue("application/json", forHTTPHeaderField: "content-type")
      req.httpBody = try? JSONSerialization.data(withJSONObject: body)
    }
    guard let (data, r) = try? await URLSession.shared.data(for: req, delegate: ControlSameHost(origin: url)),
          (r as? HTTPURLResponse)?.statusCode == 200 else { return nil }
    return data
  }

  /// Hands a key the person pasted to Flisk, which keeps it from then on. false: it was not taken.
  static func save(_ account: String, key own: String, flisk: String) async -> Bool {
    await send("/" + account, "PUT", key: flisk, body: ["key": own]) != nil
  }

  static func remove(_ account: String, flisk: String) async -> Bool {
    await send("/" + account, "DELETE", key: flisk) != nil
  }

  /// The page where the person signs in at the service. Only a page of Flisk's own is ever returned.
  static func connectPage(_ account: String, flisk: String) async -> URL? {
    guard let data = await send("", "GET", key: flisk),
          let list = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["data"] as? [[String: Any]],
          let text = list.first(where: { $0["provider"] as? String == account })?["connect"] as? String,
          text.hasPrefix(origin + "/connect/") else { return nil }
    return URL(string: text)
  }
}
