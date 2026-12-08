import Foundation

/// What the screens look up instead of going over every push on each redraw, made once per read
/// off the main thread. At 20 years a redraw went over 250 000 pushes several times (month totals
/// 193 ms, the uncategorized shops 96 ms, the notifications 47 ms, a shop's history 36 ms on the
/// Mac); with this it reads a dictionary.
public struct Overview: Sendable {
  /// The calendar the months are in (the screens' own).
  public let calendar: Calendar
  /// Every dated push of a month: payments, hidden ones, greyed ones (the caller filters).
  public let months: [Month: [Push]]
  /// What was spent each month (months with payments only): the month picker.
  public let totals: [Month: Double]
  /// What was spent each month, per category (`shownCategory`).
  public let categoryMonths: [String: [Month: Double]]
  /// Payments that count (not hidden).
  public let paymentCount: Int
  /// Each shop's counted payments, newest first (`Ledger.history`), by `recurring` key.
  public let shops: [String: [Push]]
  public let ownQuestions: [OwnQuestion]
  /// `Ledger.uncategorized`: shops with payments and no category, most spent first.
  public let uncategorized: [Ledger.Shop]
  /// The captured notifications from banks (typed payments left out), newest first.
  public let notifications: [Push]
  /// The payment each notification made, by the notification's id (a payment keeps its
  /// notification's id, or lists it among its aliases when a statement row took it in).
  public let madeFrom: [String: Push]

  public init(pushes: [Push], captured: [Push], calendar: Calendar = .current) {
    self.calendar = calendar
    var months: [Month: [Push]] = [:]
    for push in pushes {
      guard let date = push.date else { continue }
      months[Month(date, calendar: calendar), default: []].append(push)
    }
    self.months = months
    totals = months.compactMapValues { list in
      let payments = Ledger.payments(list)
      return payments.isEmpty ? nil : Ledger.total(payments)
    }
    let payments = Ledger.payments(pushes)
    paymentCount = payments.count
    var byCategory: [String: [Push]] = [:]
    var byShop: [String: [Push]] = [:]
    for payment in payments {
      byCategory[payment.shownCategory, default: []].append(payment)
      if payment.kind == nil, let key = payment.recurring { byShop[key, default: []].append(payment) }
    }
    categoryMonths = byCategory.mapValues { Ledger.byMonth($0, calendar: calendar) }
    shops = byShop.mapValues(Ledger.newestFirst)
    ownQuestions = Ledger.ownQuestions(pushes)
    uncategorized = Ledger.uncategorized(pushes)
    notifications = captured.filter { $0.app != "Manual" }
    var madeFrom: [String: Push] = [:]
    for push in pushes where push.amount != nil {
      for id in [push.id].compactMap({ $0 }) + (push.aliases ?? []) where madeFrom[id] == nil { madeFrom[id] = push }
    }
    self.madeFrom = madeFrom
  }

  public init(_ reading: Reading, calendar: Calendar = .current) {
    self.init(pushes: reading.pushes, captured: reading.captured, calendar: calendar)
  }
}
