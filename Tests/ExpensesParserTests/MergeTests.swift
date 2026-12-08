@testable import ExpensesParser
import XCTest

final class MergeTests: XCTestCase {
  private static let header = #"{"statement":"kaspi-gold","from":"2026-12-01","to":"2026-12-10","issued":"2026-12-11"}"#

  private static func row(_ seq: Int, _ name: String) -> String {
    #"{"app":"Kaspi statement","time":"2026-12-05T12:00:00+05:00","date":"2026-12-05","seq":\#(seq),"#
      + #""body":"05.12.26 - 1 000,00 ₸ Покупка \#(name)","statement":"2026-12-01_2026-12-10"}"#
  }

  private static func push(_ time: String, _ name: String) -> String {
    #"{"time":"2026-12-05T\#(time):00+05:00","app":"Kaspi.kz","title":"Kaspi Gold","subtitle":"","body":"Покупка: 1 000 ₸\n\#(name)\nДоступно: 1 ₸"}"#
  }

  /// Two pushes of the same tenge on a day: the one naming a row gets it, even when a push the
  /// statement names otherwise came first (parse.js gave that one the first free row).
  func testAPushThatNamesItsRowGetsIt() {
    let unknown = Self.push("10:00", "QR SOMETHING")
    let named = Self.push("11:00", "SHOP B")
    let text = [Self.header, Self.row(1, "SHOP B"), Self.row(2, "SHOP A"), unknown, named].joined(separator: "\n")
    let entries = Reparse.reparse(text).entries
    let unknownID = Entry.pushID(JSON.parse(unknown)!.object!)
    let namedID = Entry.pushID(JSON.parse(named)!.object!)
    XCTAssertEqual(entries.count, 2)
    XCTAssertEqual(entries.first { $0.merchant == "SHOP B" }?.aliases, [namedID])
    XCTAssertEqual(entries.first { $0.merchant == "SHOP A" }?.aliases, [unknownID])
    XCTAssertEqual(entries.first { $0.merchant == "SHOP B" }?.time, "2026-12-05T11:00:00+05:00")
  }

  func testLargestRemainderGivesEveryUnitAndAtMostOneExtra() {
    XCTAssertEqual(Reparse.apportion(100, [1.0 / 3, 1.0 / 3, 1.0 / 3]), [34, 33, 33])
    XCTAssertEqual(Reparse.apportion(-100, [0.5, 0.5]), [-50, -50])
    XCTAssertEqual(Reparse.apportion(-101, [0.5, 0.5]), [-50, -51], "the larger remainder, then the earlier")
    XCTAssertEqual(Reparse.apportion(7, [0.1, 0.2, 0.7]).reduce(0, +), 7)
  }
}
