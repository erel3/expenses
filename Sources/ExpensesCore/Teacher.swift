import Foundation

/// "What is this?": a rule made from one notification and what it would do, over the texts of the
/// last read. One per read; the apps hand it to the window.
public final class Teacher {
  let parser: Parser
  let loaded: Loaded

  public init(parser: Parser, loaded: Loaded) {
    self.parser = parser
    self.loaded = loaded
  }

  /// An amount in a notification's body: `at` is where it starts (what `suggest` takes).
  public struct Amount: Decodable, Hashable, Sendable {
    public let at: Int
    public let text: String
    public let value: Double
    public let currency: String
  }

  public enum MerchantPick: Hashable, Sendable {
    case title
    /// A body line, counted from 0.
    case line(Int)
  }

  public func amounts(in push: Push) -> [Amount] {
    (try? parser.amounts(in: push)) ?? []
  }

  public func suggest(_ push: Push, kind: String, id: String, amount: Int?, merchant: MerchantPick?) -> Rule? {
    try? parser.suggestRule(push, kind: kind, id: id, amount: amount, merchant: merchant)
  }

  // ponytail: two full reparses on the main thread (~0.3 s on a Mac for 12 000 lines); move off the
  // main thread if the iPhone stutters.
  public func preview(_ rule: Rule) -> RulePreview? {
    try? parser.previewRule(rule, data: loaded.data, edits: loaded.edits, rules: loaded.rules)
  }
}

/// What a rule would do to everything captured (parse.js `previewRule`).
public struct RulePreview: Decodable, Equatable, Sendable {
  /// The first 50 notifications it reads, newest first.
  public let taken: [Taken]
  public let count: Int
  /// The months whose spending it changes, newest first.
  public let months: [Month]

  public struct Taken: Decodable, Hashable, Sendable {
    public let id: String?
    public let time: String
    public let title: String
    public let body: String
    public let amount: Double?
    public let kzt: Double?
    public let merchant: String?
    public let kind: String?
  }

  public struct Month: Decodable, Hashable, Sendable {
    /// "2026-12"
    public let month: String
    public let kzt: Double
    public let count: Int
  }
}
