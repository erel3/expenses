import ExpensesCore
@testable import ExpensesUI
import XCTest

final class SubscriptionAlertsTests: XCTestCase {
  static func sub(_ key: String, value: Double, previous: Double? = nil, next: String, varies: Bool? = nil,
                  stopped: Bool? = nil) -> Subscription {
    Subscription(key: key, merchant: key, value: value, previous: previous, varies: varies, bills: 5,
                 last: "2026-11-15T12:00:00+05:00", next: next, interval: 30, stopped: stopped)
  }

  func testFirstRunOnlyRemembers() {
    let result = SubscriptionAlerts.events([Self.sub("MUSIC", value: 2499, next: "2026-11-01")], seen: nil, today: "2026-12-07")
    XCTAssertEqual(result.alerts, [], "turning notifications on never floods, an overdue charge included")
    XCTAssertEqual(result.seen["MUSIC"]?.value, 2499)
  }

  func testNewSubscription() {
    let result = SubscriptionAlerts.events([Self.sub("MUSIC", value: 2499, next: "2026-12-15")], seen: [:], today: "2026-12-07")
    XCTAssertEqual(result.alerts.map(\.title), ["New subscription: MUSIC"])
    XCTAssertEqual(result.alerts.first?.body, "2 499 ₸ monthly, next 15 Dec")
  }

  func testPriceChangeOnlyWhenTheBillChanged() {
    let seen = ["MUSIC": SubscriptionAlerts.Seen(value: 1999)]
    let changed = SubscriptionAlerts.events([Self.sub("MUSIC", value: 2499, previous: 1999, next: "2026-12-15")], seen: seen, today: "2026-12-07")
    XCTAssertEqual(changed.alerts.map(\.body), ["Now 2 499 ₸, was 1 999 ₸"])
    let again = SubscriptionAlerts.events([Self.sub("MUSIC", value: 2499, previous: 1999, next: "2026-12-15")], seen: changed.seen, today: "2026-12-08")
    XCTAssertEqual(again.alerts, [], "told once")
    let rateMoved = SubscriptionAlerts.events([Self.sub("MUSIC", value: 2550, previous: 1999, next: "2026-12-15")], seen: again.seen,
                                              today: "2026-12-09")
    XCTAssertEqual(rateMoved.alerts, [], "the same change, its tenge moved with a rate: not told again")
    let gone = SubscriptionAlerts.events([], seen: rateMoved.seen, today: "2026-12-10")
    XCTAssertEqual(SubscriptionAlerts.events([Self.sub("MUSIC", value: 2550, previous: 1999, next: "2026-12-15")], seen: gone.seen,
                                             today: "2026-12-11").alerts, [], "out for a read and back: no news")
    let usage = SubscriptionAlerts.events([Self.sub("CLOUD", value: 60000, next: "2026-12-15", varies: true)],
                                          seen: ["CLOUD": .init(value: 50000)], today: "2026-12-07")
    XCTAssertEqual(usage.alerts, [], "priced by use: no price to change")
  }

  func testMissingChargeOncePerExpectedDay() {
    let late = Self.sub("MUSIC", value: 2499, next: "2026-12-03")
    XCTAssertEqual(SubscriptionAlerts.events([late], seen: ["MUSIC": .init(value: 2499)], today: "2026-12-06").alerts, [],
                   "3 days late is still on time")
    let told = SubscriptionAlerts.events([late], seen: ["MUSIC": .init(value: 2499)], today: "2026-12-07")
    XCTAssertEqual(told.alerts.map(\.title), ["MUSIC: no charge yet"])
    XCTAssertEqual(SubscriptionAlerts.events([late], seen: told.seen, today: "2026-12-08").alerts, [])
    let stopped = Self.sub("MUSIC", value: 2499, next: "2026-11-01", stopped: true)
    XCTAssertEqual(SubscriptionAlerts.events([stopped], seen: [:], today: "2026-12-07").alerts, [], "stopped ones stay quiet")
  }

  func testReminderTheDayBeforeAtTen() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Almaty")!
    let sub = Self.sub("MUSIC", value: 2499, next: "2026-12-01")
    XCTAssertEqual(SubscriptionAlerts.reminderDate(sub, calendar: calendar), DateComponents(year: 2026, month: 11, day: 30, hour: 10))
    XCTAssertEqual(SubscriptionAlerts.reminder(sub).title, "MUSIC tomorrow")
    XCTAssertEqual(SubscriptionAlerts.reminder(Self.sub("CLOUD", value: 57778, next: "2026-12-01", varies: true)).body,
                   "about 57 778 ₸, monthly")
  }

  func testMarkedByTheOwnerIsNoNews() {
    var sub = Self.sub("MUSIC", value: 2499, next: "2026-12-15")
    sub.confirmed = true
    XCTAssertEqual(SubscriptionAlerts.events([sub], seen: [:], today: "2026-12-07").alerts, [])
  }

  func testRemindersRebuiltFromTheList() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Almaty")!
    let now = Push.parseTime("2026-12-07T12:00:00+05:00")!
    let subs = [Self.sub("MUSIC", value: 2499, next: "2026-12-15"),
                Self.sub("TODAY", value: 990, next: "2026-12-08"),  // its 10:00 reminder was this morning
                Self.sub("GONE", value: 1, next: "2026-11-01", stopped: true)]
    XCTAssertEqual(Set(SubscriptionAlerts.reminders(subs, now: now, calendar: calendar).keys), ["renew:MUSIC"])
  }

  func testSettledNotificationsGo() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Almaty")!
    let now = Push.parseTime("2026-12-07T12:00:00+05:00")!
    // MUSIC charged (early): next moved to January. WAIT: its reminder fired, the charge is due
    // tomorrow. LATE: told it is late, still nothing. OLD: marked not a subscription.
    let subs = [Self.sub("MUSIC", value: 2499, next: "2027-01-06"), Self.sub("WAIT", value: 990, next: "2026-12-08"),
                Self.sub("LATE", value: 500, next: "2026-12-01")]
    let delivered = ["renew:MUSIC", "missing:MUSIC", "renew:WAIT", "missing:LATE", "renew:OLD", "price:MUSIC", "new:WAIT"]
    XCTAssertEqual(SubscriptionAlerts.outdated(delivered: delivered, subs, now: now, calendar: calendar),
                   ["renew:MUSIC", "missing:MUSIC", "renew:OLD"])
  }
}
