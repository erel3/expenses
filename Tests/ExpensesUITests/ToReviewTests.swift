import ExpensesCore
@testable import ExpensesUI
import XCTest

@MainActor
final class ToReviewTests: XCTestCase {
  /// Before any ✕: this month's shops without a category. After it: only a shop whose first
  /// payment came later, so the same shops never come back.
  func testNewShopsAreThoseFirstPaidAfterTheLastDismissal() {
    let kaspi = { (time: String, body: String) in
      #"{"time":"\#(time)T12:00:00+05:00","app":"Kaspi.kz","title":"Kaspi Gold","subtitle":"","body":"\#(body)\nДоступно: 1 ₸"}"#
    }
    let lines = [
      kaspi("2026-10-05", "Покупка: 1 000 ₸\\nOLD SHOP"), kaspi("2026-11-03", "Покупка: 1 200 ₸\\nOLD SHOP"),
      kaspi("2026-11-04", "Покупка: 900 ₸\\nTAXI ONE"), kaspi("2026-11-20", "Покупка: 3 000 ₸\\nNEW SHOP"),
      kaspi("2026-10-10", "Покупка: 500 ₸\\nOCTOBER ONLY"),
    ]
    let edits = #"{"time":"2026-11-01T00:00:00+05:00","edit":"category","merchant":"TAXI ONE","value":"transport"}"#
    let feed = Feed(pushes: Parser().reparse(lines.joined(separator: "\n"), edits: edits))
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Almaty")!
    let now = ISO8601DateFormatter().date(from: "2026-11-25T12:00:00+05:00")!
    let keys = { (after: String?) in
      ToReview.newShops(feed, after: after.map { ISO8601DateFormatter().date(from: $0)!.timeIntervalSince1970 } ?? 0,
                        now: now, calendar: calendar).map(\.key).sorted()
    }
    XCTAssertEqual(keys(nil), ["NEW SHOP", "OLD SHOP"], "never dismissed: this month's, categorized ones left out")
    XCTAssertEqual(keys("2026-11-10T00:00:00+05:00"), ["NEW SHOP"], "first paid after the ✕")
    XCTAssertEqual(keys("2026-11-21T00:00:00+05:00"), [], "nothing new since")
  }
}
