import ExpensesCore
@testable import ExpensesUI
import XCTest

final class ModelSuggestionTests: XCTestCase {
  private let purchase = Push(time: "2026-12-07T12:00:00+05:00", app: "Jusan", title: "Jusan Bank",
                              body: "Оплата 2 500 ₸\nSMALL SHOP\nДоступно: 1 ₸")
  private let amounts = [
    Teacher.Amount(at: 6, text: "2 500 ₸", value: 2500, currency: "₸"),
    Teacher.Amount(at: 37, text: "1 ₸", value: 1, currency: "₸")
  ]

  func testTheModelsWordsBecomeThePicks() {
    let picked = ModelSuggestion.picks(money: true, amountText: "2 500 ₸", merchantText: "Small Shop", push: purchase, amounts: amounts)
    XCTAssertEqual(picked, ModelSuggestion(amount: 6, merchant: .line(1)))
    XCTAssertEqual(ModelSuggestion.picks(money: true, amountText: "2500", merchantText: "Jusan", push: purchase, amounts: amounts)?.merchant,
                   .title, "a merchant only in the title")
    XCTAssertNil(ModelSuggestion.picks(money: true, amountText: "777 ₸", merchantText: "", push: purchase, amounts: amounts),
                 "an amount the text does not hold")
    XCTAssertEqual(ModelSuggestion.picks(money: false, amountText: "", merchantText: "", push: purchase, amounts: []), ModelSuggestion(kind: "ignore"))
  }

  /// The real model, on made-up notifications: `EXPENSES_MODEL_TEST=1 just test` on a Mac with
  /// Apple Intelligence. Not in the default run: slow, and its answers may change with the OS.
  func testTheModelReadsMadeUpNotifications() async throws {
    try XCTSkipUnless(ProcessInfo.processInfo.environment["EXPENSES_MODEL_TEST"] == "1" && ModelSuggestion.isAvailable)
    let suggestion = await ModelSuggestion.ask(purchase, amounts: amounts)
    XCTAssertEqual(suggestion, ModelSuggestion(amount: 6, merchant: .line(1)))
    let advert = Push(time: "2026-12-07T12:00:00+05:00", app: "Jusan", title: "Скидки недели",
                      body: "Успейте купить со скидкой до 50% в приложении!")
    let read = await ModelSuggestion.ask(advert, amounts: [])
    XCTAssertEqual(read?.kind, "ignore")
  }

  /// The real model with the examples the app gives it (the owner's own sorted shops). Checked on
  /// real data 2026-12-08: 81 of 90 sorted shops got the owner's category, 9 a near one.
  func testShopsGetTheirCategoriesFromTheModel() async throws {
    try XCTSkipUnless(ProcessInfo.processInfo.environment["EXPENSES_MODEL_TEST"] == "1" && ModelSuggestion.isAvailable)
    let shop = { (name: String) in Ledger.Shop(key: name, name: name, count: 1, total: 1000) }
    let picks = await CategorySuggestions.ask(
      [shop("COFFEE BOOM ALMATY KZ"), shop("TAXI MAXIM ALMATY KZ"), shop("SMALL SUPERMARKET ALMATY KZ"), shop("SHELL AZS 12 ALMATY KZ")],
      categories: CategorySuggestions.choices(["food", "transport", "subscriptions", "shopping", "transfers", "other"]),
      examples: [("MAGNUM CASH&CARRY", "food"), ("INDRIVE", "transport"), ("SPOTIFY", "subscriptions"), ("ZARA ALMATY KZ", "shopping")])
    XCTAssertEqual(picks["COFFEE BOOM ALMATY KZ"], "food")
    XCTAssertEqual(picks["TAXI MAXIM ALMATY KZ"], "transport")
    XCTAssertEqual(picks["SHELL AZS 12 ALMATY KZ"], "transport")
    XCTAssertNotEqual(picks["SMALL SUPERMARKET ALMATY KZ"], "transport")
  }

  /// A full page (10 shops): every shop gets its own category, not its neighbour's. The schema's
  /// fields once sorted as text (shop1, shop10, shop2…) while the prompt listed shop1…shop10, and
  /// the model answered field by field: wrong picks from the second page of a sheet on.
  func testAFullPageGetsEachShopsOwnCategory() async throws {
    try XCTSkipUnless(ProcessInfo.processInfo.environment["EXPENSES_MODEL_TEST"] == "1" && ModelSuggestion.isAvailable)
    let expected = [
      ("COFFEE BOOM ALMATY KZ", "food"), ("YANDEX GO TAXI ALMATY KZ", "transport"), ("BURGER KING ALMATY KZ", "food"),
      ("SHELL AZS 12 ALMATY KZ", "transport"), ("PIZZA HUT ALMATY KZ", "food"), ("CITY PARKING ALMATY KZ", "transport"),
      ("STARBUCKS ALMATY KZ", "food"), ("HELIOS FUEL STATION ALMATY KZ", "transport"), ("KFC ALMATY KZ", "food"),
      ("NETFLIX.COM", "subscriptions")
    ]
    let picks = await CategorySuggestions.ask(
      expected.map { Ledger.Shop(key: $0.0, name: $0.0, count: 1, total: 1000) },
      categories: CategorySuggestions.choices(["food", "transport", "subscriptions", "shopping", "other"]),
      examples: [("MAGNUM CASH&CARRY", "food"), ("INDRIVE", "transport"), ("SPOTIFY", "subscriptions"), ("ZARA ALMATY KZ", "shopping")])
    let wrong = expected.filter { picks[$0.0] != $0.1 }.map { "\($0.0): \(picks[$0.0] ?? "none")" }
    XCTAssertLessThanOrEqual(wrong.count, 1, wrong.joined(separator: ", "))
  }

  func testSkippedShopsComeLast() {
    let shops = ["A", "B", "C", "D"].map { Ledger.Shop(key: $0, name: $0, count: 1, total: 1) }
    XCTAssertEqual(CategorySuggestions.order(shops, skipped: ["A", "C"]).map(\.key), ["B", "D", "A", "C"])
  }

  func testCategoryChoicesLeaveOutTheBanksOwn() {
    XCTAssertEqual(CategorySuggestions.choices(["food", "transfers", "fees", "cash", "other", "games"]), ["food", "games"])
  }
}
