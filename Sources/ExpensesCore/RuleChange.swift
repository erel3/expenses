import Foundation

/// A change to the rules, appended to this install's rules-<device>-<id>.json; the parser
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
