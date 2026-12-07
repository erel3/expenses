import Foundation

/// A rule that reads one kind of bank notification (parse.js `BUILT_IN_RULES`, or one the owner
/// made), in the shape parse.js takes. `builtIn`, `enabled` and `reads` come from parse.js
/// `ruleList` and are never written.
public struct Rule: Codable, Hashable, Identifiable, Sendable {
  public var id: String
  /// Part of the notification's app name ("Kaspi" for "Kaspi.kz").
  public var app: String
  /// payment, refund, transfer, money-in, own, ignore, dont-save
  public var kind: String
  public var when: When?
  public var amount: Amount?
  /// "brackets": the tenge in brackets after a foreign amount, "95,88 $ (43 674,30 ₸)".
  public var local: String?
  public var merchant: Merchant?
  public var example: Example?
  public var builtIn: Bool?
  public var enabled: Bool?
  /// A built-in rule whose bank is switched off (Settings → Banks).
  public var bankOff: Bool?
  public var reads: Reads?

  public struct When: Codable, Hashable, Sendable {
    public var title: Test?
    public var body: Test?
    public init(title: Test? = nil, body: Test? = nil) {
      self.title = title
      self.body = body
    }
  }

  /// Starts with, contains, has a line starting with, does not contain: each one word or any of
  /// several; every test given must hold.
  public struct Test: Codable, Hashable, Sendable {
    public var starts: Words?
    public var contains: Words?
    public var line: Words?
    /// None of the words anywhere.
    public var without: Words?
    public init(starts: Words? = nil, contains: Words? = nil, line: Words? = nil, without: Words? = nil) {
      self.starts = starts
      self.contains = contains
      self.line = line
      self.without = without
    }
  }

  /// After a word, or at the start of the body; `regex` (named groups) only in built-in rules.
  public struct Amount: Codable, Hashable, Sendable {
    public var after: String?
    public var start: Bool?
    public var regex: String?
    public init(after: String? = nil, start: Bool? = nil) {
      self.after = after
      self.start = start
    }
  }

  /// The line after a word, the title after one of some words, or the title itself.
  public struct Merchant: Codable, Hashable, Sendable {
    public var lineAfter: String?
    public var titleAfter: Words?
    public var title: Bool?
    public init(lineAfter: String? = nil, titleAfter: Words? = nil, title: Bool? = nil) {
      self.lineAfter = lineAfter
      self.titleAfter = titleAfter
      self.title = title
    }
  }

  public struct Example: Codable, Hashable, Sendable {
    public var title: String?
    public var body: String?
    public init(title: String? = nil, body: String? = nil) {
      self.title = title
      self.body = body
    }
  }

  /// What the rule reads from its example.
  public struct Reads: Codable, Hashable, Sendable {
    public var amount: Double?
    public var currency: String?
    public var value: Double?
    public var merchant: String?
    public init(amount: Double? = nil, currency: String? = nil, value: Double? = nil, merchant: String? = nil) {
      self.amount = amount
      self.currency = currency
      self.value = value
      self.merchant = merchant
    }
  }

  /// One word as a string, several as a list: both forms parse.js takes.
  public struct Words: Codable, Hashable, Sendable {
    public var all: [String]
    public init(_ all: [String]) { self.all = all }
    public init(from decoder: Decoder) throws {
      let container = try decoder.singleValueContainer()
      if let list = try? container.decode([String].self) {
        all = list
      } else {
        all = [try container.decode(String.self)]
      }
    }
    public func encode(to encoder: Encoder) throws {
      var container = encoder.singleValueContainer()
      if all.count == 1 { try container.encode(all[0]) } else { try container.encode(all) }
    }
  }

  public init(id: String, app: String, kind: String, when: When? = nil, amount: Amount? = nil, local: String? = nil,
              merchant: Merchant? = nil, example: Example? = nil) {
    self.id = id
    self.app = app
    self.kind = kind
    self.when = when
    self.amount = amount
    self.local = local
    self.merchant = merchant
    self.example = example
  }

