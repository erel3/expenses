@testable import ExpensesUI
import XCTest

final class MoneyTypingTests: XCTestCase {
  /// What JSON cannot hold is no amount: writing "inf" stopped the app (2026-12-09 review).
  func testOnlyFiniteAmountsAreRead() {
    XCTAssertEqual(Money.amount("1 500,5"), 1500.5)
    XCTAssertEqual(Money.amount("-200"), -200)
    for text in ["inf", "nan", "1e400", "-infinity", "1e13"] { XCTAssertNil(Money.amount(text), text) }
  }

  /// Fix Amount starts from the amount as it is, tiyn kept: Save unchanged changes nothing.
  func testAnAmountIsTypedBackWhole() {
    XCTAssertEqual(Money.typed(1500), "1500")
    XCTAssertEqual(Money.typed(1234.56), "1234,56")
    XCTAssertEqual(Money.amount(Money.typed(1234.56)), 1234.56)
    XCTAssertEqual(Money.typed(-300.5), "-300,50")
  }
}
