import Foundation

public extension Reparse {
  /// Subscriptions (owner, 2026-12-06): merchants charged on a regular interval (monthly, every two
  /// months, yearly), from the entries `reparse` gave (corrections applied). Charges under a tenth
  /// of the merchant's usual one are left out (a 69 ₸ fee beside 10 000 ₸ internet), and charges
  /// under 10 days apart are one bill (a retry, a split: the larger kept). A merchant counts when
  /// its last bills (up to 7) are at least 3, two thirds of their gaps within 20% of the usual gap
  /// (25 days or more), and the price steady: the bills at the latest price (within 3%) are 3 or
  /// more, or the ones before them were within 10% of each other (`previous`: the price changed).
  /// Neither steady nor wild but always on time over 4 bills: priced by use (AWS), `varies`. Foreign
  /// charges are compared in their own currency, so the exchange rate is no price change. The
  /// owner's "subscription" edits win both ways. Each: the latest price, the next charge expected,
  /// `stopped` when that is over a week past; stopped over a year ago: left out. Coming next first.
  static func subscriptions(_ entries: [Entry], edits editsText: String, now: Date = Date()) -> [Subscription] {
    let edits = Edits(editsText)
    // Each merchant's charges, merchants in the order they first came.
    var keys: [String] = []
    var groups: [String: [Entry]] = [:]
    for entry in entries {
      guard let key = entry.recurring, !key.isEmpty, entry.hidden != true, entry.settlement != true, entry.category != "cash",
            let kzt = entry.kzt, kzt > 0 else { continue }
      if groups[key] == nil { keys.append(key) }
      groups[key, default: []].append(entry)
    }
    let price = { (entry: Entry) in (entry.currency ?? "₸") != "₸" && !(entry.currency ?? "").isEmpty ? entry.amount ?? .nan : entry.kzt ?? .nan }
    let close = { (lhs: Double, rhs: Double, share: Double) in abs(lhs - rhs) <= share * max(abs(lhs), abs(rhs)) }
    let median = { (values: [Double]) in values.sorted()[values.count / 2] }
    let today = JS.slice(JSTime.localIso(now), 0, 10)
    var out: [Subscription] = []
    for key in keys {
      let charges = groups[key]!
      let said = edits.subscription[key]
      if said == false { continue }
      let usual = median(charges.map { $0.kzt! })
      var bills: [Entry] = []
      for charge in JS.sorted(charges.filter { $0.kzt! >= usual / 10 }, by: \.at) {
        if let previous = bills.last, charge.at - previous.at < 10 * JSTime.day {
          if charge.kzt! >= previous.kzt! { bills[bills.count - 1] = charge }
        } else {
          bills.append(charge)
        }
      }
      guard let last = bills.last else { continue }
      let recent = Array(bills.suffix(7))
      let gaps = zip(recent, recent.dropFirst()).map { ($1.at - $0.at) / JSTime.day }
      let gap = gaps.isEmpty ? 30 : median(gaps)
      let onTime = gaps.filter { close($0, gap, 0.2) }
      let regular = recent.count >= 3 && gap >= 25 && Double(onTime.count) >= (Double(gaps.count * 2) / 3).rounded(.up)
      var run = 0
      while run < recent.count, close(price(recent[recent.count - 1 - run]), price(last), 0.03) { run += 1 }
      let before = Array(recent.prefix(recent.count - run).suffix(3)).map(price)
      let steady = run >= 3 || (before.count >= 2 && before.allSatisfy { close($0, median(before), 0.1) })
      let usage = recent.count >= 4 && onTime.count == gaps.count
      if said != true, !(regular && (steady || usage)) { continue }
      // A monthly, quarterly or yearly bill comes on the same day of the month (10.11 -> 10.12).
      let months = [1, 2, 3, 6, 12].first { close(gap, Double($0) * 30.44, 0.15) }
      var next = months.map { JSTime.shiftMonth(last.day, $0) } ?? JSTime.shiftDay(last.day, Int(JS.round(gap)))
      // Billed on the 31st, charged on Feb 28 as the month ends: next is Mar 31, not Mar 28.
      let usualDay = recent.suffix(3).map { JS.number(JS.slice($0.day, 8, 10)) }.max() ?? 0
      if let months, usualDay > JS.number(JS.slice(last.day, 8, 10)), JS.slice(JSTime.shiftDay(last.day, 1), 8, 10) == "01" {
        let first = JSTime.shiftMonth(JS.slice(last.day, 0, 8) + "01", months)
        let lastDay = JS.number(JS.slice(JSTime.shiftDay(JSTime.shiftMonth(first, 1), -1), 8, 10))
        next = JS.slice(first, 0, 8) + String(format: "%02d", Int(min(usualDay, lastDay)))
      }
      if JS.less(JSTime.shiftDay(last.day, 365), today) { continue }
      let previous = run < recent.count && run <= 3 && steady ? recent[recent.count - 1 - run] : nil
      out.append(Subscription(
        key: key, merchant: last.merchant, category: last.category, value: last.kzt, amount: last.amount, currency: last.currency,
        previous: previous?.kzt, varies: !steady && recent.count >= 3 ? true : nil, bills: bills.count, last: last.time, next: next,
        interval: Int(JS.round(gap)), stopped: JS.less(JSTime.shiftDay(next, 7), today) ? true : nil, confirmed: said == true ? true : nil
      ))
    }
    return JS.sorted(out) { lhs, rhs in
      let stopped = Double(lhs.stopped == true ? 1 : 0) - Double(rhs.stopped == true ? 1 : 0)
      return stopped != 0 ? stopped : JS.less(lhs.next, rhs.next) ? -1 : JS.less(rhs.next, lhs.next) ? 1 : 0
    }
  }
}
