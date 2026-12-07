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
}
