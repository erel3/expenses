// The parser's value types (Rule, Subscription, ExpenseCategory, MergeNote…) are the apps' too.
@_exported import ExpensesParser
import Foundation

/// One line of payments.json as expenses-capture's `reparseLines` returns it: the push as received
/// plus, for a payment, the parsed fields. Fields the app does not use are ignored when decoding.
public struct Push: Codable, Hashable, Sendable {
  public var time: String
  public var app: String
  public var title: String
  public var subtitle: String?
  public var body: String
  /// What the payment cost in `currency`: positive for a purchase, negative for a refund.
  public var amount: Double?
  public var currency: String?
  /// What it is in the base currency (Settings → Currency), what every total adds up. The parser
  /// gives tenge (`kzt`: the amount itself, the bank's conversion, or the balance difference);
  /// the Reader converts for another base. nil: not known (no conversion, no rate yet).
  public var value: Double?
  /// The parser's tenge when `value` is in another base (Fix Amount corrects tenge); nil: `value` is it.
  public var tenge: Double?
  public var merchant: String?
  /// "" when the parser has no category for the merchant.
  public var category: String?
  public var error: String?
  /// A hash of what was received (`Entry.pushID`): what corrections point at.
  public var id: String?
  /// Hidden by a correction: out of every total, listed only on request.
  public var hidden: Bool?
  /// A notification no rule reads, marked "seen, nothing to do" (an ad): off the not-handled count.
  public var seen: Bool?
  /// What corrections changed: "category", "amount".
  public var edited: [String]?
  /// No spending, listed greyed: "income" (salary, ATM cash-in, other banks), "own" (the Kaspi
  /// Deposit and own accounts, both ways). Money from a person is no kind: a payback, counted.
  public var kind: String?
  /// A statement row: the bank gives the day, not the time (unless a push was merged into it).
  public var dateOnly: Bool?
  /// What was merged into a statement row: "Kaspi.kz" (its push), "Manual".
  public var merged: [String]?
  /// A statement row's operation: "Покупка", "Перевод", "Разное", "Снятие"…
  public var operation: String?
  /// A transfer to someone: "My own account" applies to these.
  public var transfer: Bool?
  /// What an own-account answer for a transfer is about: "*0001", or the details without a card.
  public var ownKey: String?
  /// A transfer to a card nobody said is the owner's or not yet: asked in the window, counted meanwhile.
  public var ownQuestion: Bool?
  /// The merchant as its charges recur ("LINKEDIN", invoice numbers gone): what subscriptions group
  /// by and what a subscription correction names. Spending only.
  public var recurring: String?
  /// A statement row's folded pushes and typed entries, by their ids.
  public var aliases: [String]?
  /// When a delete correction took it out (Recently Deleted only).
  public var deletedAt: String?
  /// Its category was set for it alone and holds: a shop's category passes it by.
  public var handCategory: Bool?

  public init(time: String, app: String, title: String, subtitle: String? = nil, body: String,
              amount: Double? = nil, currency: String? = nil, value: Double? = nil,
              merchant: String? = nil, category: String? = nil, error: String? = nil,
              id: String? = nil, hidden: Bool? = nil, edited: [String]? = nil, kind: String? = nil,
              dateOnly: Bool? = nil) {
    self.time = time
    self.app = app
    self.title = title
    self.subtitle = subtitle
    self.body = body
    self.amount = amount
    self.currency = currency
    self.value = value
    self.merchant = merchant
    self.category = category
    self.error = error
    self.id = id
    self.hidden = hidden
    self.edited = edited
    self.kind = kind
    self.dateOnly = dateOnly
  }

  /// A row of a bank statement ("Kaspi statement", "Freedom statement").
  public var isStatement: Bool { app.hasSuffix(" statement") }
  public var isDateOnly: Bool { dateOnly == true }

  public var isHidden: Bool { hidden == true }
  public var isEdited: Bool { !(edited ?? []).isEmpty }

  /// A payment is a push a parser understood; everything else (ads, transfers, failed attempts,
  /// formats nobody has a parser for yet) is a raw push.
  public var isPayment: Bool { amount != nil && kind == nil }
  /// Listed greyed, never counted: salary, other banks, own accounts and the Kaspi Deposit.
  public var isNotSpending: Bool { amount != nil && kind != nil }
  /// Money that came in (salary, from the Deposit), shown with "+"; a move out to an own card is not.
  public var isMoneyIn: Bool { kind == "income" || (kind == "own" && operation == "Поступление со своего счета") }

  /// `time` carries the phone's offset ("2026-11-20T16:19:56+05:00"); nil for an unreadable line.
  /// A row with only a date (a statement's, written as noon +05:00) is noon of that date where the
  /// device is: west of UTC-7 the written moment fell on the day before (a row of the 1st counted
  /// in the month before).
  public var date: Date? { date(in: .current) }

  func date(in zone: TimeZone) -> Date? {
    guard let date = Push.parseTime(time) else { return nil }
    guard isDateOnly, time.hasSuffix("+05:00") else { return date }
    let atNoon = date.addingTimeInterval(5 * 3600)  // the date's noon in UTC
    return atNoon.addingTimeInterval(-Double(zone.secondsFromGMT(for: atNoon)))
  }

  /// The category to show and group by: the parser leaves unknown merchants with "".
  /// What a list row is known by: the id, which a correction never moves (the whole value would:
  /// a row whose category changed was taken out and put back, and the payment open from it closed).
  public var rowKey: String { id ?? "\(time)|\(app)|\(title)|\(body)" }

  public var shownCategory: String { (category ?? "").isEmpty ? "other" : category! }

  public static func parseTime(_ text: String) -> Date? {
    fastTime(text) ?? (try? Date(text, strategy: .iso8601))
  }

  /// "2026-12-07T13:58:00+05:00", the one shape the apps and the parser write, read with integer
  /// math: the ISO formatter is far slower, and the window reads 12 000 times per redraw.
  static func fastTime(_ text: String) -> Date? {
    let bytes = Array(text.utf8)
    guard bytes.count == 25, bytes[4] == 45, bytes[7] == 45, bytes[10] == 84, bytes[13] == 58, bytes[16] == 58,
          bytes[19] == 43 || bytes[19] == 45, bytes[22] == 58 else { return nil }
    func number(_ from: Int, _ count: Int) -> Int? {
      var value = 0
      for byte in bytes[from..<from + count] {
        guard byte >= 48, byte <= 57 else { return nil }
        value = value * 10 + Int(byte - 48)
      }
      return value
    }
    guard var year = number(0, 4), let month = number(5, 2), let day = number(8, 2), let hour = number(11, 2),
          let minute = number(14, 2), let second = number(17, 2), let offsetHours = number(20, 2),
          let offsetMinutes = number(23, 2), (1...12).contains(month), (1...31).contains(day) else { return nil }
    // Days since 1970-01-01 (Howard Hinnant's days_from_civil).
    year -= month <= 2 ? 1 : 0
    let era = (year >= 0 ? year : year - 399) / 400
    let yearOfEra = year - era * 400
    let dayOfYear = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
    let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
    let days = era * 146_097 + dayOfEra - 719_468
    let offset = (offsetHours * 3600 + offsetMinutes * 60) * (bytes[19] == 45 ? -1 : 1)
    return Date(timeIntervalSince1970: TimeInterval(days * 86_400 + hour * 3600 + minute * 60 + second - offset))
  }
}
