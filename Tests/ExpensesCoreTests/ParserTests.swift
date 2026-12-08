@testable import ExpensesCore
import Foundation
import XCTest

final class ParserTests: XCTestCase {
  private func parser() -> Parser {
    Parser()
  }

  func testPaymentsRefundsForeignAndRawArePickedApart() throws {
    let pushes = parser().reparse(Fixtures.text)
    // 11 lines: one probe and one repeated debit dropped.
    XCTAssertEqual(pushes.count, 9)
    let payments = Ledger.payments(pushes)
    // Time order across files: the October line comes first although it is near the file's end.
    XCTAssertEqual(payments.map(\.merchant), ["YANDEX.GO", "WOLT.COM", "WOLT.COM", "FACEIT", "YANDEX.GO", "Arbuz.kz", "SOME SHOP"])
    XCTAssertEqual(payments.map(\.value), [1000, 5572.22, -204.5, 43674.3, 3210, 18078, 12722])
    XCTAssertEqual(payments[3].amount, 95.88)
    XCTAssertEqual(payments[3].currency, "$")
    XCTAssertEqual(payments[6].shownCategory, "other")
    let uses = Ledger.uses(pushes)
    let captured = Parser.captured(Fixtures.text)
    XCTAssertEqual(captured.count, 10, "every line but the probe, the repeat included")
    XCTAssertEqual(captured.filter { $0.id.flatMap { uses[$0] } != .used }.map(\.title),
                   ["Кешбэк за покупку", "Списана сумма за заказ Arbuz.kz", "Presale is live"], "no parser for them, or a repeat")
  }

  func testAnUnreadableLineIsARawPushNotAFailure() throws {
    let pushes = parser().reparse(Fixtures.lines[0] + "\n{\"time\":\"2026-11-2")
    XCTAssertEqual(pushes.count, 2)
    XCTAssertEqual(pushes[1].title, "unreadable line")
    XCTAssertNil(pushes[1].date)
  }

  func testEmptyFileIsNoPushes() throws {
    XCTAssertEqual(parser().reparse(""), [])
  }
}
