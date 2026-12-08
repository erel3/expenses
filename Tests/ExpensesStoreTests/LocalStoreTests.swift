import ExpensesCore
@testable import ExpensesStore
import ExpensesTesting
import Foundation
import XCTest

final class LocalStoreTests: XCTestCase {
  private var folder: URL!

  override func setUpWithError() throws {
    folder = FileManager.default.temporaryDirectory.appending(path: "store-\(UUID().uuidString)")
  }

  override func tearDownWithError() throws {
    try? FileManager.default.removeItem(at: folder)
  }

  private func push(_ time: String, _ title: String, value: Double? = 100) -> Push {
    var push = Push(time: time, app: "Manual", title: title, body: "\(value ?? 0)")
    push.amount = value
    push.value = value
    push.id = "id-\(title)"
    return push
  }

  /// Launch gets the kept reading's lists and settings, with only the recent pushes; a later save
  /// replaces everything.
  func testLaunchGivesTheRecentPartOfTheLastSave() throws {
    let store = try LocalStore(at: folder.appending(path: "expenses.sqlite"))
    XCTAssertNil(try store.launch(since: .distantPast), "nothing saved yet")
    let old = push("2026-10-03T10:00:00+05:00", "old")
    let new = push("2026-12-03T10:00:00+05:00", "new")
    var reading = Reading.empty
    reading.pushes = [new, old]
    reading.captured = [new, old]
    reading.uses = ["id-new": .used, "id-old": .hidden]
    reading.deleted = [push("2026-12-01T10:00:00+05:00", "gone")]
    reading.base = "USD"
    reading.report = [MergeNote(event: "fold", time: "2026-12-03T10:00:00+05:00", app: "Kaspi.kz", merchant: "SHOP", value: 100, row: "row")]
    try store.save(reading)

    let since = try XCTUnwrap(Push.parseTime("2026-11-01T00:00:00+05:00"))
    let launched = try XCTUnwrap(try store.launch(since: since))
    XCTAssertEqual(launched.pushes, [new])
    XCTAssertEqual(launched.captured, [new])
    XCTAssertEqual(launched.uses, ["id-new": .used])
    XCTAssertEqual(launched.deleted.map(\.title), ["gone"], "deleted ones are few: all of them")
    XCTAssertEqual(launched.base, "USD")
    XCTAssertEqual(launched.report, [], "the report waits for the read")
    XCTAssertEqual(try store.launch(since: .distantPast)?.pushes, [new, old], "the read's own order")

    reading.pushes = [old]
    try store.save(reading)
    XCTAssertEqual(try store.launch(since: .distantPast)?.pushes, [old])
  }

  /// The store is derived: a file it cannot read is started over, not a launch that fails.
  func testAnUnreadableFileIsStartedOver() throws {
    let url = folder.appending(path: "expenses.sqlite")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data("not a database".utf8).write(to: url)
    let store = try LocalStore(at: url)
    XCTAssertNil(try store.launch(since: .distantPast))
    var reading = Reading.empty
    reading.pushes = [push("2026-12-03T10:00:00+05:00", "new")]
    try store.save(reading)
    XCTAssertEqual(try store.launch(since: .distantPast)?.pushes.count, 1)
  }
}