  /// The kinds a rule can give, in the order the editor offers them.
  public static let kinds = ["payment", "refund", "transfer", "money-in", "own", "ignore", "dont-save"]
  /// The kinds that need an amount.
  public static let moneyKinds: Set<String> = ["payment", "refund", "transfer", "money-in", "own"]

  /// Whether this rule is for notifications of `app` ("Kaspi" for "Kaspi.kz"), as parse.js matches.
  public func isFor(app name: String) -> Bool { name.lowercased().contains(app.lowercased()) }

  /// A new own rule's id.
  public static func newID() -> String { "own-" + UUID().uuidString.prefix(8).lowercased() }

  /// The rule as written: without what `ruleList` added.
  var stored: Rule {
    var rule = self
    rule.builtIn = nil
    rule.enabled = nil
    rule.bankOff = nil
    rule.reads = nil
    return rule
  }
}

/// A group of rules switched together (parse.js `banks`): a bank with built-in rules, or an app
/// the user taught rules for (a bank Expenses does not know).
public struct Bank: Codable, Hashable, Sendable, Identifiable {
  /// What its rules match: "Kaspi".
  public var app: String
  /// The app name its notifications carry, as the automation lists it: "Kaspi.kz".
  public var name: String
  public var on: Bool
  /// Built-in and own rules together.
  public var rules: Int
  /// False for a bank only the user's own rules read.
  public var builtIn: Bool?
  public var id: String { app }

  public init(app: String, name: String, on: Bool, rules: Int, builtIn: Bool = true) {
    self.app = app
    self.name = name
    self.on = on
    self.rules = rules
    self.builtIn = builtIn
  }

  /// Whether notifications of `appName` ("Kaspi.kz") are this bank's, as parse.js matches.
  public func owns(_ appName: String) -> Bool { appName.lowercased().contains(app.lowercased()) }
}

/// A change to the rules, appended to this install's rules-<device>-<id>.json; parse.js
/// `readRules` takes the last line per rule id, every device's together.
public enum RuleChange: Equatable, Sendable {
  /// An own rule added or changed.
  case save(Rule)
  /// Any rule, built-in or own, switched off or on.
  case enable(id: String, on: Bool)
  /// An own rule gone.
  case delete(id: String)
  /// A bank's built-in rules switched together (`Bank.app`: "Kaspi").
  case bank(app: String, on: Bool)

  public func line(at date: Date = .now) -> String {
    let formatter = ISO8601DateFormatter()
    formatter.timeZone = .current
    var fields: [String: Any] = ["time": formatter.string(from: date)]
    switch self {
    case .save(let rule):
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
      let data = (try? encoder.encode(rule.stored)) ?? Data()
      fields["rule"] = (try? JSONSerialization.jsonObject(with: data)) ?? [:]
    case .enable(let id, let on): fields[on ? "rule-on" : "rule-off"] = id
    case .delete(let id): fields["rule-delete"] = id
    case .bank(let app, let on): fields[on ? "app-on" : "app-off"] = app
    }
    let data = (try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys])) ?? Data()
    return String(bytes: data, encoding: .utf8) ?? ""
  }

  public func append(to file: URL, at date: Date = .now) throws {
    try ICloud.append(line(at: date), to: file)
  }
}

/// Own rules as a file to share ("my Jusan rules"): what the user exports from an app's rules and
/// imports on another install or another person's. Only the rule itself travels: no switch, no
/// example read, never a notification.
public enum RuleFile {
  struct Content: Codable {
    var expensesRules = 1
    var rules: [Rule]
  }

  public static func data(_ rules: [Rule]) -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    return (try? encoder.encode(Content(rules: rules.map(\.stored)))) ?? Data()
  }

  /// The rules a shared file holds; throws on anything that is not one.
  public static func rules(in data: Data) throws -> [Rule] {
    let content = try JSONDecoder().decode(Content.self, from: data)
    guard content.expensesRules == 1 else { throw LibraryError("This rules file is from a newer Expenses.") }
    return content.rules.map(\.stored)
  }
}
