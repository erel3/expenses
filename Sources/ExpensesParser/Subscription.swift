import Foundation

/// A merchant charged on a regular interval, as parse.js `subscriptions` finds it from the payments.
public struct Subscription: Codable, Hashable, Sendable, Identifiable {
  /// The merchant as its charges recur ("YANDEX.PLUS"): what a subscription correction names.
  public var key: String
  public var merchant: String?
  public var category: String?
  /// The latest charge in the base currency, and in the currency it was charged in.
  public var value: Double?
  public var amount: Double?
  public var currency: String?
  /// The charge before, when the price changed.
  public var previous: Double?
  /// Priced by use (AWS): no steady price.
  public var varies: Bool?
  public var bills: Int
  /// The latest charge's time, and the day the next is expected ("2026-12-10").
  public var last: String
  public var next: String
  /// The usual days between charges: about 30 monthly, 365 yearly.
  public var interval: Int
  /// The expected charge is over a week late.
  public var stopped: Bool?
  /// The owner said it is a subscription.
  public var confirmed: Bool?

  public init(key: String, merchant: String? = nil, category: String? = nil, value: Double? = nil, amount: Double? = nil,
              currency: String? = nil, previous: Double? = nil, varies: Bool? = nil, bills: Int, last: String,
              next: String, interval: Int, stopped: Bool? = nil, confirmed: Bool? = nil) {
    self.key = key
    self.merchant = merchant
    self.category = category
    self.value = value
    self.amount = amount
    self.currency = currency
    self.previous = previous
    self.varies = varies
    self.bills = bills
    self.last = last
    self.next = next
    self.interval = interval
    self.stopped = stopped
    self.confirmed = confirmed
  }

  public var id: String { key }

  public var isStopped: Bool { stopped == true }

  /// What it costs a month: a monthly charge as it is, a yearly 45 000 ₸ is 3 750 ₸.
  public var monthly: Double { (25...36).contains(interval) ? value ?? 0 : (value ?? 0) * 30.44 / Double(max(interval, 1)) }

  /// The next charge's day, noon in `calendar`'s zone.
  public func nextDate(calendar: Calendar = .current) -> Date? {
    let parts = next.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3 else { return nil }
    return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
  }
}
