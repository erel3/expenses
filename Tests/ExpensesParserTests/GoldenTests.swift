@testable import ExpensesParser
import Foundation
import XCTest

/// Every call expenses-capture's test suite made into parse.js, with parse.js's answer
/// (Golden/cases.json, `node Golden/record.mjs`): the Swift parser must give the same, except where
/// it is deliberately better (`Golden.deliberate`).
final class GoldenTests: XCTestCase {
  func testEveryRecordedCaseComesOutTheSame() throws {
    let url = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "Golden/cases.json")
    let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n")
    var failures: [String] = []
    var count = 0
    for line in lines {
      guard let golden = JSON.parse(line)?.object, let fn = golden["fn"]?.string else { continue }
      count += 1
      for difference in Golden.check(fn, golden) {
        failures.append("#\(count) \(fn): \(difference)")
      }
    }
    XCTAssertGreaterThan(count, 300)
    if !failures.isEmpty {
      XCTFail("\(failures.count) differences:\n" + failures.prefix(40).joined(separator: "\n"))
    }
  }
}

enum Golden {
  static let decoder: JSONDecoder = {
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .custom { path in
      let key = path[path.count - 1]
      return key.stringValue == "kzt" ? Key(stringValue: "value") : key
    }
    return decoder
  }()

  private struct Key: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
  }

  static func decode<T: Decodable>(_ type: T.Type, _ value: JSON?) -> T? {
    guard let value, value != .null else { return nil }
    return try? decoder.decode(T.self, from: Data(value.serialized.utf8))
  }

  static func rules(_ value: JSON?) -> RuleSet {
    guard let items = value?.array else { return .builtIn }
    return RuleSet(items.compactMap { item in decode(Rule.self, item).map { ($0, item["guarded"] == .bool(true)) } })
  }

  static func rates(_ value: JSON?) -> [String: [String: Double]] {
    let object: [String: JSON]? = if case .string(let text) = value { JSON.parse(text)?.object } else { value?.object }
    return (object ?? [:]).mapValues { ($0.object ?? [:]).mapValues { Optional($0).numeric } }
  }

  static func text(_ value: JSON?) -> String { value?.string ?? "" }

  // swiftlint:disable:next cyclomatic_complexity function_body_length
  static func check(_ fn: String, _ golden: [String: JSON]) -> [String] {
    let args = golden["args"]?.array ?? []
    let arg = { (index: Int) in index < args.count ? args[index] : nil }
    let now = Date(timeIntervalSince1970: (golden["now"]?.number ?? 0) / 1000)
    let expected = golden["result"]
    let error = golden["error"]?.string
    switch fn {
    case "parse":
      // A test that swapped in a throwing parser (lib.PARSERS): nothing to replay.
      if expected?["error"] == .string("Error: boom") { return [] }
      let given = arg(1)?["date"]?.number.map { Date(timeIntervalSince1970: $0 / 1000) } ?? now
      let entry = Entry.parse(arg(0)?.object ?? [:], now: given, rules: rules(arg(2)))
      return diff(.object(entry.json), expected, "", looseTime: arg(0)?["time"] == nil)
    case "reparseLines":
      let result = Reparse.reparse(text(arg(0)), edits: Edits(text(arg(1))), rules: Rules.active(text(arg(3))), rates: rates(arg(5)), now: now)
      // A report or a deleted list only where the test passed one to fill.
      return diff(.array(result.entries.map { .object($0.json) }), expected, "entries")
        + (arg(2)?.array == nil ? [] : diff(.array(result.report.map(note)), golden["report"], "report"))
        + (arg(4)?.array == nil ? [] : diff(.array(result.deleted.map { .object($0.json) }), golden["deleted"], "deleted"))
    case "captured":
      let result = Reparse.captured(text(arg(0)), rules: text(arg(1)), edits: text(arg(2)), now: now)
      return diff(.array(result.map { .object($0.json) }), expected, "")
    case "parseStatement":
      do {
        let lines = try Statements.parse(text(arg(0)))
        return error.map { ["refused in parse.js (\($0)), read here"] } ?? diff(.array(lines), expected, "")
      } catch {
        let message = "\(error)"
        return message == golden["error"]?.string ? [] : ["error \(message), parse.js: \(golden["error"].orEmpty)"]
      }
    case "categories":
      let mine = Reparse.categories(edits: text(arg(0)))
      return mine == decode([ExpenseCategory].self, expected) ? [] : ["\(mine.map(\.name)) vs \(expected?.serialized ?? "")"]
    case "subscriptions":
      let entries = (arg(0)?.array ?? []).compactMap(\.object).map(Entry.init(json:))
      let given = arg(2)?["date"]?.number.map { Date(timeIntervalSince1970: $0 / 1000) } ?? now
      let mine = Reparse.subscriptions(entries, edits: text(arg(1)), now: given)
      return mine == decode([Subscription].self, expected) ? [] : ["\(mine) vs \(expected?.serialized ?? "")"]
    case "shouldSave":
      let mine = Reparse.shouldSave(arg(0)?.object ?? [:], rules: text(arg(1)))
      return .bool(mine) == expected ? [] : ["\(mine)"]
    case "ruleFor":
      let note = arg(0)?.object ?? [:]
      let set = arg(1) == nil || arg(1) == .null ? RuleSet.builtIn : rules(arg(1))
      let mine = set.rule(for: Note(app: note["app"].orFalsy, title: note["title"].orFalsy, body: note["body"].orFalsy))?.id
      return mine == expected?["id"]?.string ? [] : ["\(mine ?? "none") vs \(expected?["id"]?.string ?? "none")"]
    case "activeRules":
      let mine = Rules.active(text(arg(0))).rules.map { "\($0.rule.id)\($0.guarded ? "!" : "")" }
      let theirs = (expected?.array ?? []).map { "\($0["id"].orEmpty)\($0["guarded"] == .bool(true) ? "!" : "")" }
      return mine == theirs ? [] : ["\(mine) vs \(theirs)"]
    case "ruleList":
      let mine = Rules.list(text(arg(0)))
      let theirs = decode([Rule].self, expected) ?? []
      return zip(mine, theirs).filter { $0 != $1 }.map { "\($0) vs \($1)" } + (mine.count == theirs.count ? [] : ["count"])
    case "banks":
      let mine = Rules.banks(text(arg(0)))
      return mine == decode([Bank].self, expected) ? [] : ["\(mine)"]
    case "amountsIn":
      let note = arg(0)?.object ?? [:]
      let mine = Rules.amounts(in: Note(app: note["app"].orEmpty, title: note["title"].orEmpty, body: note["body"].orEmpty))
      return mine == decode([NoteAmount].self, expected) ? [] : ["\(mine) vs \(expected?.serialized ?? "")"]
    case "suggestRule":
      let note = arg(0)?.object ?? [:]
      let picks = arg(2)
      let place: Rules.MerchantPlace? = picks?["merchant"] == .string("title") ? .title : picks?["merchant"]?.number.map { .line(Int($0)) }
      let mine = Rules.suggest(Note(app: note["app"].orEmpty, title: note["title"].orEmpty, body: note["body"].orEmpty), kind: text(arg(1)),
                               id: picks?["id"]?.string, amount: picks?["amount"]?.number.map { Int($0) }, merchant: place)
      return mine == decode(Rule.self, expected) ? [] : ["\(String(describing: mine)) vs \(expected?.serialized ?? "")"]
    case "previewRule":
      guard let rule = decode(Rule.self, arg(3)) else { return ["no rule"] }
      let mine = Reparse.preview(rule, data: text(arg(0)), edits: text(arg(1)), rules: text(arg(2)), now: now)
      return mine == decode(RulePreview.self, expected) ? [] : ["\(mine) vs \(expected?.serialized ?? "")"]
    case "anonymizeStatement":
      let mine = Statements.anonymize(text(arg(0)))
      return mine == expected?.string ? [] : ["\(mine) vs \(expected.orEmpty)"]
    case "purge":
      let mine = Reparse.purge(text(arg(0)), edits: text(arg(1)), nowMs: arg(2)?.number ?? 0, keepMs: arg(3)?.number ?? 0)
      return mine.text == expected?["text"]?.string && Double(mine.removed) == expected?["removed"]?.number ? [] : ["\(mine)"]
    case "baseCurrency":
      let mine = Reparse.baseCurrency(edits: text(arg(0)))
      return mine == expected?.string ? [] : [mine]
    default:
      return ["no replay for \(fn)"]
    }
  }

  static func note(_ note: MergeNote) -> JSON {
    var out: [String: JSON] = ["event": .string(note.event)]
    if let time = note.time { out["time"] = .string(time) }
    if let app = note.app { out["app"] = .string(app) }
    if let merchant = note.merchant { out["merchant"] = .string(merchant) }
    if let value = note.value { out["kzt"] = .number(value) }
    if let row = note.row { out["row"] = .string(row) }
    return .object(out)
  }

  /// Where two values differ ("entries[3].kzt: 120 vs 121"); `looseTime`: a time stamped now may
  /// differ by a second or two.
  static func diff(_ mine: JSON?, _ theirs: JSON?, _ path: String, looseTime: Bool = false) -> [String] {
    switch (mine, theirs) {
    case (.object(let lhs), .object(let rhs)):
      return Set(lhs.keys).union(rhs.keys).sorted().flatMap { key -> [String] in
        // An unreadable line's error is the JavaScript engine's own wording.
        if key == "error", lhs["title"] == .string("unreadable line"), lhs[key] != nil, rhs[key] != nil { return [] }
        if looseTime, key == "time", let lhs = lhs[key]?.string, let rhs = rhs[key]?.string,
           let lhsAt = JSTime.parse(lhs), let rhsAt = JSTime.parse(rhs), abs(lhsAt - rhsAt) < 5000 { return [] }
        return diff(lhs[key], rhs[key], path + "." + key)
      }
    case (.array(let lhs), .array(let rhs)):
      if lhs.count != rhs.count { return ["\(path): \(lhs.count) items vs \(rhs.count)"] + firstDifferent(lhs, rhs, path) }
      return zip(lhs, rhs).enumerated().flatMap { diff($1.0, $1.1, "\(path)[\($0)]", looseTime: looseTime) }
    default:
      if mine == theirs || (mine == nil && theirs == .null) || (mine == .null && theirs == nil) { return [] }
      return ["\(path): \(mine?.serialized ?? "absent") vs \(theirs?.serialized ?? "absent")"]
    }
  }

  private static func firstDifferent(_ lhs: [JSON], _ rhs: [JSON], _ path: String) -> [String] {
    for (index, pair) in zip(lhs, rhs).enumerated() where pair.0 != pair.1 {
      return ["\(path)[\(index)] first differs: \(pair.0.serialized.prefix(300)) vs \(pair.1.serialized.prefix(300))"]
    }
    return []
  }
}
