import Foundation

/// A month of the calendar, as the window and the widget count it.
public struct Month: Hashable, Comparable, Sendable {
  public let year: Int
  public let month: Int

  public init(year: Int, month: Int) {
    self.year = year
    self.month = month
  }

  public init(_ date: Date, calendar: Calendar = .current) {
    let parts = calendar.dateComponents([.year, .month], from: date)
    self.init(year: parts.year!, month: parts.month!)
  }

  public var previous: Month { month == 1 ? Month(year: year - 1, month: 12) : Month(year: year, month: month - 1) }
  public var next: Month { month == 12 ? Month(year: year + 1, month: 1) : Month(year: year, month: month + 1) }

  public func start(calendar: Calendar = .current) -> Date {
    calendar.date(from: DateComponents(year: year, month: month, day: 1))!
  }

  public static func < (lhs: Month, rhs: Month) -> Bool { (lhs.year, lhs.month) < (rhs.year, rhs.month) }
}

public struct CategoryTotal: Hashable, Sendable {
  public let category: String
  public let value: Double
  public let count: Int

  public init(category: String, value: Double, count: Int) {
    self.category = category
    self.value = value
    self.count = count
  }
}

/// Transfers to one card nobody answered for yet: "Is Halyk Bank*0001 yours?".
public struct OwnQuestion: Hashable, Sendable {
  public let key: String
  /// The latest transfer's details, e.g. "На карту Halyk Bank*0001".
  public let details: String
  public let count: Int
  public let value: Double
}

public struct Day: Hashable, Sendable {
  public let start: Date
  public let payments: [Push]
  public var value: Double { Ledger.total(payments) }
}

/// Sums over parsed pushes. Every figure is in tenge (`value`); a foreign payment the bank printed no
/// tenge for counts 0 and still shows in lists.
public enum Ledger {
  /// Payments that count: hidden ones are left out unless asked for (the window's "Show hidden").
  public static func payments(_ pushes: [Push], includingHidden: Bool = false) -> [Push] {
    pushes.filter { $0.isPayment && (includingHidden || !$0.isHidden) }
  }

  /// Hidden payments never count, even when listed.
  /// Hidden payments and greyed rows (salary, own moves) never count, even when listed.
  public static func total(_ payments: [Push]) -> Double {
    payments.reduce(0) { $0 + ($1.isHidden || $1.kind != nil ? 0 : $1.value ?? 0) }
  }

  /// Rows listed greyed beside the payments: money in and own moves (never counted).
  public static func notSpending(_ pushes: [Push]) -> [Push] { pushes.filter { $0.isNotSpending && !$0.isHidden } }

  /// Cards to ask about, the most money first.
  public static func ownQuestions(_ pushes: [Push]) -> [OwnQuestion] {
    Dictionary(grouping: pushes.filter { $0.ownQuestion == true && $0.ownKey != nil && !$0.isHidden }, by: { $0.ownKey! })
      .map { key, transfers in
        let latest = newestFirst(transfers).first
        return OwnQuestion(key: key, details: latest?.merchant ?? key, count: transfers.count,
                           value: transfers.reduce(0) { $0 + ($1.value ?? 0) })
      }
      .sorted { ($0.value, $1.key) > ($1.value, $0.key) }
  }

  public static func inMonth(_ payments: [Push], _ month: Month, calendar: Calendar = .current) -> [Push] {
    payments.filter { $0.date.map { Month($0, calendar: calendar) == month } ?? false }
  }

  public static func onDay(_ payments: [Push], _ day: Date, calendar: Calendar = .current) -> [Push] {
    payments.filter { $0.date.map { calendar.isDate($0, inSameDayAs: day) } ?? false }
  }

  /// Largest first; ties by name so the order never flickers.
  public static func byCategory(_ payments: [Push]) -> [CategoryTotal] {
    Dictionary(grouping: payments, by: \.shownCategory)
      .map { CategoryTotal(category: $0.key, value: total($0.value), count: $0.value.count) }
      .sorted { ($0.value, $1.category) > ($1.value, $0.category) }
  }

  /// Newest day first, newest payment first inside a day.
  public static func byDay(_ payments: [Push], calendar: Calendar = .current) -> [Day] {
    let dated = payments.compactMap { push in push.date.map { (push, $0) } }
    return Dictionary(grouping: dated) { calendar.startOfDay(for: $0.1) }
      .map { Day(start: $0.key, payments: $0.value.sorted { $0.1 > $1.1 }.map(\.0)) }
      .sorted { $0.start > $1.start }
  }

