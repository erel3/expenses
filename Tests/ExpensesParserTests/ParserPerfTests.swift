import ExpensesParser
import ExpensesTesting
import Foundation
import XCTest

/// The Swift parser alone over a made-up history (`EXPENSES_PERF=1`, release): what a full read
/// costs at 20 years. `EXPENSES_PERF_YEARS` sets the size.
final class ParserPerfTests: XCTestCase {
  func testFullReparse() throws {
    let environment = ProcessInfo.processInfo.environment
    try XCTSkipUnless(environment["EXPENSES_PERF"] != nil, "just perf")
    let years = Int(environment["EXPENSES_PERF_YEARS"] ?? "") ?? 20
    let history = History(years: years, statementYears: min(10, years))
    let started = Date()
    let result = Reparse.reparse(history.data, edits: history.editsText)
    print("PERF Swift full reparse, \(years) years: \(Int(Date().timeIntervalSince(started) * 1000)) ms, \(result.entries.count) entries")
  }
}
