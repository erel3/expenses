import Foundation

/// The currency totals are shown in, chosen in Settings (a correction line, so every device shows
/// the same). The parser gives every amount in tenge (`kzt`, the banks it reads are Kazakh); with
/// another base the Reader converts, and `Push.value` is in that base.
public enum Currency {
  public static let tenge = "KZT"

  /// What the setting offers: the region's neighbours and the usual travel ones.
  public static let offered = ["KZT", "USD", "EUR", "RUB", "GBP", "CNY", "KRW", "TRY", "AED", "UZS", "KGS", "GEL", "AMD",
                               "AZN", "UAH", "PLN", "CHF", "JPY", "INR", "THB", "VND"]

  static let symbols = ["₸": "KZT", "$": "USD", "€": "EUR", "₽": "RUB", "£": "GBP", "¥": "CNY", "₩": "KRW", "₺": "TRY", "₴": "UAH"]

  /// "₸", "$", "USD" -> "KZT", "USD", "USD"; nil when it is no currency.
  public static func code(_ text: String?) -> String? {
    guard let text = text?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return nil }
    if let code = symbols[text] { return code }
    let upper = text.uppercased()
    return upper.count == 3 && upper.allSatisfy(\.isLetter) ? upper : nil
  }

  /// "₸" for KZT, "$" for USD; the code itself when it has no sign of its own here.
  public static func symbol(_ code: String) -> String {
    symbols.first { $0.value == code }?.key ?? code
  }
}

/// Exchange rates by month ("2026-11"): how much of each currency (lowercase code, as the source
/// gives it) one unit of the base buys, so an amount in that currency is divided by it. One rate per month: the owner's word (2026-11-25), the
/// rate of that day or week is close enough for what was spent.
public typealias MonthlyRates = [String: [String: Double]]

public enum Converter {
  /// What a payment is in `base`: the amount itself when charged in it, else its tenge at the
  /// month's rate, else its amount at the month's rate; nil when no rate is known. A month with no
  /// rate takes the nearest month that has one (the source starts in March 2024).
  static func value(_ push: Push, base: String, rates: MonthlyRates) -> Double? {
    guard let amount = push.amount else { return push.value }
    if Currency.code(push.currency) == base { return amount }
    guard let month = nearest(String(push.time.prefix(7)), in: rates) else { return nil }
    if let tenge = push.value, let rate = month[Currency.tenge.lowercased()], rate > 0 { return round(tenge / rate) }
    if let code = Currency.code(push.currency), let rate = month[code.lowercased()], rate > 0 { return round(amount / rate) }
    return nil
  }

  private static func round(_ value: Double) -> Double { (value * 100).rounded() / 100 }

  static func nearest(_ month: String, in rates: MonthlyRates) -> [String: Double]? {
    if let exact = rates[month] { return exact }
    return rates.min { distance($0.key, month) < distance($1.key, month) }?.value
  }

  private static func distance(_ one: String, _ other: String) -> Int {
    func index(_ month: String) -> Int {
      let parts = month.split(separator: "-").compactMap { Int($0) }
      return parts.count == 2 ? parts[0] * 12 + parts[1] : 0
    }
    return abs(index(one) - index(other))
  }

  /// Every payment's `value` (tenge, from the parser) in `base` instead.
  public static func convert(_ pushes: [Push], to base: String, rates: MonthlyRates) -> [Push] {
    guard base != Currency.tenge else { return pushes }
    return pushes.map { push in
      var push = push
      if push.amount != nil {
        push.tenge = push.value
        push.value = value(push, base: base, rates: rates)
      }
      return push
    }
  }

  public static func convert(_ subscriptions: [Subscription], to base: String, rates: MonthlyRates) -> [Subscription] {
    guard base != Currency.tenge else { return subscriptions }
    return subscriptions.map { subscription in
      var subscription = subscription
      let rate = nearest(String(subscription.last.prefix(7)), in: rates)?[Currency.tenge.lowercased()]
      // Charged in the base itself: its own price, as its payments show it ($7.99, not 7.83 $).
      let own = Currency.code(subscription.currency) == base ? subscription.amount : nil
      subscription.value = own ?? rate.flatMap { rate in subscription.value.map { round($0 / rate) } }
      subscription.previous = rate.flatMap { rate in subscription.previous.map { round($0 / rate) } }
      return subscription
    }
  }

