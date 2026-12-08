@testable import ExpensesCore
import ExpensesTesting
@testable import ExpensesUI
import XCTest

/// The scale the apps are built for (architecture v2): a 20-year history, measured in a release
/// build (`just perf`; `EXPENSES_PERF_YEARS` for a smaller run). Each phase adds its budgets here.
@MainActor
final class PerfTests: XCTestCase {
  private func time<T>(_ label: String, _ body: () async throws -> T) async rethrows -> T {
    let start = Date()
    let value = try await body()
    print("PERF \(label): \(Int(Date().timeIntervalSince(start) * 1000)) ms")
    return value
  }

  func testTwentyYears() async throws {
    let environment = ProcessInfo.processInfo.environment
    guard environment["EXPENSES_PERF"] != nil else { throw XCTSkip("just perf") }
    let years = Int(environment["EXPENSES_PERF_YEARS"] ?? "") ?? 20
    let history = await time("generate \(years) years") { History(years: years, statementYears: min(10, years)) }
    print("PERF notes \(history.notes), statement rows \(history.statementRows), edits \(history.edits), files \(history.files.count)")
    if let dump = environment["EXPENSES_PERF_DUMP"] {
      for (name, text) in history.files { try text.write(to: URL(filePath: dump).appending(path: name), atomically: true, encoding: .utf8) }
    }
    let parsed = await time("full reparse (Swift)") { Reparse.reparse(history.data, edits: history.editsText) }
    print("PERF Swift entries \(parsed.entries.count)")
    let loaded = Loaded(data: history.data, edits: history.editsText)
    let reader = try await Task.detached { Reader(parser: try Parser(script: String(contentsOf: Self.parseJS, encoding: .utf8))) }.value
    let reading = try await time("full reparse (JavaScriptCore)") { try await reader.read(loaded) }
    let payments = Ledger.payments(reading.pushes)
    print("PERF payments \(payments.count), merge \(MergeNote.summary(reading.report))")
    XCTAssertGreaterThan(payments.count, years * 12 * 600, "most notes are payments")
    let feed = Feed()
    await time("feed.show") { feed.show(reading) }
    await time("search") { _ = Ledger.search(reading.pushes, "magnum") }
    await time("uncategorized") { _ = Ledger.uncategorized(reading.pushes) }
    await time("month totals") { _ = feed.totals(calendar: .current) }
  }

  nonisolated static var parseJS: URL {
    URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().appending(path: "expenses-capture/parse.js")
  }
}
