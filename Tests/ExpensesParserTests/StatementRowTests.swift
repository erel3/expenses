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

  /// The amount in another currency on the operation's own line (the summary check took it, the
  /// row read nothing: the payment was lost, 2026-12-09 review).
  func testAKaspiForeignAmountOnTheOperationsLineIsRead() throws {
    let hit = try XCTUnwrap(Statements.kaspiRow("23.11.26 - 14 607,97 ₸ (- 28,74 EUR) Покупка LinkedIn"))
    XCTAssertEqual(hit.amount, 28.74)
    XCTAssertEqual(hit.currency, "EUR")
    XCTAssertEqual(hit.kzt, 14_607.97)
    XCTAssertEqual(hit.merchant, "LinkedIn")
  }

  /// A Halyk row's key is its numbers line: the same row in another language's copy answers to it.
  func testAHalykRowKeyIsTheSameInEveryLanguage() {
    let line = { (words: String) in
      Reparse.Line(fields: ["app": .string("Halyk statement"), "date": .string("2026-12-01"), "seq": .number(1),
                            "body": .string("01.12.2026\t-1 000,00\tKZT\t0,00\t-1 000,00\t0,00\tKZT\n" + words)], index: 0)
    }
    XCTAssertEqual(Reparse.rowKey(line("Операция оплаты у коммерсанта SHOP")), Reparse.rowKey(line("Payment to merchant SHOP")))
  }

  /// Renaming a category moves the payments no correction gave it too: a typed one, the bank's.
  func testARenameReachesTypedPayments() {
    let typed = #"{"time":"2026-12-01T10:00:00+05:00","app":"Manual","title":"pills","subtitle":"health","body":"1000"}"#
    let rename = #"{"time":"2026-12-02T10:00:00+05:00","edit":"category-rename","name":"health","value":"medical"}"#
    let delete = #"{"time":"2026-12-03T10:00:00+05:00","edit":"category-delete","name":"medical"}"#
    let read = { (edits: String) in Reparse.reparse(typed, edits: Edits(edits), rules: Rules.active(""), rates: [:], now: Date()).entries.map(\.category) }
    XCTAssertEqual(read(rename), ["medical"])
    XCTAssertEqual(read(rename + "\n" + delete), [""])
  }
}
