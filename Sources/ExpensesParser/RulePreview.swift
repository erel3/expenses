import Foundation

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
    public let error: String?

    public init(id: String?, time: String, title: String, body: String, amount: Double?, value: Double?, merchant: String?,
                kind: String?, error: String?) {
      self.id = id
      self.time = time
      self.title = title
      self.body = body
      self.amount = amount
      self.value = value
      self.merchant = merchant
      self.kind = kind
      self.error = error
    }
  }

  public struct Month: Decodable, Hashable, Sendable {
    /// "2026-12"
    public let month: String
    public let value: Double
    public let count: Int

    public init(month: String, value: Double, count: Int) {
      self.month = month
      self.value = value
      self.count = count
    }
  }

  public init(taken: [Taken], count: Int, months: [Month]) {
    self.taken = taken
    self.count = count
    self.months = months
  }
}

/// An amount in a notification's body (`amountsIn`): `at` is where it starts, in UTF-16 units.
public struct NoteAmount: Decodable, Hashable, Sendable {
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
