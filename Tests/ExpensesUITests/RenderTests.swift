import AppKit
import ExpensesCore
@testable import ExpensesUI
import SwiftUI
import WidgetKit
import XCTest

/// Renders every widget size and both window tabs off screen. Fails if a view cannot render or a
/// glyph does not exist. `EXPENSES_RENDER_DIR=/some/dir swift test` also writes PNGs to look at.
@MainActor
final class RenderTests: XCTestCase {
  static let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Almaty")!
    return calendar
  }()
  static let now = Push.parseTime("2026-11-25T18:00:00+05:00")!

  static func payment(_ time: String, _ merchant: String, _ category: String, _ value: Double,
                      amount: Double? = nil, currency: String = "₸") -> Push {
    Push(time: time, app: "Kaspi.kz", title: "Kaspi Gold", body: "", amount: amount ?? value, currency: currency,
         value: value, merchant: merchant, category: category)
  }

  static let pushes = [
    payment("2026-11-25T08:10:00+05:00", "YANDEX.GO", "transport", 2480),
    payment("2026-11-25T13:05:00+05:00", "WOLT.COM", "food", 6567),
    payment("2026-11-25T10:08:00+05:00", "ANTHROPIC* CLAUDE SUB", "subscriptions", 107_905.52, amount: 232, currency: "$"),
    payment("2026-11-24T12:39:00+05:00", "SOME SHOP", "", 12722),
    payment("2026-11-20T21:03:24+05:00", "WOLT.COM", "food", -204.5),
    payment("2026-10-30T09:00:00+05:00", "ARBUZ", "food", 18078),
    Push(time: "2026-11-23T17:01:00+05:00", app: "Kaspi.kz", title: "Kaspi Gold", body: "Ваша покупка отклонена системой безопасности"),
    Push(time: "", app: "", title: "unreadable line", body: "{\"time\":\"2026-11-2")
  ]

  func testEverySymbolExists() {
    let looks = ExpenseCategory.starters.map(\.symbol) + CategoryStyle.symbols.map(Optional.some)
    for symbol in looks.compactMap({ $0 }) + [CategoryStyle("groceries").symbol, CategoryStyle("other").symbol] {
      XCTAssertNotNil(NSImage(systemSymbolName: symbol, accessibilityDescription: nil), symbol)
    }
    XCTAssertEqual(CategoryStyle("coffee", look: ExpenseCategory(name: "coffee", symbol: "cup.and.saucer.fill", color: "brown")).color, .brown)
  }

  func testCategoriesRender() throws {
    let feed = Feed(pushes: Self.pushes, categories: [
      ExpenseCategory(name: "food", symbol: "fork.knife", color: "green", merchants: ["WOLT", "GLOVO"]),
      ExpenseCategory(name: "transport", symbol: "car.fill", color: "blue"),
      ExpenseCategory(name: "coffee", symbol: "cup.and.saucer.fill", color: "brown"),
      ExpenseCategory(name: "other")
    ])
    try renderWindow(NavigationStack { CategoriesView(feed: feed, now: Self.now, calendar: Self.calendar) }, name: "categories")
    try renderWindow(CategoryEditor(category: feed.categoryList[0], feed: feed), name: "category-editor")
  }

  func testManyCategoriesMergeIntoOneBar() {
    let totals = (1...7).map { CategoryTotal(category: "c\($0)", value: Double(100 * (8 - $0)), count: 1) }
    let shown = CategoryBars.fit(totals, limit: 4)
    XCTAssertEqual(shown.map(\.category), ["c1", "c2", "c3", "+4 more"])
    XCTAssertEqual(shown.last?.value, 400 + 300 + 200 + 100)
    XCTAssertEqual(CategoryBars.fit(Array(totals.prefix(4)), limit: 4).count, 4, "four fit: nothing merged")
  }

  func testMonthGridRenders() throws {
    let picker = MonthPicker(month: .constant(Month(year: 2026, month: 11)), totals: Feed(pushes: Self.pushes).totals(calendar: Self.calendar),
                             now: Self.now, calendar: Self.calendar)
    try render(picker.grid.padding(14).background(Color(nsColor: .windowBackgroundColor)), name: "month-grid")
    XCTAssertEqual(Money.compact(1_940_000), "1.9M")
    XCTAssertEqual(Money.compact(450_400), "450K")
    XCTAssertEqual(Money.compact(900), "900")
  }

  func testSiriSaysTheMonthAndItsBiggestCategories() {
    let month = [Self.payment("2026-11-02T12:00:00+05:00", "A", "food", 3000), Self.payment("2026-11-03T12:00:00+05:00", "B", "transport", 1000),
                 Self.payment("2026-11-04T12:00:00+05:00", "C", "food", 500)]
    XCTAssertEqual(Money.spending(month, category: nil, base: "KZT"), "This month: 4 500 ₸. Food 3 500 ₸, Transport 1 000 ₸.")
    XCTAssertEqual(Money.spending(month, category: "Food", base: "KZT"), "Food this month: 3 500 ₸, 2 payments.")
    XCTAssertEqual(Money.spending([], category: nil, base: "KZT"), "This month: 0 ₸.")
  }

  func testMoneyReadsLikeTheBanks() {
    XCTAssertEqual(Money.text(243_492.4), "243 492 ₸")
    XCTAssertEqual(Money.text(-204.5), "−205 ₸")  // rounds half away from zero
    XCTAssertEqual(Money.text(0), "0 ₸")
    XCTAssertEqual(Money.original(Self.pushes[2]), "232,00 $")
    XCTAssertNil(Money.original(Self.pushes[0]))
    XCTAssertEqual(Money.text(4.5, code: "USD"), "4,50 $", "cents under 100 of a currency that has them")
    XCTAssertEqual(Money.text(1_234.4, code: "EUR"), "1 234 €")
    XCTAssertEqual(Money.text(50, code: "GEL"), "50,00 GEL")
  }

  @MainActor func testDeletingAnAppsNotificationsNamesThePaymentsThatGo() {
    let feed = Feed()
    var direct = Push(time: "2026-12-01T10:00:00+05:00", app: "Kaspi.kz", title: "Kaspi Gold", body: "Покупка")
    direct.id = "n1"
    direct.amount = 1000
    var row = Push(time: "2026-12-02T12:00:00+05:00", app: "Kaspi statement", title: "", body: "row")
    row.id = "r1"
    row.amount = 500
    row.aliases = ["n2"]
    var ad = Push(time: "2026-12-03T10:00:00+05:00", app: "Kaspi.kz", title: "Акция", body: "ad")
    ad.id = "n3"
    feed.pushes = [direct, row, ad]
    XCTAssertEqual(feed.payments(madeFrom: ["n1", "n2", "n3"]).map(\.id), ["n1", "r1"], "the ad made no payment")
    feed.apply([.delete(id: "n1"), .delete(id: "n3")])
    XCTAssertEqual(feed.pushes.map(\.id), ["r1"])
  }

  func testConditionsBecomeOneWhenAndBack() {
    let list = [
      Condition(field: .title, match: .starts, text: "Kaspi"),
      Condition(field: .title, match: .without, text: "Gold"),
      Condition(field: .body, match: .contains, text: "Бонус"),
      Condition(field: .body, match: .contains, text: "Bonus | Кешбэк"),
      Condition(field: .body, match: .line, text: "  ")
    ]
    let when = Condition.when(list)
    XCTAssertEqual(when?.title, Rule.Test(starts: .init(["Kaspi"]), without: .init(["Gold"])))
    XCTAssertEqual(when?.body, Rule.Test(contains: .init(["Бонус", "Bonus", "Кешбэк"])), "same test twice: either word; empty dropped")
    XCTAssertEqual(Condition.list(when).map(\.text), ["Kaspi", "Gold", "Бонус | Bonus | Кешбэк"])
    XCTAssertFalse(Condition.finds([Condition(field: .body, match: .without, text: "Покупка")]), "without alone finds nothing")
    XCTAssertNil(Condition.when([]))
  }

  func testWidgetSizesRender() throws {
    let payments = Ledger.payments(Self.pushes)
    struct Case {
      let name: String
      let family: WidgetFamily
      let size: CGSize
      let payments: [Push]
      var subscriptions: [Subscription] = []
    }
    let next = [Subscription(key: "MUSIC PLUS", merchant: "MUSIC PLUS", value: 2499, bills: 14, last: "2026-10-27T12:00:00+05:00",
                             next: "2026-11-27", interval: 30)]
    // A busy month: more categories than bars, many payments, a subscription line: the large
    // widget must still fit (it overflowed and lost its top, 2026-12-07).
    let busy = ["food", "transport", "transfers", "other", "subscriptions", "cash", "fees", "games"].enumerated().flatMap { index, category in
      (0..<3).map { day in Self.payment("2026-11-\(10 + day + index)T1\(day):00:00+05:00", "MERCHANT \(index)", category, Double(1000 * (8 - index))) }
    }
    let cases = [
      Case(name: "large-busy", family: .systemLarge, size: CGSize(width: 364, height: 382), payments: busy, subscriptions: next),
      Case(name: "small", family: .systemSmall, size: CGSize(width: 170, height: 170), payments: payments),
      Case(name: "small-empty", family: .systemSmall, size: CGSize(width: 170, height: 170), payments: []),
      Case(name: "medium", family: .systemMedium, size: CGSize(width: 364, height: 170), payments: payments),
      Case(name: "large", family: .systemLarge, size: CGSize(width: 364, height: 382), payments: payments),
      Case(name: "medium-next", family: .systemMedium, size: CGSize(width: 364, height: 170), payments: payments, subscriptions: next),
      Case(name: "large-next", family: .systemLarge, size: CGSize(width: 364, height: 382), payments: payments, subscriptions: next),
      Case(name: "small-stale", family: .systemSmall, size: CGSize(width: 170, height: 170), payments: payments),
      Case(name: "large-stale", family: .systemLarge, size: CGSize(width: 364, height: 382), payments: payments)
    ]
    for test in cases {
      let updated = test.name.hasSuffix("stale") ? Self.now.addingTimeInterval(-3 * 3600) : Self.now
      let view = ExpensesWidgetView(payments: test.payments, family: test.family, now: Self.now, calendar: Self.calendar,
                                    updated: updated, subscriptions: test.subscriptions)
        .padding(16)
        .frame(width: test.size.width, height: test.size.height)
        .background(Color(nsColor: .windowBackgroundColor))
      try render(view, name: test.name)
    }
  }

  /// The window holds AppKit-backed controls (List, Picker) that ImageRenderer draws as a
  /// placeholder, so it is laid out in a real window, never ordered in (Batteries' way).
  func testWindowRenders() throws {
    let feed = Feed(pushes: Self.pushes, updated: Self.now)
    try renderWindow(ExpensesView(feed: feed, now: Self.now, calendar: Self.calendar) { Text("Open at login") }, name: "window")
    let captured = Feed(pushes: Self.pushes.enumerated().map { index, push in
      var push = push
      push.id = "p\(index)"
      if index == 3 { push.hidden = true }
      return push
    }, updated: Self.now)
    captured.captured = Ledger.newestFirst(captured.pushes) + [Self.payment("2026-11-25T12:00:00+05:00", "REPEAT", "", 1)]
    try renderWindow(ExpensesView(feed: captured, now: Self.now, calendar: Self.calendar, tab: .notifications) { EmptyView() }, name: "window-raw")
    captured.rules = [
      Rule(id: "own-ads", app: "Kaspi", kind: "ignore", when: .init(title: .init(starts: .init(["Kaspi Гид"])))),
      Rule(id: "kaspi-purchase", app: "Kaspi", kind: "payment", when: .init(body: .init(line: .init(["Покупка:"]))),
           example: .init(title: "Kaspi Gold", body: "Покупка: 2 500 ₸\nSMALL\nДоступно: 1 ₸"))
    ]
    captured.rules[1].builtIn = true
    captured.rules[1].enabled = false
    captured.rules[1].reads = .init(amount: 2500, currency: "₸", value: 2500, merchant: "SMALL")
    try renderWindow(NavigationStack { RulesView(app: "Kaspi.kz", feed: captured) }, name: "rules")
    try renderWindow(AppNotifications(app: "Kaspi.kz", pushes: captured.captured, feed: captured, now: Self.now, calendar: Self.calendar),
                     name: "app-notifications")
    let purchase = Rule(id: "own-x", app: "Kaspi.kz", kind: "payment", when: .init(body: .init(line: .init(["Оплата:"]))),
                        amount: .init(after: "Оплата:"), merchant: .init(lineAfter: "Оплата:"))
    try renderWindow(RuleEditor(rule: purchase, isNew: true) { _ in }, name: "rule-editor")
    let bonus = Rule(id: "own-b", app: "Kaspi.kz", kind: "ignore",
                     when: .init(title: .init(starts: .init(["Kaspi"]), without: .init(["Gold"])), body: .init(contains: .init(["Бонус"]))))
    try renderWindow(RuleEditor(rule: bonus, isNew: false) { _ in }, name: "rule-editor-conditions")
    try renderWindow(RuleEditor(rule: Rule(id: "own-y", app: "Kaspi.kz", kind: "dont-save"), isNew: true) { _ in }, name: "rule-editor-dont-save")
    let script = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().appending(path: "expenses-capture/parse.js")
    let source = try String(contentsOf: script, encoding: .utf8)
    let parser = try Parser(script: source)
    let unknown = #"{"app":"Kaspi.kz","body":"Оплата: 3 000 ₸\nSHOP\nДоступно: 1 ₸","subtitle":"","time":"2026-11-27T12:00:00+05:00","title":"Kaspi Gold"}"#
    let ad = #"{"app":"Halyk","body":"Tickets are on sale now.","subtitle":"","time":"2026-11-27T12:05:00+05:00","title":"🎟️ Presale is live"}"#
    let teacher = try Teacher(script: source, loaded: Loaded(data: unknown + "\n" + ad, edits: ""))
    let notes = try parser.captured(unknown + "\n" + ad)
    try renderWindow(WhatIsThisView(push: notes.first { $0.app == "Kaspi.kz" }!, feed: captured, teacher: teacher), name: "what-is-this")
    try renderWindow(WhatIsThisView(push: notes.first { $0.app == "Halyk" }!, feed: captured, teacher: teacher), name: "what-is-this-ad")
    var card = Push(time: "2026-11-20T12:00:00+05:00", app: "Kaspi statement", title: "", body: "", amount: 9000,
                    currency: "₸", value: 9000, merchant: "На карту Halyk Bank*0001", category: "transfers", id: "q1")
    card.transfer = true
    card.ownKey = "*0001"
    card.ownQuestion = true
    let asking = Feed(pushes: Self.pushes + [card], updated: Self.now)
    asking.applyAll = { _ in }
    try renderWindow(ExpensesView(feed: asking, now: Self.now, calendar: Self.calendar) { EmptyView() }, name: "window-own-question")
    let subscribed = Feed(pushes: Self.pushes, updated: Self.now)
    subscribed.subscriptions = [
      Subscription(key: "MUSIC PLUS", merchant: "MUSIC PLUS", category: "subscriptions", value: 2499, amount: 2499, currency: "₸",
                   previous: 1999, bills: 14, last: "2026-11-05T12:00:00+05:00", next: "2026-12-05", interval: 30),
      Subscription(key: "CLOUD", merchant: "CLOUD", category: "subscriptions", value: 57778, amount: 125.74, currency: "$",
                   varies: true, bills: 12, last: "2026-11-02T12:00:00+05:00", next: "2026-12-02", interval: 31),
      Subscription(key: "OLD STREAM", merchant: "OLD STREAM", category: "subscriptions", value: 2341, bills: 33,
                   last: "2026-08-15T12:00:00+05:00", next: "2026-09-15", interval: 31, stopped: true),
    ]
    try renderWindow(ExpensesView(feed: subscribed, now: Self.now, calendar: Self.calendar, tab: .subscriptions) { EmptyView() },
                     name: "window-subscriptions")
    let charges = [1999.0, 2499, 2499].enumerated().map { index, value in
      var push = Self.payment("2026-\(9 + index)-05T12:00:00+05:00", "MUSIC PLUS", "subscriptions", value)
      push.recurring = "MUSIC PLUS"
      return push
    }
    try renderWindow(SubscriptionHistory(sub: subscribed.subscriptions[0], payments: Ledger.history(charges, of: "MUSIC PLUS"),
                                         now: Self.now, calendar: Self.calendar), name: "subscription-history")
    try renderWindow(AddExpenseView(categories: ["food", "transport"]) { _ in }, name: "add-expense")
    let saved = Self.payment("2026-11-25T09:30:00+05:00", "WOLT.COM", "food", 3200)
    let onboarding = Feed()
    onboarding.captured = [saved]
    onboarding.banks = [Bank(app: "Kaspi", name: "Kaspi.kz", on: true, rules: 7), Bank(app: "Freedom", name: "Freedom", on: false, rules: 9)]
    var sampleRule = Rule(id: "kaspi-purchase", app: "Kaspi", kind: "payment",
                        when: .init(title: .init(starts: .init(["Kaspi Gold"])), body: .init(starts: .init(["Покупка:"]))),
                        example: .init(title: "Kaspi Gold", body: "Покупка: 2 500 ₸\nSMALL\nДоступно: 1 ₸"))
    sampleRule.builtIn = true
    sampleRule.reads = .init(amount: 2500, value: 2500, merchant: "SMALL")
    onboarding.rules = [sampleRule]
    XCTAssertEqual(CaptureSetupView(feed: onboarding, now: Self.now).sample?.id, "kaspi-purchase")
    try renderWindow(CaptureSetupView(feed: onboarding, now: Self.now), name: "capture-setup")
    try renderWindow(CaptureSetupView(feed: Feed(), now: Self.now), name: "capture-setup-waiting")
    let empty = Feed(problem: "No payments yet: add one, or set up automatic capture")
    try renderWindow(ExpensesView(feed: empty, now: Self.now, calendar: Self.calendar) { EmptyView() }, name: "window-empty")
  }

  /// A payment opened from the list, and its shop: the whole long name, the shop's category.
  func testPaymentAndShopRender() throws {
    let long = "TOO \"VERY LONG RESTAURANT NAME ALMATY MEGA CENTER\""
    let visits = [4500.0, 3200, 2800].enumerated().map { index, value in
      var push = Self.payment("2026-11-\(10 + index)T13:00:00+05:00", long, index == 0 ? "shopping" : "food", value)
      push.recurring = "VERY LONG RESTAURANT NAME ALMATY MEGA CENTER"
      push.id = "v\(index)"
      return push
    }
    let shopFeed = Feed(pushes: Self.pushes + visits, updated: Self.now)
    shopFeed.applyAll = { _ in }
    XCTAssertEqual(Feed.shopCategory(visits), "food", "most of its payments")
    try renderWindow(NavigationStack { PaymentView(feed: shopFeed, original: visits[0], now: Self.now, calendar: Self.calendar) },
                     name: "payment")
    try renderWindow(NavigationStack { ShopView(feed: shopFeed, key: visits[0].recurring!, now: Self.now, calendar: Self.calendar) },
                     name: "shop")
    try renderWindow(ExpensesView(feed: shopFeed, now: Self.now, calendar: Self.calendar, tab: .categories) { EmptyView() },
                     name: "window-categories")
    try renderWindow(NavigationStack {
      CategoryView(feed: shopFeed, name: "food", month: Month(Self.now, calendar: Self.calendar), now: Self.now, calendar: Self.calendar)
    }, name: "category")
    XCTAssertEqual(CategoriesView.change(1200, before: 1000), "+20% vs month before")
    XCTAssertEqual(CategoriesView.change(800, before: 1000), "−20% vs month before")
    XCTAssertNil(CategoriesView.change(800, before: nil))
  }

  /// Sample mode: a full app from made-up notifications, changes in memory only, the real
  /// payments back when it ends.
  @MainActor
  func testSampleDataComesAndGoes() async throws {
    let script = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().appending(path: "expenses-capture/parse.js")
    let reader = Reader(parser: try Parser(script: String(contentsOf: script, encoding: .utf8)))
    let feed = Feed(pushes: Self.pushes)
    var saved: [Correction] = []
    feed.applyAll = { saved += $0 }
    await feed.startSample(reader: reader, now: Self.now)
    XCTAssertTrue(feed.isSample)
    XCTAssertGreaterThan(Ledger.payments(feed.pushes).count, 80)
    try renderWindow(ExpensesView(feed: feed, now: Self.now, calendar: Self.calendar) { EmptyView() }, name: "window-sample")
    let coffee = try XCTUnwrap(feed.pushes.first { $0.merchant == "COFFEE BOOM" }?.id)
    feed.apply(.hide(id: coffee))
    for _ in 0..<50 where feed.pushes.first(where: { $0.id == coffee })?.isHidden != true {
      try await Task.sleep(for: .milliseconds(20))
    }
    XCTAssertEqual(feed.pushes.first { $0.id == coffee }?.isHidden, true, "hidden in the sample")
    XCTAssertEqual(saved, [], "nothing reached the app's saver")
    feed.show(.empty)
    XCTAssertTrue(feed.isSample, "an app read does not replace the sample")
    feed.endSample()
    XCTAssertFalse(feed.isSample)
    XCTAssertEqual(feed.pushes, Self.pushes)
    feed.apply(.hide(id: "x"))
    XCTAssertEqual(saved, [.hide(id: "x")], "the app's saver is back")
  }

  private func renderWindow(_ view: some View, name: String) throws {
    let window = NSWindow(contentViewController: NSHostingController(rootView: view))
    window.styleMask = [.titled, .closable, .resizable]
    // Off screen the window background is not drawn: light, so the PNG reads in a dark-mode session.
    window.appearance = NSAppearance(named: .aqua)
    window.setContentSize(NSSize(width: 560, height: 680))
    window.layoutIfNeeded()
    RunLoop.main.run(until: .now.addingTimeInterval(0.4))
    XCTAssertFalse(window.isVisible, "must never show on screen")
    let content = try XCTUnwrap(window.contentView)
    let rep = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds))
    content.cacheDisplay(in: content.bounds, to: rep)
    XCTAssertGreaterThan(rep.pixelsWide, 500, name)
    guard let dir = ProcessInfo.processInfo.environment["EXPENSES_RENDER_DIR"] else { return }
    try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: URL(filePath: dir).appending(path: "\(name).png"))
  }

  private func render(_ view: some View, name: String) throws {
    let renderer = ImageRenderer(content: view)
    renderer.scale = 2
    let image = try XCTUnwrap(renderer.cgImage, name)
    XCTAssertGreaterThan(image.width, 100, name)
    guard let dir = ProcessInfo.processInfo.environment["EXPENSES_RENDER_DIR"] else { return }
    let png = try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
    try png.write(to: URL(filePath: dir).appending(path: "\(name).png"))
  }
}
