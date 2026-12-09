@testable import ExpensesParser
import XCTest

final class StatementRowTests: XCTestCase {
  /// A loan paid out onto a Kaspi Gold card (the summary's "Зачисления кредитов"): money in, never
  /// spending. A statement with one was refused as "a row nobody reads" (2026-12-09).
  func testAKaspiLoanPayoutIsMoneyIn() throws {
    let hit = try XCTUnwrap(Statements.kaspiRow("23.11.26 + 350 000,00 ₸ Зачисление кредита"))
    XCTAssertEqual(hit.kind, "income")
    XCTAssertEqual(hit.amount, 350_000)
    XCTAssertEqual(hit.operation, "Зачисление кредита")
  }
}
