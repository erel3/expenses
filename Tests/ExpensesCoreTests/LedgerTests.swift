@testable import ExpensesCore
import Foundation
import ExpensesTesting
import XCTest

final class LedgerTests: XCTestCase {
  private let calendar = Fixtures.almaty

  private func payments() throws -> [Push] {
    let parser = Parser()
    return Ledger.payments(parser.reparse(Fixtures.text, edits: Fixtures.edits))
  }

  func testShopsWithoutACategoryMostSpentFirst() throws {
    let parser = Parser()
    let kaspi = { (day: Int, body: String) in
      #"{"time":"2026-11-1\#(day)T12:00:00+05:00","app":"Kaspi.kz","title":"Kaspi Gold","subtitle":"","body":"\#(body)\nДоступно: 1 ₸"}"#
    }
    let lines = [
      kaspi(1, "Покупка: 1 500 ₸\\nCOFFEE BOOM"), kaspi(2, "Покупка: 1 700 ₸\\nCOFFEE BOOM"),
      kaspi(3, "Покупка: 9 000 ₸\\nBIG SHOP"), kaspi(4, "Покупка: 800 ₸\\nTAXI ONE"),
      kaspi(5, "Отмена покупки: 400 ₸\\nREFUND ONLY"),
    ]
    let edits = #"{"time":"2026-11-01T00:00:00+05:00","edit":"category","merchant":"TAXI ONE","value":"transport"}"#
    let pushes = parser.reparse(lines.joined(separator: "\n"), edits: edits)
    let shops = Ledger.uncategorized(pushes)
    XCTAssertEqual(shops.map(\.key), ["BIG SHOP", "COFFEE BOOM", "REFUND ONLY"], "categorized ones left out, a refund-only one last")
    XCTAssertEqual(shops[1].count, 2)
    XCTAssertEqual(Int(shops[1].total), 3200)
    XCTAssertEqual(Int(shops[2].total), -400)
  }

