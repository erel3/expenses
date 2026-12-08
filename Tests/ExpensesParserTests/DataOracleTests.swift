@testable import ExpensesParser
import ExpensesTesting
import Foundation
import XCTest

/// Whole reads through node parse.js and through the Swift parser, the same input: a made-up
/// history (always) and the owner's own iCloud data (`EXPENSES_REAL=1`, the Mac only, nothing
/// leaves it). Identical ids and spending per id, and everything else the same unless listed as
/// deliberately better.
final class DataOracleTests: XCTestCase {
  private static let ownRules = """
    {"time":"2026-01-01T00:00:00+05:00","rule":{"id":"own-ads","app":"Halyk","kind":"ignore","when":{"title":{"starts":"Presale"}}}}
    {"time":"2026-01-02T00:00:00+05:00","rule-off":"freedom-cashback"}
    """

  func testAMadeUpHistoryReadsTheSame() throws {
    let history = History(years: 2, notesPerMonth: 400, statementYears: 1, shops: 300, edits: 500)
    try compare(text: history.data, edits: history.editsText, rules: Self.ownRules, rates: [:])
  }

  func testTheOwnersDataReadsTheSame() throws {
    try XCTSkipUnless(ProcessInfo.processInfo.environment["EXPENSES_REAL"] == "1", "EXPENSES_REAL=1 reads the owner's iCloud data")
    let home = FileManager.default.homeDirectoryForCurrentUser
    let folder = home.appending(path: "Library/Mobile Documents/iCloud~com~akim~expenses/Documents")
    let names = JS.sorted(try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".json") && $0 != "upload.json" })
    let read = { (keep: (String) -> Bool) in
      try names.filter(keep).map { try String(contentsOf: folder.appending(path: $0), encoding: .utf8) }.joined(separator: "\n")
    }
    let ratesFile = home.appending(path: "Library/Caches/com.akim.expenses/rates-kzt.json")
    let rates = (try? String(contentsOf: ratesFile, encoding: .utf8)).flatMap { JSON.parse($0)?["months"] }
    try compare(text: read { !$0.hasPrefix("edits-") && !$0.hasPrefix("rules-") }, edits: read { $0.hasPrefix("edits-") },
                rules: read { $0.hasPrefix("rules-") }, rates: Golden.rates(rates))
  }

  private func compare(text: String, edits: String, rules: String, rates: [String: [String: Double]],
                       file: StaticString = #filePath, line: UInt = #line) throws {
    let now = Date()
    let nowMs = (now.timeIntervalSince1970 * 1000).rounded(.down)
    let input: JSON = .object([
      "text": .string(text), "edits": .string(edits), "rules": .string(rules), "now": .number(nowMs),
      "rates": .object(rates.mapValues { .object($0.mapValues(JSON.number)) })
    ])
    let theirs = try node(input)
    let started = Date()
    let result = Reparse.reparse(text, edits: edits, rules: rules, rates: rates, now: now)
    print("Swift reparse: \(Int(Date().timeIntervalSince(started) * 1000)) ms for \(result.entries.count) entries")
    var problems: [String] = []
    let expected = theirs["entries"]?.array ?? []
    XCTAssertEqual(result.entries.count, expected.count, "entries", file: file, line: line)
    // Spending per id: the one thing that must never move.
    let spending = { (entries: [JSON]) -> [String: Double] in
      var out: [String: Double] = [:]
      for entry in entries where entry["amount"] != nil && entry["kind"] == nil && entry["hidden"] != .bool(true) {
        out[entry["id"].orEmpty] = entry["kzt"]?.number ?? 0
      }
      return out
    }
    let mine = result.entries.map { JSON.object($0.json) }
    if spending(mine) != spending(expected) { problems.append("spending per id differs") }
    var byField: [String: Int] = [:]
    for (index, pair) in zip(mine, expected).enumerated() {
      let differences = Golden.diff(pair.0, pair.1, "entries[\(index)]")
      for difference in differences {
        let field = difference.split(separator: ":")[0].split(separator: ".").last.map(String.init) ?? ""
        byField[field, default: 0] += 1
        if byField[field]! <= 3 { problems.append(difference + "  id \(pair.1["id"].orEmpty)") }
      }
    }
    problems += Golden.diff(.array(result.report.map(Golden.note)), theirs["report"], "report").prefix(5)
    problems += Golden.diff(.array(result.deleted.map { .object($0.json) }), theirs["deleted"], "deleted").prefix(5)
    let captured = Reparse.captured(text, rules: rules, edits: edits, now: now)
    problems += Golden.diff(.array(captured.map { .object($0.json) }), theirs["captured"], "captured").prefix(5)
    let subscriptions = Reparse.subscriptions(result.entries, edits: edits, now: now)
    if subscriptions != Golden.decode([Subscription].self, theirs["subscriptions"]) { problems.append("subscriptions differ") }
    if Reparse.categories(edits: edits) != Golden.decode([ExpenseCategory].self, theirs["categories"]) { problems.append("categories differ") }
    if Rules.list(rules) != Golden.decode([Rule].self, theirs["ruleList"]) { problems.append("rule list differs") }
    if Rules.banks(rules) != Golden.decode([Bank].self, theirs["banks"]) { problems.append("banks differ") }
    if !problems.isEmpty {
      XCTFail("differences by field \(byField):\n" + problems.joined(separator: "\n"), file: file, line: line)
    }
  }

  private func node(_ input: JSON) throws -> JSON {
    let folder = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "Golden")
    let script = folder.appending(path: "../../../../expenses-capture/parse.js").standardized
    try XCTSkipUnless(FileManager.default.fileExists(atPath: script.path), "no parse.js next to the app: the golden cases are the record")
    let file = FileManager.default.temporaryDirectory.appending(path: "oracle-\(UUID()).json")
    try input.serialized.write(to: file, atomically: true, encoding: .utf8)
    defer { try? FileManager.default.removeItem(at: file) }
    let out = FileManager.default.temporaryDirectory.appending(path: "oracle-out-\(UUID()).json")
    FileManager.default.createFile(atPath: out.path, contents: nil)
    defer { try? FileManager.default.removeItem(at: out) }
    let process = Process()
    process.executableURL = URL(filePath: "/usr/bin/env")
    process.arguments = ["node", folder.appending(path: "run.mjs").path, file.path]
    process.standardOutput = try FileHandle(forWritingTo: out)
    let started = Date()
    do { try process.run() } catch { throw XCTSkip("node is not available: \(error)") }
    process.waitUntilExit()
    try XCTSkipIf(process.terminationStatus == 127, "node is not on PATH")
    XCTAssertEqual(process.terminationStatus, 0)
    print("node parse.js: \(Int(Date().timeIntervalSince(started) * 1000)) ms")
    let text = try String(contentsOf: out, encoding: .utf8)
    return try XCTUnwrap(JSON.parse(text))
  }
}
