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
    XCTAssertNil(try store.launch(since: nil), "nothing saved yet")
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
    XCTAssertEqual(try store.launch(since: nil)?.pushes, [new, old], "the read's own order")

    reading.pushes = [old]
    try store.save(reading)
    XCTAssertEqual(try store.launch(since: nil)?.pushes, [old])
  }

  /// Saves write only what changed; whatever the changes (new, changed, moved, removed rows,
  /// repeated and missing ids, undated pushes, a store reopened in between), what a fresh launch
  /// reads back is exactly the last reading saved.
  func testSavedChangesReadBackAsTheLastReading() throws { // swiftlint:disable:this cyclomatic_complexity
    let url = folder.appending(path: "expenses.sqlite")
    var random = SystemRandomNumberGenerator()
    var serial = 0
    func make() -> Push {
      serial += 1
      let day = Int.random(in: 1...28, using: &random)
      var made = push(String(format: "2026-11-%02dT10:00:00+05:00", day), "p\(serial)", value: Double(serial))
      switch Int.random(in: 0..<10, using: &random) {
      case 0: made.id = nil
      case 1: made.id = "twin"
      case 2: made.time = "no time"
      default: break
      }
      return made
    }
    var reading = Reading.empty
    reading.pushes = (0..<40).map { _ in make() }
    reading.captured = (0..<40).map { _ in make() }
    var store = try LocalStore(at: url)
    for round in 0..<60 {
      for _ in 0..<Int.random(in: 0...6, using: &random) {
        switch Int.random(in: 0..<6, using: &random) {
        case 0: reading.pushes.append(make())
        case 1: reading.captured.insert(make(), at: 0)
        case 2 where !reading.pushes.isEmpty:
          reading.pushes.insert(make(), at: Int.random(in: 0..<reading.pushes.count, using: &random))
        case 3 where !reading.pushes.isEmpty: reading.pushes.remove(at: Int.random(in: 0..<reading.pushes.count, using: &random))
        case 4 where !reading.pushes.isEmpty:
          reading.pushes[Int.random(in: 0..<reading.pushes.count, using: &random)].category = "food\(round)"
        case 5 where !reading.captured.isEmpty:
          let id = reading.captured[Int.random(in: 0..<reading.captured.count, using: &random)].id ?? ""
          reading.uses[id] = [.used, .seen, .unused].randomElement(using: &random)
        default: break
        }
      }
      reading.deleted = Array(reading.pushes.prefix(round % 3))
      try store.save(reading)
      if round % 7 == 0 {
        store = try LocalStore(at: url)
        if round % 14 == 0 { _ = try store.launch(since: nil) }
      }
      let back = try XCTUnwrap(try LocalStore(at: url).launch(since: nil))
      XCTAssertEqual(back.pushes, reading.pushes, "round \(round)")
      XCTAssertEqual(back.captured, reading.captured, "round \(round)")
      XCTAssertEqual(back.deleted, reading.deleted, "round \(round)")
      let usedIDs = Set(reading.captured.compactMap(\.id))
      XCTAssertEqual(back.uses, reading.uses.filter { usedIDs.contains($0.key) }, "round \(round)")
    }
  }

  /// The store is derived: a file it cannot read is started over, not a launch that fails.
  func testAnUnreadableFileIsStartedOver() throws {
    let url = folder.appending(path: "expenses.sqlite")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data("not a database".utf8).write(to: url)
    let store = try LocalStore(at: url)
    XCTAssertNil(try store.launch(since: nil))
    var reading = Reading.empty
    reading.pushes = [push("2026-12-03T10:00:00+05:00", "new")]
    try store.save(reading)
    XCTAssertEqual(try store.launch(since: nil)?.pushes.count, 1)
  }
}
