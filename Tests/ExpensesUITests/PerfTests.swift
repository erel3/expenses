@testable import ExpensesCore
import ExpensesStore
import ExpensesTesting
@testable import ExpensesUI
import XCTest

/// The scale the apps are built for (architecture v2): a 20-year history, measured in a release
/// build (`just perf`; `EXPENSES_PERF_YEARS` for a smaller run). Each phase adds its budgets here.
@MainActor
final class PerfTests: XCTestCase {
  private func time<T>(_ label: String, _ body: () async throws -> T) async rethrows -> T {
    let start = Date()
    let value = try await body()
    print("PERF \(label): \(Int(Date().timeIntervalSince(start) * 1000)) ms")
    return value
  }

  func testTwentyYears() async throws {
    let environment = ProcessInfo.processInfo.environment
    guard environment["EXPENSES_PERF"] != nil else { throw XCTSkip("just perf") }
    let years = Int(environment["EXPENSES_PERF_YEARS"] ?? "") ?? 20
    let history = await time("generate \(years) years") { History(years: years, statementYears: min(10, years)) }
    print("PERF notes \(history.notes), statement rows \(history.statementRows), edits \(history.edits), files \(history.files.count)")
    if let dump = environment["EXPENSES_PERF_DUMP"] {
      for (name, text) in history.files { try text.write(to: URL(filePath: dump).appending(path: name), atomically: true, encoding: .utf8) }
    }
    let loaded = Loaded(data: history.data, edits: history.editsText)
    let reader = Reader()
    let reading = await time("full read") { await reader.read(loaded) }
    let payments = Ledger.payments(reading.pushes)
    print("PERF payments \(payments.count), merge \(MergeNote.summary(reading.report))")
    XCTAssertGreaterThan(payments.count, years * 12 * 600, "most notes are payments")
    let overview = await time("overview (off the main thread)") { Overview(reading) }
    let feed = Feed()
    await time("feed.show") { feed.show(reading, overview: overview) }
    let index = await time("search index") { SearchIndex(reading.pushes) }
    await time("search keystroke") { _ = index.search("magnum") }
    await time("search keystroke, nothing found") { _ = index.search("zzzz") }
    await time("search keystroke, an amount") { _ = index.search("1500") }
    await time("uncategorized") { _ = Ledger.uncategorized(reading.pushes) }
    await time("redraw: month totals") { _ = feed.totals(calendar: .current) }
    // What a screen asks on every redraw (budget: a frame, 16 ms).
    await time("redraw: payments count") { _ = feed.paymentCount }
    await time("redraw: own-card question") { _ = feed.ownQuestions.first }
    let key = payments.last?.recurring ?? ""
    await time("redraw: a shop's history") { _ = feed.history(of: key) }
    await time("redraw: uncategorized") { _ = feed.uncategorized.count }
    await time("redraw: notifications list") { _ = NotificationsView.notifications(feed) }
    await time("redraw: a month") { _ = feed.pushes(in: Month(payments[0].date!, calendar: .current), calendar: .current) }
    let folder = FileManager.default.temporaryDirectory.appending(path: "perf-store-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = try LocalStore(at: folder.appending(path: "expenses.sqlite"))
    try await time("store save, first") { try store.save(reading) }
    var next = reading
    var new = Push(time: "2026-12-31T12:00:00+05:00", app: "Kaspi.kz", title: "Kaspi Gold", body: "Покупка: 1 500 ₸\nSHOP")
    new.id = "new-one"
    new.amount = 1500
    next.pushes.append(new)
    next.captured.insert(new, at: 0)
    try await time("store save, one notification more") { try store.save(next) }
    let newest = reading.pushes.compactMap(\.date).max() ?? .now
    let month = Calendar.current.date(byAdding: .month, value: -2, to: newest) ?? newest
    let launched = try await time("store launch, 2 months") { try store.launch(since: month) }
    print("PERF launch pushes \(launched?.pushes.count ?? 0)")
    let whole = try await time("store launch, everything") { try store.launch(since: nil) }
    XCTAssertEqual(whole?.pushes.count, next.pushes.count)
  }
}
