import Foundation

/// Made-up bank notifications for "Try Sample Data": about two months of the app's life (the
/// shops, a weekly grocery order, subscriptions, a refund, a payback, a salary, one notification no
/// rule reads), in the banks' own formats, so the real parse.js reads them. Only ever held in
/// memory (`Feed.startSample`): App Review and a curious new user see a full app, nothing is saved.
public enum Sample {
  public static func loaded(now: Date = .now, calendar: Calendar = .current) -> Loaded {
    var random = Random(seed: 7)
    var lines: [String] = []
    func add(_ date: Date, _ app: String, _ title: String, _ body: String) {
      guard date < now else { return }
      lines.append(Capture.json(["time": Capture.time(date), "app": app, "title": title, "subtitle": "", "body": body]))
    }
    func kaspi(_ date: Date, _ amount: Int, _ merchant: String) {
      add(date, "Kaspi.kz", "Kaspi Gold", "Покупка: \(tenge(amount)) ₸\n\(merchant)\nДоступно: 1 ₸")
    }
    let today = calendar.startOfDay(for: now)
    func day(_ offset: Int, hour: Int) -> Date {
      calendar.date(byAdding: DateComponents(day: offset, hour: hour, minute: random.next(in: 0...59)), to: today)!
    }
    let shops: [(name: String, range: ClosedRange<Int>)] = [
      ("MAGNUM", 3_000...15_000), ("SMALL", 800...4_000), ("COFFEE BOOM", 1_200...2_500), ("YANDEX.GO", 900...3_500)
    ]
    for offset in -60...0 {
      for _ in 0..<random.next(in: 1...3) {
        let shop = shops[random.next(in: 0...(shops.count - 1))]
        kaspi(day(offset, hour: random.next(in: 8...21)), random.next(in: shop.range), shop.name)
      }
      if offset % 7 == 0 {
        add(day(offset, hour: 19), "Freedom", "Списана сумма за заказ Arbuz.kz",
            "-\(tenge(random.next(in: 8_000...20_000))) ₸\nДоступно 1 ₸\nСписано с Deposit Card **0000")
      }
    }
    // Monthly: two subscriptions on their day for four months, a salary on the 1st.
    for months in -4...0 {
      let month = calendar.date(byAdding: .month, value: months, to: calendar.date(from: calendar.dateComponents([.year, .month], from: now))!)!
      kaspi(calendar.date(byAdding: DateComponents(day: 4, hour: 10), to: month)!, 1_990, "SPOTIFY")
      kaspi(calendar.date(byAdding: DateComponents(day: 11, hour: 3), to: month)!, 490, "APPLE.COM/BILL")
      add(calendar.date(byAdding: DateComponents(hour: 12), to: month)!, "Halyk", "",
          "You received a transfer: 450 000 ₸. ТОО ПРИМЕР: зарплата")
    }
    kaspi(day(-9, hour: 13), 6_400, "WOLT.COM")
    add(day(-8, hour: 9), "Kaspi.kz", "Kaspi Gold", "Отмена покупки: 2 500 ₸\nWOLT.COM\nДоступно: 1 ₸")
    add(day(-12, hour: 20), "Freedom", "Перевод Пример П.", "-10 000 ₸\nДоступно 1 ₸\nСписано с Deposit Card **0000")
    add(day(-5, hour: 18), "Kaspi.kz", "Kaspi Gold", "Пополнение: 5 000 ₸\nПример П.\nДоступно: 1 ₸")
    add(day(-2, hour: 11), "Kaspi.kz", "Kaspi.kz", "Скидки недели: до −30% на технику в Kaspi Магазине")
    let start = calendar.date(byAdding: .month, value: -6, to: today)!
    let edits = [
      Correction.merchantCategory(merchant: "MAGNUM", value: "food"),
      .merchantCategory(merchant: "SMALL", value: "food"),
      .merchantCategory(merchant: "COFFEE BOOM", value: "food"),
      .merchantCategory(merchant: "WOLT.COM", value: "food"),
      .merchantCategory(merchant: "Arbuz.kz", value: "food"),
      .merchantCategory(merchant: "YANDEX.GO", value: "transport"),
      .merchantCategory(merchant: "SPOTIFY", value: "subscriptions"),
      .merchantCategory(merchant: "APPLE.COM/BILL", value: "subscriptions")
    ].map { $0.line(at: start) }
    return Loaded(data: lines.joined(separator: "\n"), edits: edits.joined(separator: "\n"))
  }

  /// "12 345": the banks group thousands with a space.
  static func tenge(_ amount: Int) -> String {
    amount.formatted(.number.grouping(.automatic).locale(Locale(identifier: "ru_RU")))
      .replacingOccurrences(of: "\u{00A0}", with: " ").replacingOccurrences(of: "\u{202F}", with: " ")
  }

  /// The same sample every time (a fixed seed), so a screenshot or a review sees the same app.
  struct Random {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next(in range: ClosedRange<Int>) -> Int {
      state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
      return range.lowerBound + Int((state >> 33) % UInt64(range.count))
    }
  }
}