  /// Between a payment's own category and its shop's, the later correction wins: "every payment"
  /// after a payment's own covers it (a tap always changes the category), its own after it holds.
  /// A shop's category moves its payments but the ones set one by one (owner 2026-12-09), unless
  /// it says so ("all"): then the ones set before it move too, one set after keeps its own.
  func testAShopCategoryPassesHandSetPaymentsBy() throws {
    let parser = Parser()
    let kaspi = { (day: Int) in
      #"{"time":"2026-11-1\#(day)T12:00:00+05:00","app":"Kaspi.kz","title":"Kaspi Gold","subtitle":"","body":"Покупка: 1 000 ₸\nWOLT\nДоступно: 1 ₸"}"#
    }
    let text = [kaspi(1), kaspi(2)].joined(separator: "\n")
    let ids = parser.reparse(text).compactMap(\.id)
    let edit = { (time: String, target: String, value: String) in
      #"{"time":"2026-11-2\#(time)T00:00:00+05:00","edit":"category",\#(target),"value":"\#(value)"}"#
    }
    let own = edit("1", #""id":"\#(ids[0])""#, "gifts")
    let shop = edit("2", #""merchant":"WOLT""#, "food")
    let shopAll = edit("2", #""merchant":"WOLT","all":true"#, "food")
    let ownAgain = edit("3", #""id":"\#(ids[0])""#, "gifts")
    let passed = parser.reparse(text, edits: [own, shop].joined(separator: "\n"))
    XCTAssertEqual(passed.map(\.shownCategory), ["gifts", "food"])
    XCTAssertEqual(passed.map { $0.handCategory == true }, [true, false])
    XCTAssertEqual(parser.reparse(text, edits: [own, shopAll].joined(separator: "\n")).map(\.shownCategory), ["food", "food"])
    XCTAssertEqual(parser.reparse(text, edits: [own, shopAll, ownAgain].joined(separator: "\n")).map(\.shownCategory), ["gifts", "food"])
    // A plain one after an "all" one: the payment went with its shop then, and goes on with it.
    XCTAssertEqual(parser.reparse(text, edits: [own, shopAll, edit("4", #""merchant":"WOLT""#, "taxi")].joined(separator: "\n"))
      .map(\.shownCategory), ["taxi", "taxi"])
    XCTAssertEqual(Correction.merchantCategory(merchant: "WOLT", value: "food", handSetToo: true).line(at: .now)
      .contains(#""all":true"#), true)
  }

  /// A shop put in Other on purpose (nobody can sort it) is sorted: no longer asked about.
  func testAShopPutInOtherIsNoLongerUncategorized() throws {
    let text = #"{"time":"2026-11-11T12:00:00+05:00","app":"Kaspi.kz","title":"Kaspi Gold","subtitle":"","body":"Покупка: 1 000 ₸\nWOLT\nДоступно: 1 ₸"}"#
    XCTAssertEqual(Ledger.uncategorized(Parser().reparse(text)).map(\.key), ["WOLT"])
    let other = #"{"time":"2026-11-20T00:00:00+05:00","edit":"category","merchant":"WOLT","value":"other"}"#
    let pushes = Parser().reparse(text, edits: other)
    XCTAssertEqual(pushes.map(\.shownCategory), ["other"])
    XCTAssertEqual(Ledger.uncategorized(pushes).count, 0)
  }

  func testSearchFindsShopsAndPaymentsInEveryMonth() throws {
    let parser = Parser()
    let kaspi = { (time: String, body: String) in
      #"{"time":"\#(time)T12:00:00+05:00","app":"Kaspi.kz","title":"Kaspi Gold","subtitle":"","body":"\#(body)\nДоступно: 1 ₸"}"#
    }
    let lines = [
      kaspi("2026-10-11", "Покупка: 1 500 ₸\\nCOFFEE BOOM"), kaspi("2026-11-12", "Покупка: 1 700 ₸\\nCOFFEE BOOM"),
      kaspi("2026-11-13", "Покупка: 9 000 ₸\\nBIG SHOP"), kaspi("2026-11-14", "Покупка: 800 ₸\\nTAXI ONE"),
    ]
    let edits = #"{"time":"2026-11-01T00:00:00+05:00","edit":"category","merchant":"TAXI ONE","value":"transport"}"#
    let pushes = parser.reparse(lines.joined(separator: "\n"), edits: edits)
    let coffee = Ledger.search(pushes, " Coffee ")
    XCTAssertEqual(coffee.shops.map { [$0.key, String($0.count)] }, [["COFFEE BOOM", "2"]], "both months")
    XCTAssertEqual(coffee.payments.map(\.value), [1700, 1500], "newest first")
    XCTAssertEqual(Ledger.search(pushes, "transport").payments.map(\.merchant), ["TAXI ONE"], "by category")
    XCTAssertEqual(Ledger.search(pushes, "9 000").payments.map(\.merchant), ["BIG SHOP"], "by amount")
    XCTAssertTrue(Ledger.search(pushes, "  ").payments.isEmpty)
    XCTAssertEqual(Ledger.byMonth(Ledger.payments(pushes), calendar: calendar),
                   [Month(year: 2026, month: 10): 1500, Month(year: 2026, month: 11): 11500])
  }

  /// The index finds what looking at every payment finds, in the same order, over a made-up year.
  func testTheSearchIndexFindsWhatAPlainScanFinds() {
    let history = History(years: 1, notesPerMonth: 300, statementYears: 1, shops: 120, edits: 100)
    let pushes = Parser().reparse(history.data, edits: history.editsText)
    let all = Ledger.newestFirst(Ledger.payments(pushes))
    let index = SearchIndex(pushes)
    for query in ["magnum", "A", "кофе", "food", "1500", "1 500", "zzz", "other", "  ", "transport"] {
      let text = query.trimmingCharacters(in: .whitespaces).lowercased()
      let number = Double(text.filter { !$0.isWhitespace }.replacingOccurrences(of: ",", with: "."))
      let plain = text.isEmpty ? [] : all.filter { push in
        [push.merchant, push.title, push.shownCategory].contains { ($0 ?? "").lowercased().contains(text) }
          || number.map { abs($0 - abs(push.amount ?? .nan)) < 0.005 || abs($0 - abs(push.value ?? .nan)) < 0.5 } ?? false
      }
      let found = index.search(query, limit: 50)
      XCTAssertEqual(found.payments, Array(plain.prefix(50)), query)
      let shops = text.isEmpty ? [] : Ledger.shops(all).filter { $0.name.lowercased().contains(text) || $0.key.lowercased().contains(text) }
      XCTAssertEqual(found.shops, shops, query)
    }
  }

  func testMonthTotalCountsRefundsAndForeignInTenge() throws {
    let november = Ledger.inMonth(try payments(), Month(year: 2026, month: 11), calendar: calendar)
    XCTAssertEqual(november.count, 6)
    XCTAssertEqual(Ledger.total(november), 5572.22 - 204.5 + 43674.3 + 3210 + 18078 + 12722, accuracy: 0.001)
  }

  func testMonthsFollowTheLocalCalendarNotUTC() throws {
    // 2026-10-31 23:59 in Almaty is 18:59 UTC: October either way; 2026-11-01 00:30 local is
    // still October 31 in UTC, and must count for November.
    let late = Push(time: "2026-11-01T00:30:00+05:00", app: "Kaspi.kz", title: "", body: "", amount: 1, value: 1)
    XCTAssertEqual(Ledger.inMonth([late], Month(year: 2026, month: 11), calendar: calendar).count, 1)
    XCTAssertEqual(Ledger.inMonth(try payments(), Month(year: 2026, month: 10), calendar: calendar).map(\.value), [1000])
  }

  func testOwnQuestionsGroupTransfersByCardMostMoneyFirst() {
    let transfer = { (key: String, value: Double, time: String) in
      Push(time: time, app: "Kaspi statement", title: "", body: "", amount: value, value: value, merchant: "На карту Bank\(key)")
        .with { $0.transfer = true; $0.ownKey = key; $0.ownQuestion = true }
    }
    let questions = Ledger.ownQuestions([
      transfer("*0001", 100, "2026-11-01T12:00:00+05:00"),
      transfer("*0002", 900, "2026-11-02T12:00:00+05:00"),
      transfer("*0001", 50, "2026-11-03T12:00:00+05:00"),
      Push(time: "2026-11-04T12:00:00+05:00", app: "Kaspi statement", title: "", body: "", amount: 5, value: 5), // no question
    ])
    XCTAssertEqual(questions.map(\.key), ["*0002", "*0001"])
    XCTAssertEqual(questions.last.map { [Double($0.count), $0.value] }, [2, 150])
  }

  func testSubscriptionsComeFromParseJSAfterAReparse() throws {
    let parser = Parser()
    XCTAssertEqual(parser.subscriptions(), [], "nothing before a reparse")
    let lines = [5, 6, 7, 8].map { month in
      #"{"time":"2026-0\#(month)-10T12:00:00+05:00","app":"Kaspi.kz","title":"Kaspi Gold","subtitle":"","body":"Покупка: 1 999 ₸\nMUSIC PLUS\nДоступно: 1 ₸"}"#
    }
    _ = parser.reparse(lines.joined(separator: "\n"))
    let subs = parser.subscriptions(now: try Date("2026-08-20T12:00:00+05:00", strategy: .iso8601))
    XCTAssertEqual(subs.map(\.key), ["MUSIC PLUS"])
    XCTAssertEqual(subs.first?.next, "2026-09-10")
    XCTAssertEqual(subs.first?.monthly, 1999)
  }

  /// Billed on the 31st: charged Feb 28 as February ends, next is Mar 31 (2026-12-09 review).
  func testAMonthEndBillKeepsItsDay() throws {
    let parser = Parser()
    let lines = ["2026-11-30", "2026-12-31", "2027-01-31", "2027-02-28"].map { day in
      #"{"time":"\#(day)T12:00:00+05:00","app":"Kaspi.kz","title":"Kaspi Gold","subtitle":"","body":"Покупка: 1 999 ₸\nMUSIC PLUS\nДоступно: 1 ₸"}"#
    }
    _ = parser.reparse(lines.joined(separator: "\n"))
    XCTAssertEqual(parser.subscriptions(now: try Date("2027-03-01T12:00:00+05:00", strategy: .iso8601)).first?.next, "2027-03-31")
  }

  /// A statement row (date only, written noon +05:00) is on its printed day wherever the device is
  /// (Los Angeles put the 1st's row on the 30th).
  func testADateOnlyRowStaysOnItsDayAnywhere() throws {
    let zone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
    var row = Push(time: "2026-12-01T12:00:00+05:00", app: "Kaspi statement", title: "", body: "")
    row.dateOnly = true
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    XCTAssertEqual(calendar.component(.day, from: try XCTUnwrap(row.date(in: zone))), 1)
    row.dateOnly = nil
    XCTAssertEqual(calendar.component(.day, from: try XCTUnwrap(row.date(in: zone))), 30, "a moment stays the moment")
  }

  func testCorrectionsWriteWhatParseJSReads() {
    let line = Correction.notOwn(value: "*0001").line(at: Date(timeIntervalSince1970: 0))
    XCTAssertTrue(line.contains(#""edit":"not-own""#) && line.contains(#""value":"*0001""#), line)
  }

  func testCategoriesLargestFirstWithOtherForUnknownMerchants() throws {
    let november = Ledger.inMonth(try payments(), Month(year: 2026, month: 11), calendar: calendar)
    let totals = Ledger.byCategory(november)
    XCTAssertEqual(totals.map(\.category), ["subscriptions", "food", "other", "transport"])
    XCTAssertEqual(totals[1].value, 5572.22 - 204.5 + 18078, accuracy: 0.001)
    XCTAssertEqual(totals[1].count, 3)
  }

  func testDaysNewestFirst() throws {
    let days = Ledger.byDay(Ledger.inMonth(try payments(), Month(year: 2026, month: 11), calendar: calendar), calendar: calendar)
    XCTAssertEqual(days.count, 4)
    XCTAssertEqual(days[0].payments.map(\.merchant), ["SOME SHOP"])
    XCTAssertEqual(days.last?.payments.map(\.merchant), ["FACEIT", "WOLT.COM", "WOLT.COM"])
    XCTAssertEqual(Ledger.onDay(try payments(), Fixtures.date("2026-11-20T12:00:00+05:00"), calendar: calendar).count, 3)
  }

  func testMonthsListAlwaysHasTheCurrentOne() throws {
    let now = Fixtures.date("2027-01-05T10:00:00+05:00")
    XCTAssertEqual(Ledger.months(try payments(), now: now, calendar: calendar),
                   [Month(year: 2027, month: 1), Month(year: 2026, month: 11), Month(year: 2026, month: 10)])
    XCTAssertEqual(Month(year: 2026, month: 1).previous, Month(year: 2025, month: 12))
  }

  func testSnapshotKeepsThisAndLastMonthAndRoundTrips() throws {
    let old = Push(time: "2026-09-10T10:00:00+05:00", app: "Kaspi.kz", title: "", body: "", amount: 5, value: 5)
    let snapshot = Snapshot(pushes: try payments() + [old], now: Fixtures.date("2026-11-25T10:00:00+05:00"), calendar: calendar)
    XCTAssertEqual(snapshot.payments.count, 7)
    let url = FileManager.default.temporaryDirectory.appending(path: "expenses-\(UUID())/snapshot.json")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    try snapshot.save(to: url)
    XCTAssertEqual(Snapshot.load(from: url), snapshot)
    XCTAssertEqual(Snapshot.load(from: url.appending(path: "missing")), Snapshot())
  }

  func testSnapshotGoesStaleWhenTheAppStopsWriting() {
    let now = Fixtures.date("2026-11-25T18:00:00+05:00")
    XCTAssertFalse(Snapshot(updated: now.addingTimeInterval(-20 * 60)).isStale(now: now))
    XCTAssertTrue(Snapshot(updated: now.addingTimeInterval(-50 * 60)).isStale(now: now))
    XCTAssertTrue(Snapshot().isStale(now: now), "never written by the app")
    let pushes = [Push(time: "2026-11-25T10:00:00+05:00", app: "Kaspi.kz", title: "", body: "", amount: 1, value: 1)]
    XCTAssertEqual(Snapshot(pushes: pushes, now: now).updated, now)
  }

  /// The overview the screens look up gives what the Ledger scans over every push give.
  func testTheOverviewGivesWhatTheScansGive() async throws {
    let history = History(years: 2, notesPerMonth: 120, statementYears: 1, shops: 60)
    let reading = await Reader().read(Loaded(data: history.data, edits: history.editsText))
    let calendar = Calendar(identifier: .gregorian)
    let overview = Overview(reading, calendar: calendar)
    let payments = Ledger.payments(reading.pushes)
    XCTAssertGreaterThan(payments.count, 1000)
    XCTAssertEqual(overview.paymentCount, payments.count)
    XCTAssertEqual(overview.totals, Dictionary(grouping: reading.pushes.filter { $0.date != nil }) { Month($0.date!, calendar: calendar) }
      .compactMapValues { list in Ledger.payments(list).isEmpty ? nil : Ledger.total(Ledger.payments(list)) })
    for month in overview.months.keys {
      XCTAssertEqual(Ledger.payments(overview.months[month] ?? []), Ledger.inMonth(payments, month, calendar: calendar))
    }
    for name in Set(payments.map(\.shownCategory)) {
      XCTAssertEqual(overview.categoryMonths[name], Ledger.byMonth(payments.filter { $0.shownCategory == name }, calendar: calendar))
    }
    for key in Set(payments.compactMap(\.recurring)) {
      XCTAssertEqual(overview.shops[key] ?? [], Ledger.history(reading.pushes, of: key), key)
    }
    XCTAssertEqual(overview.uncategorized, Ledger.uncategorized(reading.pushes))
    XCTAssertEqual(overview.ownQuestions, Ledger.ownQuestions(reading.pushes))
    XCTAssertEqual(overview.notifications, reading.captured.filter { $0.app != "Manual" })
  }

  /// Log Payment's quick path: the saved line straight into the widget's snapshot, rules and
  /// corrections applied; a bank repeat within a minute or a non-payment changes nothing.
  func testASavedLineGoesStraightIntoTheSnapshot() throws {
    let kaspi = { (time: String, body: String) in
      #"{"time":"2026-12-07T\#(time)+05:00","app":"Kaspi.kz","title":"Kaspi Gold","subtitle":"","body":"\#(body)\nДоступно: 1 ₸"}"#
    }
    let edits = #"{"time":"2026-11-01T00:00:00+05:00","edit":"category","merchant":"COFFEE BOOM","value":"food"}"#
    let first = try XCTUnwrap(Snapshot().adding(kaspi("12:00:00", "Покупка: 1 500 ₸\\nCOFFEE BOOM"), edits: edits, rules: "", rates: [:]))
    XCTAssertEqual(first.payments.map(\.value), [1500])
    XCTAssertEqual(first.payments.first?.category, "food", "corrections apply")
    XCTAssertNil(first.adding(kaspi("12:00:30", "Покупка: 1 500 ₸\\nCOFFEE BOOM"), edits: edits, rules: "", rates: [:]),
                 "the automation ran twice: one payment")
    let second = try XCTUnwrap(first.adding(kaspi("12:05:00", "Покупка: 1 500 ₸\\nCOFFEE BOOM"), edits: edits, rules: "", rates: [:]))
    XCTAssertEqual(second.payments.count, 2, "a real second coffee")
    XCTAssertNil(first.adding(#"{"time":"2026-12-07T13:00:00+05:00","app":"Halyk","title":"Presale","subtitle":"","body":"Tickets"}"#,
                              edits: "", rules: "", rates: [:]), "not a payment")
    let typed = ManualEntry(what: "Lunch", category: "food", amount: 2000, date: Fixtures.date("2026-12-07T13:00:00+05:00")).line
    XCTAssertEqual(first.adding(typed, edits: "", rules: "", rates: [:])?.payments.count, 2)
  }

  func testFilesAreEveryDataAndEditsFileInTheContainer() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "expenses-\(UUID())")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    for name in ["iPhone-2026.json", ".Mac-2026.json.icloud", "iPhone-2026-7f3a9c.json", "kaspi-2026-11-03_2026-12-02.json",
                 "edits-Mac.json", "edits-iPhone-7f3a9c.json", "upload.json", "notes.txt",
                 "notes-2026-12-iPhone-7f3a9c.json", ".notes-2026-11-Mac-0a1b2c.json.icloud", "notes-2026-12-iPhone-spare1-7f3a9c.json",
                 "edits-2026-Mac-0a1b2c.json", "rules-Mac-0a1b2c.json"] {
      try Data().write(to: folder.appending(path: name))
    }
    let files = ICloud.files(in: folder)
    XCTAssertEqual(Set(files.data.map(\.lastPathComponent)), [
      "Mac-2026.json", "iPhone-2026-7f3a9c.json", "iPhone-2026.json", "kaspi-2026-11-03_2026-12-02.json",
      "notes-2026-12-iPhone-7f3a9c.json", "notes-2026-11-Mac-0a1b2c.json", "notes-2026-12-iPhone-spare1-7f3a9c.json"
    ], "old and new names alike")
    XCTAssertEqual(Set(files.edits.map(\.lastPathComponent)), ["edits-Mac.json", "edits-iPhone-7f3a9c.json", "edits-2026-Mac-0a1b2c.json"])
    XCTAssertEqual(files.rules.map(\.lastPathComponent), ["rules-Mac-0a1b2c.json"])
  }

  /// A line torn by a stopped app gets its end before the next one; a file iCloud has not brought
  /// down is never written over, the line goes to a spare beside it.
  func testAppendKeepsLinesWholeAndNeverWritesOverAnUndownloadedFile() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "expenses-\(UUID())")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appending(path: "notes-2026-12-Mac-7f3a9c.json")
    try ICloud.append("{\"a\":1}", to: file)
    let handle = try FileHandle(forWritingTo: file)
    try handle.seekToEnd()
    try handle.write(contentsOf: Data("{\"torn\":".utf8))
    try handle.close()
    try ICloud.append("{\"a\":2}", to: file)
    XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "{\"a\":1}\n{\"torn\":\n{\"a\":2}\n")
    let evicted = folder.appending(path: "notes-2026-11-Mac-7f3a9c.json")
    try Data().write(to: folder.appending(path: ".notes-2026-11-Mac-7f3a9c.json.icloud"))
    try ICloud.append("{\"a\":3}", to: evicted)
    XCTAssertFalse(FileManager.default.fileExists(atPath: evicted.path), "the stand-in's file is not made over it")
    XCTAssertEqual(try String(contentsOf: folder.appending(path: "notes-2026-11-Mac-spare1-7f3a9c.json"), encoding: .utf8), "{\"a\":3}\n")
  }

  func testTheReaderReadsOffTheMainThreadOnlyWhenFilesChanged() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "expenses-\(UUID())")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try Fixtures.text.write(to: folder.appending(path: "Mac-2026-7f3a9c.json"), atomically: true, encoding: .utf8)
    let reader = Reader()
    let first = try await reader.read(folder)
    let reading = try XCTUnwrap(first.reading)
    XCTAssertFalse(reading.pushes.isEmpty)
    XCTAssertEqual(reading.uses, Ledger.uses(reading.pushes))
    let again = try await reader.read(folder)
    XCTAssertNil(again.reading, "nothing changed: no reparse")
    let forced = try await reader.read(folder, force: true)
    XCTAssertNotNil(forced.reading)
  }

  func testTheFastTimeReadsAsTheISOFormatterDoes() {
    for text in ["2026-12-07T13:58:00+05:00", "2024-02-29T23:59:59-03:30", "2019-11-01T00:00:00+00:00", "2000-03-01T12:00:00+14:00"] {
      XCTAssertEqual(Push.fastTime(text), try? Date(text, strategy: .iso8601), text)
    }
    XCTAssertNil(Push.fastTime("2026-12-07T13:58:00Z"), "another shape: the formatter reads it")
    XCTAssertNotNil(Push.parseTime("2026-12-07T13:58:00Z"))
    XCTAssertNil(Push.fastTime("2026-13-07T13:58:00+05:00"))
  }

  func testTheMergeReportComesBackWithTheRead() throws {
    let parser = Parser()
    // A statement of 01–10.12 (issued the 11th) with one row; a push it lists, one it does not.
    let header = #"{"statement":"kaspi-gold","from":"2026-12-01","to":"2026-12-10","issued":"2026-12-11"}"#
    let row = #"{"app":"Kaspi statement","time":"2026-12-05T12:00:00+05:00","date":"2026-12-05","seq":1,"#
      + #""body":"05.12.26 - 2 500,00 ₸ Покупка SMALL","statement":"2026-12-01_2026-12-10"}"#
    let listed = #"{"time":"2026-12-05T10:00:00+05:00","app":"Kaspi.kz","title":"Kaspi Gold","subtitle":"","body":"Покупка: 2 500 ₸\nSMALL\nДоступно: 1 ₸"}"#
    let missing = #"{"time":"2026-12-06T10:00:00+05:00","app":"Kaspi.kz","title":"Kaspi Gold","subtitle":"","body":"Покупка: 999 ₸\nGONE\nДоступно: 1 ₸"}"#
    _ = parser.reparse([header, row, listed, missing].joined(separator: "\n"))
    XCTAssertEqual(parser.report.map(\.kind), [.folded, .dropped])
    XCTAssertEqual(parser.report.last?.merchant, "GONE")
    XCTAssertEqual(MergeNote.summary(parser.report), "1 notification matched, 0 typed entries matched, 1 dropped, 0 kept at the edges")
    _ = parser.reparse(listed)
    XCTAssertEqual(parser.report, [], "no statement: nothing to report")
  }

  func testDeleteRestoreAndPurge() throws {
    let parser = Parser()
    let shop = #"{"time":"2026-12-01T10:00:00+05:00","app":"Kaspi.kz","title":"Kaspi Gold","subtitle":"","body":"Покупка: 1 000 ₸\nSHOP\nДоступно: 1 ₸"}"#
    let id = try XCTUnwrap(parser.reparse(shop).first?.id)
    let at = Fixtures.date("2026-12-05T10:00:00+05:00")
    let deleted = Correction.delete(id: id).line(at: at)
    XCTAssertEqual(parser.reparse(shop, edits: deleted).count, 0)
    XCTAssertEqual(parser.deleted.map(\.id), [id])
    XCTAssertEqual(Parser.captured(shop, edits: deleted).count, 0)
    let restored = deleted + "\n" + Correction.undelete(id: id).line(at: at.addingTimeInterval(60))
    XCTAssertEqual(parser.reparse(shop, edits: restored).count, 1)
    XCTAssertNil(Parser.purge(shop, edits: deleted, now: at.addingTimeInterval(3600), keep: Reader.undoTime), "inside the undo time")
    XCTAssertEqual(Parser.purge(shop + "\n", edits: deleted, now: at.addingTimeInterval(8 * 86400), keep: Reader.undoTime), "")
    XCTAssertTrue(Reader.purges("iPhone-2026-0a1b2c.json", id: "0a1b2c"))
    XCTAssertFalse(Reader.purges("iPhone-2026-ffffff.json", id: "0a1b2c"), "another install's file")
    XCTAssertTrue(Reader.purges("archive-2026.json", id: "0a1b2c"), "a migrated file: the Mac's")
  }

  func testAnAddRequestIsTakenOnceAndOnlyFresh() throws {
    let defaults = try XCTUnwrap(UserDefaults(suiteName: "expenses-tests-add-request"))
    let now = Fixtures.date("2026-12-07T12:00:00+05:00")
    AddRequest.post(at: now, defaults: defaults)
    XCTAssertTrue(AddRequest.take(at: now.addingTimeInterval(5), defaults: defaults))
    XCTAssertFalse(AddRequest.take(at: now.addingTimeInterval(6), defaults: defaults), "taken once")
    AddRequest.post(at: now, defaults: defaults)
    XCTAssertFalse(AddRequest.take(at: now.addingTimeInterval(120), defaults: defaults), "stale")
  }

  func testRulesTravelAsAFile() throws {
    var jusan = Rule(id: "own-jusan", app: "Jusan", kind: "payment", when: .init(body: .init(starts: .init(["Оплата"]))),
                     amount: .init(after: "Оплата"), merchant: .init(lineAfter: "Оплата"))
    jusan.enabled = false
    jusan.reads = .init(amount: 1)
    let file = RuleFile.data([jusan])
    XCTAssertFalse(String(bytes: file, encoding: .utf8)?.contains("enabled") ?? true, "only the rule travels")
    XCTAssertEqual(try RuleFile.rules(in: file), [jusan.stored])
    XCTAssertThrowsError(try RuleFile.rules(in: Data("{\"rules\": 1}".utf8)))
    XCTAssertThrowsError(try RuleFile.rules(in: Data(#"{"expensesRules": 2, "rules": []}"#.utf8)), "a newer format")
    // Imported, it reads: saved as an own rule like any other.
    let parser = Parser()
    let rules = try RuleFile.rules(in: file).map { RuleChange.save($0).line(at: Fixtures.date("2026-12-07T12:00:00+05:00")) }.joined(separator: "\n")
    let note = #"{"time":"2026-12-07T13:00:00+05:00","app":"Jusan","title":"Jusan","subtitle":"","body":"Оплата 1 200 ₸\nCAFE"}"#
    XCTAssertEqual(parser.reparse(note, rules: rules).first?.amount, 1200)
  }

  func testEachInstallWritesItsOwnFiles() {
    let folder = URL(filePath: "/tmp/Documents")
    let now = Fixtures.date("2026-12-07T12:00:00+05:00")
    XCTAssertEqual(ICloud.dataFile(in: folder, now: now, calendar: Fixtures.almaty, id: "7f3a9c").lastPathComponent,
                   "notes-2026-12-Mac-7f3a9c.json")
    XCTAssertEqual(ICloud.editsFile(in: folder, now: now, calendar: Fixtures.almaty, id: "7f3a9c").lastPathComponent,
                   "edits-2026-Mac-7f3a9c.json")
    let spare = ICloud.spareFile(folder.appending(path: "notes-2026-12-iPhone-7f3a9c.json"), 1).lastPathComponent
    XCTAssertEqual(spare, "notes-2026-12-iPhone-spare1-7f3a9c.json")
    XCTAssertTrue(Reader.purges(spare, id: "7f3a9c"), "the spare is this install's")
    XCTAssertFalse(Reader.purges(spare, id: "000000"), "and no other's: the Mac never takes it for a Shortcuts-era file")
    XCTAssertEqual(ICloud.files(in: folder).data, [], "no folder, no files")
    XCTAssertEqual(ICloud.installID, ICloud.installID, "made once, then kept")
    XCTAssertEqual(ICloud.installID.count, 6)
    XCTAssertNotNil(ICloud.deviceIdentity())
  }

  func testARestoredBackupOnAnotherDeviceMakesItsOwnID() throws {
    let defaults = try XCTUnwrap(UserDefaults(suiteName: "install-\(UUID())"))
    let first = ICloud.installID(device: "phone-A", defaults: defaults)
    XCTAssertEqual(ICloud.installID(device: "phone-A", defaults: defaults), first)
    XCTAssertEqual(ICloud.installID(device: nil, defaults: defaults), first, "device unknown: the kept id")
    // The same settings restored onto phone B.
    let second = ICloud.installID(device: "phone-B", defaults: defaults)
    XCTAssertNotEqual(second, first)
    XCTAssertEqual(ICloud.installID(device: "phone-B", defaults: defaults), second)
    // An id kept before the device was: adopted by the device it is on, not replaced.
    let old = try XCTUnwrap(UserDefaults(suiteName: "install-\(UUID())"))
    old.set("7f3a9c", forKey: "installID")
    XCTAssertEqual(ICloud.installID(device: "phone-A", defaults: old), "7f3a9c")
    XCTAssertNotEqual(ICloud.installID(device: "phone-B", defaults: old), "7f3a9c")
  }

  /// The Keychain outlives a reinstall: the new install writes the old files. An id in the
  /// settings moves into the Keychain; an unreadable Keychain falls back to the settings.
  func testAReinstallKeepsItsIDThroughTheKeychain() throws {
    final class Slot: @unchecked Sendable { var value: KeychainSlot.Value = .none }
    let slot = Slot()
    let keychain = KeychainSlot(read: { slot.value }, write: { slot.value = .found($0) })
    let before = try XCTUnwrap(UserDefaults(suiteName: "install-\(UUID())"))
    before.set("8355d2", forKey: "installID")
    before.set("phone-A", forKey: "installDevice")
    XCTAssertEqual(ICloud.installID(device: "phone-A", defaults: before, keychain: keychain), "8355d2")
    XCTAssertEqual(slot.value, .found("8355d2"), "the kept id moved into the Keychain")
    // Reinstalled: the settings are gone, the Keychain is not.
    let after = try XCTUnwrap(UserDefaults(suiteName: "install-\(UUID())"))
    XCTAssertEqual(ICloud.installID(device: "phone-A", defaults: after, keychain: keychain), "8355d2")
    XCTAssertEqual(after.string(forKey: "installID"), "8355d2", "and back in the settings")
    // Locked since restart: the settings' id, nothing new written.
    slot.value = .unavailable
    XCTAssertEqual(ICloud.installID(device: nil, defaults: after, keychain: keychain), "8355d2")
    XCTAssertEqual(slot.value, .unavailable)
  }

  func testOwnRulesSwitchesAndSeen() throws {
    let parser = Parser()
    let builtIn = Rules.list("")
    XCTAssertGreaterThan(builtIn.count, 10, "every built-in rule decodes, the regex and word lists too")
    XCTAssertTrue(builtIn.allSatisfy { $0.builtIn == true && $0.enabled == true })
    XCTAssertEqual(builtIn.first { $0.id == "kaspi-purchase" }?.reads?.merchant, "SOME SHOP")

    let ad = Capture.notificationLine(#"{"app":"Kaspi.kz","title":"Kaspi Гид","subtitle":"","body":"Новые предложения"}"#)
    let buy = Capture.notificationLine(#"{"app":"Kaspi.kz","title":"Kaspi Gold","subtitle":"","body":"Покупка: 1 500 ₸\nSHOP\nДоступно: 1 ₸"}"#)
    let own = Rule(id: "own-ads", app: "Kaspi", kind: "ignore", when: .init(title: .init(starts: .init(["Kaspi Гид"]))))
    let saved = RuleChange.save(own).line(at: Fixtures.date("2026-12-07T12:00:00+05:00"))
    XCTAssertFalse(saved.contains("builtIn"), "what ruleList adds is never written")
    let off = RuleChange.enable(id: "kaspi-purchase", on: false).line(at: Fixtures.date("2026-12-07T12:00:01+05:00"))
    let rules = saved + "\n" + off
    XCTAssertEqual(Rules.list(rules).first, { var rule = own; rule.builtIn = false; rule.enabled = true; return rule }())

    let pushes = parser.reparse(ad + "\n" + buy, rules: rules)
    var uses = Ledger.uses(pushes)
    XCTAssertEqual(uses[pushes.first { $0.title == "Kaspi Гид" }?.id ?? ""], .ignored, "the own rule reads the ad")
    let purchase = try XCTUnwrap(pushes.first { $0.title == "Kaspi Gold" }?.id)
    XCTAssertEqual(uses[purchase], .unused, "kaspi-purchase is off")

    let seen = Correction.seen(id: purchase).line()
    uses = Ledger.uses(parser.reparse(ad + "\n" + buy, edits: seen, rules: rules))
    XCTAssertEqual(uses[purchase], .seen)
    uses = Ledger.uses(parser.reparse(ad + "\n" + buy, edits: seen))
    XCTAssertEqual(uses[purchase], .used, "seen never touches money: switched on again, it counts")
    let dontSave = RuleChange.save(Rule(id: "own-ads", app: "Kaspi", kind: "dont-save", when: own.when))
      .line(at: Fixtures.date("2026-12-07T12:00:02+05:00"))
    XCTAssertFalse(Parser.shouldSave(ad, rules: rules + "\n" + dontSave))
  }

  func testBanksSwitchTogetherAndCodesAreNeverSaved() throws {
    let parser = Parser()
    XCTAssertEqual(Rules.banks("").map(\.name), ["Kaspi.kz", "Freedom", "Halyk"])
    XCTAssertTrue(Rules.banks("").allSatisfy(\.on), "a bank with no line is on")
    let off = RuleChange.bank(app: "Kaspi", on: false).line(at: Fixtures.date("2026-12-07T12:00:00+05:00"))
    XCTAssertEqual(off.contains(#""app-off":"Kaspi""#), true)
    XCTAssertEqual(Rules.banks(off).first?.on, false)
    let buy = Capture.notificationLine(#"{"app":"Kaspi.kz","title":"Kaspi Gold","subtitle":"","body":"Покупка: 1 500 ₸\nSHOP\nДоступно: 1 ₸"}"#)
    let code = Capture.notificationLine(#"{"app":"Kaspi.kz","title":"Kaspi Gold","subtitle":"","body":"Вы совершаете платеж в SHOP 1 500 ₸\nКод: 000000"}"#)
    let pushes = parser.reparse(buy, rules: off)
    XCTAssertEqual(Ledger.uses(pushes)[pushes[0].id ?? ""], .unused, "Kaspi off: its purchase is not read")
    XCTAssertFalse(Parser.shouldSave(code, rules: off), "a security code is never saved, bank on or off")
    XCTAssertEqual(Rules.list(off).first { $0.id == "kaspi-purchase" }?.bankOff, true)
  }

  @MainActor
  func testWhatIsThisMakesARuleAndPreviewsIt() async throws {
    let line = Capture.notificationLine(#"{"app":"Kaspi.kz","title":"Kaspi Gold","subtitle":"","body":"Оплата: 3 000 ₸\nSHOP\nДоступно: 1 ₸"}"#,
                                        at: Fixtures.date("2026-12-07T12:00:00+05:00"))
    let reaction = Capture.notificationLine(#"{"app":"Kaspi.kz","title":"Kaspi Gold","subtitle":"","body":"Name N.: ❤️"}"#,
                                            at: Fixtures.date("2026-12-07T12:05:00+05:00"))
    let data = Fixtures.text + "\n" + line + "\n" + reaction
    let teacher = Teacher(loaded: Loaded(data: data, edits: ""))
    let push = try XCTUnwrap(Parser.captured(data).first { $0.body.hasPrefix("Оплата") })
    let amounts = teacher.amounts(in: push)
    XCTAssertEqual(amounts.map(\.value), [3000, 1], "the amount and the balance are offered")
    let rule = try XCTUnwrap(teacher.suggest(push, kind: "payment", id: "own-t", amount: amounts[0].at, merchant: .line(1)))
    XCTAssertEqual(rule.amount, Rule.Amount(after: "Оплата:"))
    XCTAssertEqual(rule.merchant, Rule.Merchant(lineAfter: "Оплата:"))
    let previewed = await teacher.preview(rule)
    let preview = try XCTUnwrap(previewed)
    XCTAssertEqual(preview.count, 1)
    XCTAssertEqual(preview.taken.first?.merchant, "SHOP")
    XCTAssertEqual(preview.months.first, RulePreview.Month(month: "2026-12", value: 3000, count: 1))

    // An Ignore as broad as the title "Kaspi Gold" never takes a purchase out of spending.
    let heart = try XCTUnwrap(Parser.captured(data).first { $0.body.hasPrefix("Name") })
    XCTAssertEqual(teacher.suggest(heart, kind: "ignore", id: "own-h", amount: nil, merchant: nil)?.when?.body?.starts, .init(["Name N.: ❤️"]))
    let broad = Rule(id: "own-gold", app: "Kaspi", kind: "ignore", when: .init(title: .init(starts: .init(["Kaspi Gold"]))))
    let broadPreview = await teacher.preview(broad)
    XCTAssertEqual(broadPreview?.months, [], "no payment leaves spending")
  }

  func testASecurityCodeIsNeverSavedAndCashbackIsIgnored() throws {
    let parser = Parser()
    let code = Capture.notificationLine(#"{"app":"Kaspi.kz","title":"Kaspi Gold","subtitle":"","body":"Вы совершаете платеж в SHOP 1 500 ₸\nКод: 000000"}"#)
    let buy = Capture.notificationLine(#"{"app":"Kaspi.kz","title":"Kaspi Gold","subtitle":"","body":"Покупка: 1 500 ₸\nSHOP\nДоступно: 1 ₸"}"#)
    XCTAssertFalse(Parser.shouldSave(code))
    XCTAssertTrue(Parser.shouldSave(buy))
    XCTAssertTrue(Parser.shouldSave("not json"), "anything unexpected is saved: capture beats parsing")
    let cashback = Capture.notificationLine(#"{"app":"Freedom","title":"Кешбэк за покупку","subtitle":"","body":"+165,8 ₸\nARBUZ"}"#,
                                            at: Fixtures.date("2026-12-07T12:01:00+05:00"))
    let pushes = parser.reparse(buy + "\n" + cashback)
    let uses = Ledger.uses(pushes)
    XCTAssertEqual(uses[pushes.first { $0.merchant == "SHOP" }?.id ?? ""], .used)
    XCTAssertEqual(uses[pushes.first { $0.title == "Кешбэк за покупку" }?.id ?? ""], .ignored)
  }

  func testCapturedLinesReadAsThePushesTheyWere() throws {
    let parser = Parser()
    let at = Fixtures.date("2026-12-07T12:53:26+05:00")
    // What the automation's Dictionary arrives as.
    let given = #"{"app":"Kaspi.kz","title":"Kaspi Gold","subtitle":"","body":"Покупка: 2 500 ₸\nSMALL\nДоступно: 1 ₸"}"#
    let line = Capture.notificationLine(given, at: at)
    let kaspi = try XCTUnwrap(parser.reparse(line).first)
    XCTAssertEqual(kaspi.app, "Kaspi.kz")
    XCTAssertEqual(kaspi.value, 2500)
    XCTAssertEqual(kaspi.merchant, "SMALL")
    XCTAssertEqual(kaspi.date, at)
    // Anything else is kept whole, never lost.
    let plain = try JSONSerialization.jsonObject(with: Data(Capture.notificationLine("Title\nBody", at: at).utf8)) as? [String: String]
    XCTAssertEqual(plain?["body"], "Title\nBody")
    XCTAssertEqual(plain?["app"], "")
    // A typed payment, the picked category kept, "other" none.
    let typed = parser.reparse(ManualEntry(what: "Coffee", category: "food", amount: 1500.5, date: at).line
      + "\n" + ManualEntry(what: "Taxi", category: "other", amount: 900, date: at.addingTimeInterval(60)).line)
    XCTAssertEqual(typed.map(\.merchant), ["Coffee", "Taxi"])
    XCTAssertEqual(typed.map(\.value), [1500.5, 900])
    XCTAssertEqual(typed.map { $0.category ?? "" }, ["food", ""])
  }

  func testCorrectionsApplyThroughJavaScriptCore() throws {
    let parser = Parser()
    let plain = parser.reparse(Fixtures.text)
    let wolt = try XCTUnwrap(plain.first { $0.merchant == "WOLT.COM" })
    let shop = try XCTUnwrap(plain.first { $0.merchant == "SOME SHOP" })
    let at = Fixtures.date("2026-11-25T12:00:00+05:00")
    let edits = [
      Correction.category(id: try XCTUnwrap(wolt.id), value: "delivery").line(at: at),
      Correction.hide(id: try XCTUnwrap(shop.id)).line(at: at),
      Correction.merchantCategory(merchant: "YANDEX.GO", value: "taxi").line(at: at)
    ].joined(separator: "\n")
    let pushes = parser.reparse(Fixtures.text, edits: edits)
    XCTAssertEqual(pushes.first { $0.id == wolt.id }?.category, "delivery")
    XCTAssertEqual(pushes.first { $0.id == wolt.id }?.edited, ["category"])
    XCTAssertTrue(pushes.first { $0.id == shop.id }?.isHidden ?? false)
    XCTAssertEqual(Set(pushes.filter { $0.merchant == "YANDEX.GO" }.map(\.category)), ["taxi"])
    XCTAssertFalse(Ledger.payments(pushes).contains { $0.id == shop.id }, "hidden is out of totals")
    XCTAssertEqual(Reparse.categories(edits: edits).map(\.name), ["food", "transport", "subscriptions", "delivery", "taxi", "other"])
    XCTAssertEqual(Reparse.categories(edits: edits).first, ExpenseCategory(name: "food", symbol: "fork.knife", color: "green"))
    // The Categories screen's lines, as the parser reads them.
    let later = Fixtures.date("2026-12-31T12:00:00+05:00")
    let more = [Correction.renameCategory(name: "taxi", to: "transport"), .categoryStyle(name: "delivery", symbol: "bag.fill", color: "pink"),
                .orderCategories(["delivery"]), .removeMerchantCategory(merchant: "WOLT")]
      .map { $0.line(at: later) }.joined(separator: "\n")
    let list: [ExpenseCategory] = Reparse.categories(edits: edits + "\n" + more)
    XCTAssertEqual(list.map(\.name), ["delivery", "food", "transport", "subscriptions", "other"])
    XCTAssertEqual(list.first, ExpenseCategory(name: "delivery", symbol: "bag.fill", color: "pink"), "no WOLT rule left")
    XCTAssertEqual(Set(parser.reparse(Fixtures.text, edits: edits + "\n" + more).filter { $0.merchant == "YANDEX.GO" }.map(\.category)),
                   ["transport"])
  }

  func testACorrectionLineIsWhatParseJSReads() throws {
    let at = Fixtures.date("2026-11-25T12:00:00+05:00")
    let line = Correction.amount(id: "abc", value: 950).line(at: at)
    let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
    XCTAssertEqual(object["edit"] as? String, "amount")
    XCTAssertEqual(object["value"] as? Double, 950)
    XCTAssertNotNil(Push.parseTime(try XCTUnwrap(object["time"] as? String)))
  }
}

private extension Push {
  func with(_ change: (inout Push) -> Void) -> Push {
    var copy = self
    change(&copy)
    return copy
  }

  func testSubscriptionHistoryAndNextCharge() throws {
    func charge(_ time: String, _ value: Double, hidden: Bool = false) -> Push {
      var push = Push(time: time, app: "Kaspi.kz", title: "Kaspi Gold", body: "", amount: value, currency: "₸", value: value,
                      merchant: "Music Plus", category: "subscriptions")
      push.recurring = "MUSIC PLUS"
      push.hidden = hidden ? true : nil
      return push
    }
    let pushes = [charge("2026-10-05T12:00:00+05:00", 1999), charge("2026-11-05T12:00:00+05:00", 2499),
                  charge("2026-11-06T12:00:00+05:00", 2499, hidden: true)]
    XCTAssertEqual(Ledger.history(pushes, of: "MUSIC PLUS").map(\.value), [2499, 1999], "newest first, hidden left out")

    let soon = Subscription(key: "A", bills: 3, last: "", next: "2026-12-10", interval: 30)
    let later = Subscription(key: "B", bills: 3, last: "", next: "2026-12-20", interval: 30)
    let gone = Subscription(key: "C", bills: 3, last: "", next: "2026-11-01", interval: 30, stopped: true)
    let snapshot = Snapshot(pushes: [], subscriptions: [later, soon, gone])
    XCTAssertEqual(snapshot.subscriptions.map(\.key), ["B", "A"], "stopped ones are not handed over")
    XCTAssertEqual(snapshot.nextCharge(today: "2026-12-07")?.key, "A")
    XCTAssertEqual(snapshot.nextCharge(today: "2026-12-11")?.key, "B")
    XCTAssertNil(snapshot.nextCharge(today: "2026-12-21"))

    let old = Data(#"{"payments":[],"updated":"2026-12-01T00:00:00Z"}"#.utf8)
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    XCTAssertEqual(try decoder.decode(Snapshot.self, from: old).subscriptions, [], "a snapshot from before still reads")
  }
}

final class CurrencyTests: XCTestCase {
  private func push(_ time: String, _ amount: Double, _ currency: String, tenge: Double?) -> Push {
    Push(time: time, app: "Kaspi.kz", title: "Kaspi Gold", body: "", amount: amount, currency: currency, value: tenge)
  }

  func testPaymentsBecomeTheBaseCurrency() {
    // 1 USD = 500 ₸ = 0.9 EUR in November; 1 USD = 520 ₸ in December.
    let rates: MonthlyRates = ["2026-11": ["kzt": 500, "eur": 0.9], "2026-12": ["kzt": 520]]
    let pushes = [
      push("2026-11-03T10:00:00+05:00", 5000, "₸", tenge: 5000),
      push("2026-11-04T10:00:00+05:00", 9.99, "$", tenge: 5100),
      push("2026-11-05T10:00:00+05:00", 9, "EUR", tenge: nil),
      push("2026-12-01T10:00:00+05:00", -1040, "₸", tenge: -1040),
      push("2023-01-01T10:00:00+05:00", 500, "₸", tenge: 500)
    ]
    let usd = Converter.convert(pushes, to: "USD", rates: rates).map(\.value)
    XCTAssertEqual(usd, [10, 9.99, 10, -2, 1], "tenge at the month's rate; dollars as charged; euros via their rate; the nearest month")
    XCTAssertEqual(Converter.convert(pushes, to: "KZT", rates: [:]), pushes, "tenge: nothing to do")
    XCTAssertNil(Converter.convert([pushes[0]], to: "USD", rates: [:])[0].value, "no rate known")
    let monthly = Subscription(key: "X", value: 2500, previous: 2000, bills: 3, last: "2026-11-10T10:00:00+05:00", next: "2026-12-10", interval: 30)
    XCTAssertEqual(Converter.convert([monthly], to: "USD", rates: rates).map { [$0.value, $0.previous] }, [[5, 4]])
  }

  func testAnOlderSnapshotKeepsItsAmounts() throws {
    let url = FileManager.default.temporaryDirectory.appending(path: "snapshot-kzt-\(UUID()).json")
    defer { try? FileManager.default.removeItem(at: url) }
    let now = Date.now
    let push = Push(time: now.formatted(.iso8601), app: "Kaspi.kz", title: "Покупка", body: "1 500 ₸",
                    amount: 1500, currency: "₸", value: 1500, merchant: "SHOP")
    try Snapshot(pushes: [push], now: now).save(to: url)
    let written = try String(contentsOf: url, encoding: .utf8)
    XCTAssertTrue(written.contains(#""value":1500"#), written)
    try Data(written.replacingOccurrences(of: #""value":"#, with: #""kzt":"#).utf8).write(to: url)
    XCTAssertEqual(Snapshot.load(from: url).payments.first?.value, 1500)
  }

  /// The real source: `EXPENSES_NETWORK_TEST=1 just test`. Asks two dates' USD rates, nothing else.
  func testTheRateSourceAnswers() async throws {
    try XCTSkipUnless(ProcessInfo.processInfo.environment["EXPENSES_NETWORK_TEST"] == "1")
    try? FileManager.default.removeItem(at: RateSource.cacheURL("USD"))
    let rates = await RateSource.rates(base: "USD", months: ["2024-06", "2026-11", "2019-01"])
    XCTAssertEqual(Set(rates.keys), ["2024-06", "2026-11"], "nothing before the source starts")
    let tenge = try XCTUnwrap(rates["2026-11"]?["kzt"])
    XCTAssertTrue((300...800).contains(tenge), "₸ per $: \(tenge)")
    let thisMonth = String(Date.now.formatted(.iso8601.year().month().day().dateSeparator(.dash)).prefix(7))
    let current = await RateSource.rates(base: "USD", months: [thisMonth])
    XCTAssertNotNil(current[thisMonth]?["kzt"], "the current month, from yesterday's rates")
  }

  func testCurrencyCodes() {
    XCTAssertEqual(["₸", "$", "usd", "Доллар", nil].map(Currency.code), ["KZT", "USD", "USD", nil, nil])
    XCTAssertEqual(Currency.symbol("KZT"), "₸")
    XCTAssertEqual(Currency.symbol("GEL"), "GEL")
  }
}

final class SampleTests: XCTestCase {
  /// The sample reads as a full app: every line read by a built-in rule but the one advert, the
  /// subscriptions found, the categories given, a refund and a payback, nothing in the future.
  func testTheSampleReadsLikeRealNotifications() async throws {
    let now = Fixtures.date("2026-12-07T15:00:00+05:00")
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Almaty")!
    let loaded = Sample.loaded(now: now, calendar: calendar)
    XCTAssertEqual(loaded, Sample.loaded(now: now, calendar: calendar), "the same sample every time")
    let reader = Reader()
    let reading = await reader.read(loaded)
    let payments = Ledger.payments(reading.pushes)
    XCTAssertGreaterThan(payments.count, 80)
    XCTAssertTrue(reading.pushes.allSatisfy { ($0.date ?? now) <= now })
    XCTAssertEqual(Set(reading.subscriptions.map(\.merchant)), ["SPOTIFY", "APPLE.COM/BILL"])
    XCTAssertTrue(payments.contains { $0.merchant == "WOLT.COM" && ($0.value ?? 0) < 0 }, "the refund")
    XCTAssertTrue(payments.contains { $0.app == "Kaspi.kz" && ($0.value ?? 0) < 0 && $0.merchant != "WOLT.COM" }, "a friend paying back")
    XCTAssertTrue(Ledger.notSpending(reading.pushes).contains { $0.app == "Halyk" }, "the salary, greyed")
    XCTAssertEqual(payments.filter { $0.category == nil }.map(\.merchant), [], "every shop has a category")
    let unused = reading.captured.filter { reading.uses[$0.id ?? ""] == .unused }
    XCTAssertEqual(unused.map(\.body), ["Скидки недели: до −30% на технику в Kaspi Магазине"])
  }
}
