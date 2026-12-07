import Foundation

/// "What is this?": a rule made from one notification and what it would do, over the texts of the
/// last read. One per read; the apps hand it to the window. Its own parsers: the Reader's is busy
/// off the main thread, and a preview (two full reparses) runs off it too.
@MainActor
public final class Teacher {
  private let loaded: Loaded
  private let given: Parser?
  private lazy var parser: Parser? = given ?? (try? Parser())
  private let previewer: Previewer

  public init(loaded: Loaded) {
    self.loaded = loaded
    given = nil
    previewer = Previewer(script: nil, loaded: loaded)
  }

  /// Tests: parse.js from the workspace, not the app bundle.
  public init(script: String, loaded: Loaded) throws {
    self.loaded = loaded
    given = try Parser(script: script)
    previewer = Previewer(script: script, loaded: loaded)
  }

  /// An amount in a notification's body: `at` is where it starts (what `suggest` takes).
  public struct Amount: Decodable, Hashable, Sendable {
    public let at: Int
    public let text: String
    public let value: Double
    public let currency: String

    public init(at: Int, text: String, value: Double, currency: String) {
      self.at = at
      self.text = text
      self.value = value
      self.currency = currency
    }
  }

  public enum MerchantPick: Hashable, Sendable {
    case title
    /// A body line, counted from 0.
    case line(Int)
  }

  public func amounts(in push: Push) -> [Amount] {
    (try? parser?.amounts(in: push)) ?? []
  }

  public func suggest(_ push: Push, kind: String, id: String, amount: Int?, merchant: MerchantPick?) -> Rule? {
    (try? parser?.suggestRule(push, kind: kind, id: id, amount: amount, merchant: merchant)) ?? nil
  }

  /// Two full reparses: seconds on an iPhone, so never on the main thread.
  public func preview(_ rule: Rule) async -> RulePreview? {
    await previewer.preview(rule)
  }
}

/// Runs previews one at a time on its own parser, made on first use.
actor Previewer {
  private var parser: Parser?
  private let script: String?
  private let loaded: Loaded

  init(script: String?, loaded: Loaded) {
    self.script = script
    self.loaded = loaded
  }

  func preview(_ rule: Rule) -> RulePreview? {
    if parser == nil { parser = try? script.map(Parser.init(script:)) ?? Parser() }
    return (try? parser?.previewRule(rule, data: loaded.data, edits: loaded.edits, rules: loaded.rules)) ?? nil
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
    public let value: Double?
    public let merchant: String?
    public let kind: String?
  }

  public struct Month: Decodable, Hashable, Sendable {
    /// "2026-12"
    public let month: String
    public let value: Double
    public let count: Int
  }
}