  /// What reparse made of a captured push: counted or listed (a payment, a refund, a greyed row,
  /// folded into a statement row), hidden by a correction, or nothing (no parser for it, a
  /// repeat, a push the statement did not list).
  /// `ignored`: a rule knows it and it is no money (cashback, an order status); `unused`: no rule
  /// knows it, a repeat, or a push the statement did not list.
  /// What became of a captured notification. `seen`: no rule reads it, marked nothing to do.
  /// `repeated`: not among the payments at all (a repeat, or a push the statement replaced).
  public enum Use: String, Codable, Sendable { case used, ignored, unused, seen, hidden, repeated }

  /// By push id, from a reparse's result; an id missing here was not used.
  public static func uses(_ pushes: [Push]) -> [String: Use] {
    var out: [String: Use] = [:]
    for push in pushes {
      let use: Use = push.isHidden ? .hidden : push.kind == "ignore" ? .ignored
        : push.isPayment || push.kind != nil ? .used : push.seen == true ? .seen : .unused
      for id in [push.id].compactMap({ $0 }) + (push.aliases ?? []) { out[id] = use }
    }
    return out
  }

  /// A shop: payments grouped by what "every <shop>" would name (`recurring`).: what "every <shop>" would name (`recurring`).
  public struct Shop: Equatable, Sendable, Identifiable {
    public let key: String
    /// As the newest payment prints it.
    public let name: String
    public let count: Int
    public let total: Double
    public var id: String { key }

    public init(key: String, name: String, count: Int, total: Double) {
      self.key = key
      self.name = name
      self.count = count
      self.total = total
    }
  }

  /// The shops of `payments` (those with a `recurring` key; transfers and greyed rows have none),
  /// most spent first.
  public static func shops(_ payments: [Push]) -> [Shop] {
    Dictionary(grouping: payments.filter { $0.kind == nil && !($0.recurring ?? "").isEmpty }) { $0.recurring! }
      .map { key, list in
        Shop(key: key, name: newest(list)?.merchant ?? key, count: list.count, total: total(list))
      }
      .sorted { ($0.total, $0.key) > ($1.total, $1.key) }
  }

  /// Shops with payments that count and have no category, most spent first (Suggest Categories).
  /// A shop with only a refund this far (bought before the history, or the purchase given a
  /// category of its own) is one too, last: left out, it sat in Other with no way to sort it.
  /// A payment given Other on purpose (a shop nobody can sort, owner's friend 2026-12-09) is sorted:
  /// a correction changed its category to none.
  public static func uncategorized(_ pushes: [Push]) -> [Shop] {
    shops(payments(pushes).filter { ($0.category ?? "").isEmpty && !($0.edited ?? []).contains("category") })
  }

  /// Search over every month: shops whose name or key holds `text`, most spent first, and payments
  /// whose shop, title or category holds it (or whose amount is the number typed), newest first.
  /// One search, index made and dropped (the window keeps its index per read: `SearchIndex`).
  public static func search(_ pushes: [Push], _ text: String, limit: Int = 200) -> (shops: [Shop], payments: [Push]) {
    SearchIndex(pushes).search(text, limit: limit)
  }

  /// What was spent each month.
  public static func byMonth(_ payments: [Push], calendar: Calendar = .current) -> [Month: Double] {
    Dictionary(grouping: payments.filter { $0.date != nil }) { Month($0.date!, calendar: calendar) }.mapValues(total)
  }

  /// Every counted payment of a subscription (`recurring` = its key), newest first.
  public static func history(_ pushes: [Push], of key: String) -> [Push] {
    newestFirst(payments(pushes).filter { $0.recurring == key && $0.kind == nil })
  }

  /// The newest dated push (the first of the newest when several share its time), else the first.
  static func newest(_ pushes: [Push]) -> Push? {
    var best: (push: Push, date: Date)?
    for push in pushes {
      guard let date = push.date else { continue }
      if best == nil || date > best!.date { best = (push, date) }
    }
    return best?.push ?? pushes.first
  }

  /// Newest first; undated (unreadable) pushes last, in file order.
  public static func newestFirst(_ pushes: [Push]) -> [Push] {
    // Each date read once, and indices sorted, not the pushes (large values, slow to move).
    let dates = pushes.map(\.date)
    let dated = pushes.indices.filter { dates[$0] != nil }.sorted { dates[$0]! > dates[$1]! }
    return dated.map { pushes[$0] } + pushes.indices.filter { dates[$0] == nil }.map { pushes[$0] }
  }

  /// Months that have payments, newest first, always including `now`'s.
  public static func months(_ payments: [Push], now: Date = .now, calendar: Calendar = .current) -> [Month] {
    let months = Set(payments.compactMap { $0.date.map { Month($0, calendar: calendar) } } + [Month(now, calendar: calendar)])
    return months.sorted(by: >)
  }
}
