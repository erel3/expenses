@testable import ExpensesParser
import Foundation
import XCTest

/// The permanent gate on a parser change (architecture v2): the owner's own data through this
/// parser against what the parser before gave on the same input. `EXPENSES_REAL=1 just test`
/// compares; `EXPENSES_BASELINE=record` (or no baseline yet) records anew: the container's files,
/// the cached rates and the moment, with the result, into ~/.local/share/expenses/baseline/ (the
/// Mac only, never a repo). A difference fails with what moved: record again once it is intended.
final class BaselineTests: XCTestCase {
  private static let folder = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".local/share/expenses/baseline")

  func testTheOwnersDataReadsAsBefore() throws {
    let environment = ProcessInfo.processInfo.environment
    try XCTSkipUnless(environment["EXPENSES_REAL"] == "1", "EXPENSES_REAL=1 reads the owner's data")
    let inputFile = Self.folder.appending(path: "input.json")
    let resultFile = Self.folder.appending(path: "result.json")
    let record = environment["EXPENSES_BASELINE"] == "record" || !FileManager.default.fileExists(atPath: resultFile.path)
    if record { try Self.input().serialized.write(to: inputFile, atomically: true, encoding: .utf8) }
    let input = try XCTUnwrap(JSON.parse(String(contentsOf: inputFile, encoding: .utf8)))
    let output = Self.read(input)
    if record {
      try output.serialized.write(to: resultFile, atomically: true, encoding: .utf8)
      print("baseline recorded: \(output["entries"]?.array?.count ?? 0) entries in \(Self.folder.path)")
      return
    }
    let before = try XCTUnwrap(JSON.parse(String(contentsOf: resultFile, encoding: .utf8)))
    var problems = Self.byID(output["entries"], before["entries"], "entries") + Self.byID(output["captured"], before["captured"], "captured")
    for section in ["report", "deleted", "subscriptions", "categories"] {
      problems += Golden.diff(output[section], before[section], section).prefix(10)
    }
    if !problems.isEmpty {
      XCTFail("the parser reads the owner's data differently (intended? EXPENSES_REAL=1 EXPENSES_BASELINE=record just test):\n"
              + problems.joined(separator: "\n"))
    }
  }

  /// Layout v2 (2026-12-08): the same lines in monthly files, read in another file order, give
  /// the same payments: ids, spending, everything.
  func testTheOwnersDataReadsTheSameFromMonthlyFiles() throws {
    try XCTSkipUnless(ProcessInfo.processInfo.environment["EXPENSES_REAL"] == "1", "EXPENSES_REAL=1 reads the owner's data")
    let input = try Self.input()
    var statements: [Substring] = []
    var months: [String: [Substring]] = [:]
    for line in input["text"].orEmpty.split(separator: "\n") {
      let fields = JSON.parse(String(line))?.object
      if fields?["statement"] != nil || fields == nil {
        statements.append(line)
      } else {
        months[JS.slice(fields?["time"].orEmpty ?? "", 0, 7), default: []].append(line)
      }
    }
    let files = [statements.joined(separator: "\n")] + months.keys.sorted(by: >).map { months[$0]!.joined(separator: "\n") }
    var split = input.object ?? [:]
    split["text"] = .string(files.joined(separator: "\n"))
    let before = Self.read(input)
    let after = Self.read(.object(split))
    let problems = Self.byID(after["entries"], before["entries"], "entries") + Self.byID(after["captured"], before["captured"], "captured")
    XCTAssertEqual(after["entries"]?.array?.count, before["entries"]?.array?.count)
    XCTAssertTrue(problems.isEmpty, problems.joined(separator: "\n"))
  }

  /// The container's files as the apps read them, the Mac's cached rates, this moment.
  private static func input() throws -> JSON {
    let home = FileManager.default.homeDirectoryForCurrentUser
    let container = home.appending(path: "Library/Mobile Documents/iCloud~com~akim~expenses/Documents")
    let names = JS.sorted(try FileManager.default.contentsOfDirectory(atPath: container.path)
      .filter { $0.hasSuffix(".json") && $0 != "upload.json" })
    let read = { (keep: (String) -> Bool) in
      try names.filter(keep).map { try String(contentsOf: container.appending(path: $0), encoding: .utf8) }.joined(separator: "\n")
    }
    let ratesFile = home.appending(path: "Library/Caches/com.akim.expenses/rates-kzt.json")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return .object([
      "text": .string(try read { !$0.hasPrefix("edits-") && !$0.hasPrefix("rules-") }),
      "edits": .string(try read { $0.hasPrefix("edits-") }),
      "rules": .string(try read { $0.hasPrefix("rules-") }),
      "rates": (try? String(contentsOf: ratesFile, encoding: .utf8)).flatMap { JSON.parse($0)?["months"] } ?? .object([:]),
      "now": .number((Date().timeIntervalSince1970 * 1000).rounded(.down))
    ])
  }

  /// Everything a read gives, as JSON.
  private static func read(_ input: JSON) -> JSON {
    let edits = input["edits"].orEmpty
    let rules = input["rules"].orEmpty
    let now = Date(timeIntervalSince1970: (input["now"]?.number ?? 0) / 1000)
    let result = Reparse.reparse(input["text"].orEmpty, edits: edits, rules: rules, rates: Golden.rates(input["rates"]), now: now)
    return .object([
      "entries": .array(result.entries.map { .object($0.json) }),
      "captured": .array(result.captured.map { .object($0.json) }),
      "deleted": .array(result.deleted.map { .object($0.json) }),
      "report": .array(result.report.map(Golden.note)),
      "subscriptions": encode(Reparse.subscriptions(result.entries, edits: edits, now: now)),
      "categories": encode(Reparse.categories(edits: edits))
    ])
  }

  private static func encode(_ value: some Encodable) -> JSON {
    (try? JSONEncoder().encode(value)).flatMap { String(bytes: $0, encoding: .utf8) }.flatMap(JSON.parse) ?? .null
  }

  /// Entries matched by id: the ones only one side has, then what moved in the rest (spending
  /// first), at most 20 lines each.
  private static func byID(_ mine: JSON?, _ before: JSON?, _ name: String) -> [String] {
    let index = { (list: JSON?) in
      Dictionary((list?.array ?? []).map { ($0["id"].orEmpty, $0) }, uniquingKeysWith: { first, _ in first })
    }
    let now = index(mine)
    let then = index(before)
    let added = now.keys.filter { then[$0] == nil }.sorted()
    let removed = then.keys.filter { now[$0] == nil }.sorted()
    var lines = added.prefix(20).map { "\(name): new \($0) \(now[$0]!["merchant"].orEmpty) \(now[$0]!["kzt"].orEmpty)" }
    lines += removed.prefix(20).map { "\(name): gone \($0) \(then[$0]!["merchant"].orEmpty) \(then[$0]!["kzt"].orEmpty)" }
    let moved = now.keys.filter { then[$0] != nil && now[$0] != then[$0] }.sorted()
    let spending = moved.filter { now[$0]!["kzt"] != then[$0]!["kzt"] || now[$0]!["hidden"] != then[$0]!["hidden"] }
    lines += spending.prefix(20).map { "\(name): spending \($0) \(then[$0]!["kzt"].orEmpty) -> \(now[$0]!["kzt"].orEmpty)" }
    lines += moved.prefix(20).flatMap { Golden.diff(now[$0], then[$0], "\(name) \($0)").prefix(3) }
    if !lines.isEmpty { lines.insert("\(name): \(added.count) new, \(removed.count) gone, \(moved.count) changed", at: 0) }
    return lines
  }
}
