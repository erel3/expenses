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

  /// The statement ends on the 10th and the 10th's push is missing: the 11th's own push of the
  /// same coffee is the 11th's payment, not the 10th's row (it was taken, and the 11th left short).
  /// A push minutes after midnight still finds the day before's row.
  func testAPushPastAStatementsEndKeepsItsDayUnlessNearMidnight() {
    let row = #"{"app":"Kaspi statement","time":"2026-12-10T12:00:00+05:00","date":"2026-12-10","seq":1,"#
      + #""body":"10.12.26 - 1 000,00 ₸ Покупка COFFEE","statement":"2026-12-01_2026-12-10"}"#
    let header = Self.header
    let next = { (time: String) in
      #"{"time":"2026-12-11T\#(time):00+05:00","app":"Kaspi.kz","title":"Kaspi Gold","subtitle":"","body":"Покупка: 1 000 ₸\nCOFFEE\nДоступно: 1 ₸"}"#
    }
    XCTAssertEqual(Reparse.reparse([header, row, next("15:00")].joined(separator: "\n")).entries.count, 2)
    XCTAssertEqual(Reparse.reparse([header, row, next("00:20")].joined(separator: "\n")).entries.count, 1)
  }

  /// The same statement imported on two devices: two files, one statement; a row the second copy
  /// gives differently is not counted twice (and a Halyk statement of the same days is no copy).
  func testAStatementImportedTwiceCountsOnce() {
    let copy = Self.row(1, "SHOP A").replacingOccurrences(of: "SHOP A", with: "SHOP  A")
    let text = [Self.header, Self.row(1, "SHOP A"), Self.header, copy].joined(separator: "\n")
    XCTAssertEqual(Reparse.reparse(text).entries.count, 1)
    let halyk = #"{"statement":"halyk","from":"2026-12-01","to":"2026-12-10","issued":"2026-12-11"}"#
    let halykRow = #"{"app":"Halyk statement","time":"2026-12-05T12:00:00+05:00","date":"2026-12-05","seq":1,"#
      + #""body":"05.12.2026\t-500,00\tKZT\t0,00\t-500,00\t0,00\tKZT\nОперация оплаты у коммерсанта SHOP","statement":"2026-12-01_2026-12-10"}"#
    XCTAssertEqual(Reparse.reparse([Self.header, Self.row(1, "SHOP A"), halyk, halykRow].joined(separator: "\n")).entries.count, 2)
  }

  /// A statement issued on its last day lists that day so far: its rows show, its pushes fold into
  /// them, a later push with no row stays. A statement listing the whole day takes it over.
  func testTheIssueDaysRowsShowUntilAStatementListsTheWholeDay() {
    let partial = #"{"statement":"kaspi-gold","from":"2026-12-01","to":"2026-12-10","issued":"2026-12-10"}"#
    let row = { (seq: Int, name: String, statement: String) in
      #"{"app":"Kaspi statement","time":"2026-12-10T12:00:00+05:00","date":"2026-12-10","seq":\#(seq),"#
        + #""body":"10.12.26 - 1 000,00 ₸ Покупка \#(name)","statement":"\#(statement)"}"#
    }
    let push = { (time: String, name: String) in
      #"{"time":"2026-12-10T\#(time):00+05:00","app":"Kaspi.kz","title":"Kaspi Gold","subtitle":"","body":"Покупка: 1 000 ₸\n\#(name)\nДоступно: 1 ₸"}"#
    }
    let early = row(1, "SHOP A", "2026-12-01_2026-12-10")
    let text = [partial, early, push("09:00", "SHOP A"), push("20:00", "SHOP B")].joined(separator: "\n")
    let entries = Reparse.reparse(text).entries
    XCTAssertEqual(entries.map(\.app).sorted(), ["Kaspi statement", "Kaspi.kz"], "SHOP A folded into its row, SHOP B kept")

    let whole = #"{"statement":"kaspi-gold","from":"2026-12-10","to":"2026-12-20","issued":"2026-12-21"}"#
    let later = [whole, row(1, "SHOP A", "2026-12-10_2026-12-20"), row(2, "SHOP B", "2026-12-10_2026-12-20")]
    let both = Reparse.reparse(([text] + later).joined(separator: "\n")).entries
    XCTAssertEqual(both.filter { $0.day == "2026-12-10" }.map(\.statement), ["2026-12-10_2026-12-20", "2026-12-10_2026-12-20"])

    // Issued the same day: a year's statement imported before its issue day was kept, and a week's
    // imported after (the owner's Halyk, 2026-12-09): the one listing the day shows it.
    let year = #"{"statement":"kaspi-gold","from":"2025-12-10","to":"2026-12-10","issued":"2026-12-10"}"#
    let week = [partial.replacingOccurrences(of: "2026-12-01", with: "2026-12-04"), row(1, "SHOP A", "2026-12-04_2026-12-10")]
    let shown = Reparse.reparse(([year] + week).joined(separator: "\n")).entries
    XCTAssertEqual(shown.map(\.statement), ["2026-12-04_2026-12-10"])
  }

  func testLargestRemainderGivesEveryUnitAndAtMostOneExtra() {
    XCTAssertEqual(Reparse.apportion(100, [1.0 / 3, 1.0 / 3, 1.0 / 3]), [34, 33, 33])
    XCTAssertEqual(Reparse.apportion(-100, [0.5, 0.5]), [-50, -50])
    XCTAssertEqual(Reparse.apportion(-101, [0.5, 0.5]), [-50, -51], "the larger remainder, then the earlier")
    XCTAssertEqual(Reparse.apportion(7, [0.1, 0.2, 0.7]).reduce(0, +), 7)
  }
}