  /// The months of statement payments in another currency (Freedom gives no tenge for them).
  public static func foreignStatementMonths(_ pushes: [Push]) -> Set<String> {
    Set(pushes.filter { $0.isStatement && $0.amount != nil && Currency.code($0.currency) != Currency.tenge }
      .map { String($0.time.prefix(7)) })
  }

  /// The months a list of payments needs rates for.
  public static func months(_ pushes: [Push]) -> Set<String> {
    Set(pushes.filter { $0.amount != nil }.map { String($0.time.prefix(7)) })
  }
}

/// Monthly rates from the free currency API (fawazahmed0 `currency-api`, on jsDelivr, mirrored on
/// Cloudflare Pages; owner's pick, 2026-12-07): no key, every currency, daily since March 2024.
/// Only a date and the base currency are asked: never a payment. A past month is fetched once and
/// kept (Caches); the current month again after a day.
public enum RateSource {
  /// The first day the source has.
  static let first = "2024-03"

  static func urls(base: String, day: String) -> [URL] {
    let code = base.lowercased()
    return [
      URL(string: "https://cdn.jsdelivr.net/npm/@fawazahmed0/currency-api@\(day)/v1/currencies/\(code).json"),
      URL(string: "https://\(day).currency-api.pages.dev/v1/currencies/\(code).json")
    ].compactMap { $0 }
  }

  struct Cache: Codable {
    var months: MonthlyRates = [:]
    /// When the current month's rates were fetched ("2026-12-07"): they move until it ends.
    var fetched: [String: String] = [:]
  }

  static func cacheURL(_ base: String) -> URL {
    FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
      .appending(path: "com.akim.expenses").appending(path: "rates-\(base.lowercased()).json")
  }

  /// The rates kept so far, no network.
  public static func cached(base: String) -> MonthlyRates {
    (try? Data(contentsOf: cacheURL(base))).flatMap { try? JSONDecoder().decode(Cache.self, from: $0) }?.months ?? [:]
  }

  /// The rates of `months` the source has, from the cache or the network; a month the network did
  /// not give is left out (Converter takes the nearest).
  public static func rates(base: String, months: Set<String>, now: Date = .now) async -> MonthlyRates {
    let url = cacheURL(base)
    var cache = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Cache.self, from: $0) } ?? Cache()
    let today = String(now.formatted(.iso8601.year().month().day().dateSeparator(.dash)).prefix(10))
    let thisMonth = String(today.prefix(7))
    var changed = false
    for month in months.filter({ $0 >= first }).sorted() {
      let current = month == thisMonth
      if cache.months[month] != nil, !current || cache.fetched[month] == today { continue }
      // Mid-month for a past month; yesterday's for the current one (today's may not be out yet).
      let day = current ? yesterday(today) : "\(month)-15"
      guard let rates = await fetch(base: base, day: day) else { continue }
      cache.months[month] = rates
      if current { cache.fetched[month] = today }
      changed = true
    }
    if changed {
      try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try? JSONEncoder().encode(cache).write(to: url, options: .atomic)
    }
    return cache.months
  }

  private static func yesterday(_ day: String) -> String {
    guard let date = try? Date(day + "T12:00:00Z", strategy: .iso8601) else { return day }
    return String(date.addingTimeInterval(-86_400).formatted(.iso8601.year().month().day().dateSeparator(.dash)).prefix(10))
  }

  private static func fetch(base: String, day: String) async -> [String: Double]? {
    for url in urls(base: base, day: day) {
      guard let (data, response) = try? await URLSession.shared.data(from: url),
            (response as? HTTPURLResponse)?.statusCode == 200,
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let rates = object[base.lowercased()] as? [String: Double] else { continue }
      return rates
    }
    return nil
  }
}
