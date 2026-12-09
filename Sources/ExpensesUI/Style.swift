import ExpensesCore
import Foundation
import SwiftUI

/// Amounts as the banks print them: "12 345 ₸", grouped with spaces.
public enum Money {
  // ponytail: one process-wide value, written on the main thread before a redraw; an environment
  // value would need every caller (notifications too) to carry it.
  /// The base currency totals are in (Settings → Currency): set from each reading (`Feed.show`)
  /// and by the widget from its snapshot, before anything is drawn.
  nonisolated(unsafe) public static var code = Currency.tenge

  /// "This month: 245 000 ₸. Food 80 000 ₸, Transport 30 000 ₸, Shopping 25 000 ₸." or
  /// "Food this month: 80 000 ₸, 23 payments." What Siri says (Spending This Month).
  public static func spending(_ month: [Push], category: String?, base: String) -> String {
    if let category, !category.isEmpty {
      let name = category.lowercased()
      let mine = month.filter { $0.shownCategory == name }
      return "\(name.capitalized) this month: \(Money.text(Ledger.total(mine), code: base)), \(mine.count) payment\(mine.count == 1 ? "" : "s")."
    }
    let top = Ledger.byCategory(month).prefix(3).map { "\($0.category.capitalized) \(Money.text($0.value, code: base))" }
    return "This month: \(Money.text(Ledger.total(month), code: base))." + (top.isEmpty ? "" : " \(top.joined(separator: ", ")).")
  }

  /// What was typed as an amount: "1 500,5" or "1500.5" (spaces of any kind dropped, a comma as
  /// the decimal point); nil when it is no number ("inf", "nan" and the like too: JSON cannot
  /// hold them, and writing one stopped the app).
  public static func amount(_ text: String) -> Double? {
    Double(text.filter { !$0.isWhitespace }.replacingOccurrences(of: ",", with: ".")).flatMap { abs($0) < 1e13 ? $0 : nil }
  }

  /// An amount as it is typed back: whole, or with its tiyn ("1234,56").
  public static func typed(_ value: Double) -> String {
    let tiyn = (value * 100).rounded()
    if tiyn.truncatingRemainder(dividingBy: 100) == 0 { return String(Int(tiyn / 100)) }
    return String(format: "%.2f", tiyn / 100).replacingOccurrences(of: ".", with: ",")
  }

  /// Whole units (kopecks only add noise to a total), cents under 100 of a currency that has them
  /// worth counting: $4.50 is not $5. `code` nil: the base; "KZT" for amounts the parser gave in tenge.
  public static func text(_ value: Double, code: String? = nil) -> String {
    let code = code ?? Self.code
    let sign = value < 0 ? "−" : ""
    let symbol = Currency.symbol(code)
    if abs(value) < 100, !["KZT", "KRW", "JPY", "UZS", "VND", "KGS", "AMD"].contains(code) {
      let cents = Int((abs(value) * 100).rounded())
      return "\(sign)\(cents / 100),\(String(format: "%02d", cents % 100)) \(symbol)"
    }
    return "\(sign)\(grouped(abs(Int(value.rounded())))) \(symbol)"
  }

  /// The amount in the currency the bank charged, for a payment not in the base ("95,88 $").
  public static func original(_ push: Push) -> String? {
    guard let amount = push.amount, let currency = push.currency, Currency.code(currency) != code else { return nil }
    let cents = Int((abs(amount) * 100).rounded())
    let text = "\(grouped(cents / 100)),\(String(format: "%02d", cents % 100)) \(currency)"
    return amount < 0 ? "−" + text : text
  }

  /// Short, for the month grid: "1.9M", "450K", "900".
  public static func compact(_ value: Double) -> String {
    let magnitude = abs(value)
    if magnitude >= 1_000_000 { return String(format: "%.1fM", value / 1_000_000) }
    if magnitude >= 1_000 { return "\(Int((value / 1_000).rounded()))K" }
    return "\(Int(value.rounded()))"
  }

  static func grouped(_ value: Int) -> String {
    var digits = String(value)
    var parts: [String] = []
    while digits.count > 3 {
      parts.insert(String(digits.suffix(3)), at: 0)
      digits.removeLast(3)
    }
    parts.insert(digits, at: 0)
    return parts.joined(separator: " ")
  }
}

extension EnvironmentValues {
  /// Each category's look by name (`Feed.looks`, the widget's `Snapshot.categories`).
  @Entry public var categoryLooks: [String: ExpenseCategory] = [:]
}

/// Colour and glyph per category: its look from the categories list (the Categories screen), else
/// a stable colour from its name and a tag.
public struct CategoryStyle {
  public let color: Color
  public let symbol: String

  /// The colours a category can take, by the name its look stores.
  public static let palette: [(name: String, color: Color)] = [
    ("green", .green), ("blue", .blue), ("purple", .purple), ("orange", .orange), ("pink", .pink), ("red", .red),
    ("yellow", .yellow), ("teal", .teal), ("indigo", .indigo), ("brown", .brown), ("mint", .mint), ("cyan", .cyan), ("gray", .gray)
  ]

  /// The glyphs the Categories screen offers.
  public static let symbols = [
    "fork.knife", "cup.and.saucer.fill", "cart.fill", "basket.fill", "car.fill", "bus.fill", "airplane", "fuelpump.fill",
    "house.fill", "bolt.fill", "wifi", "phone.fill", "repeat", "tv.fill", "gamecontroller.fill", "music.note",
    "book.fill", "graduationcap.fill", "cross.case.fill", "pills.fill", "heart.fill", "pawprint.fill", "gift.fill",
    "tshirt.fill", "bag.fill", "scissors", "dumbbell.fill", "figure.child", "wrench.and.screwdriver.fill",
    "banknote.fill", "creditcard.fill", "building.columns.fill", "tag.fill"
  ]

  public init(_ category: String, look: ExpenseCategory? = nil) {
    switch category {
    case "other": self.init(color: .gray, symbol: "questionmark")
    case let merged where merged.hasPrefix("+"): self.init(color: .secondary, symbol: "ellipsis")
    default:
      let named = look?.color.flatMap { name in Self.palette.first { $0.name == name }?.color }
      let fallback = Self.palette[category.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xffff } % Self.palette.count].color
      self.init(color: named ?? fallback, symbol: look?.symbol ?? "tag.fill")
    }
  }

  private init(color: Color, symbol: String) {
    self.color = color
    self.symbol = symbol
  }
}

public enum Dates {
  public static func monthName(_ month: Month, calendar: Calendar = .current) -> String {
    let style = Date.FormatStyle(timeZone: calendar.timeZone).month(.wide).year()
    return month.start(calendar: calendar).formatted(style)
  }

  public static func shortMonth(_ month: Month, calendar: Calendar = .current) -> String {
    month.start(calendar: calendar).formatted(Date.FormatStyle(timeZone: calendar.timeZone).month(.wide))
  }

  public static func day(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
    if calendar.isDate(date, inSameDayAs: now) { return "Today" }
    if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
      return "Yesterday"
    }
    return date.formatted(Date.FormatStyle(timeZone: calendar.timeZone).weekday(.wide).day().month(.wide))
  }

  public static func time(_ date: Date, calendar: Calendar = .current) -> String {
    date.formatted(Date.FormatStyle(timeZone: calendar.timeZone).hour(.twoDigits(amPM: .omitted)).minute())
  }
}

struct CategoryIcon: View {
  let category: String
  var size: CGFloat = 26
  @Environment(\.categoryLooks) private var looks
  /// Grows with the text size, as far as half again (rows keep their shape at the largest sizes).
  @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1

  var body: some View {
    let style = CategoryStyle(category, look: looks[category])
    let side = size * min(scale, 1.5)
    Image(systemName: style.symbol)
      .font(.system(size: side * 0.45, weight: .semibold))
      .foregroundStyle(.white)
      .contentTransition(.symbolEffect(.replace))
      .frame(width: side, height: side)
      .background(Circle().fill(style.color.gradient))
      .animation(.snappy, value: category)
      .accessibilityElement()
      .accessibilityLabel(category.capitalized)
  }
}

/// A horizontal bar per category, longest = the largest category. More categories than `limit`:
/// the largest `limit - 1`, then one bar for the rest together ("+3 more"), so the widget never
/// grows with the number of categories and nothing spent drops out of sight.
struct CategoryBars: View {
  let totals: [CategoryTotal]
  var limit = 4
  @Environment(\.categoryLooks) private var looks

  static func fit(_ totals: [CategoryTotal], limit: Int) -> [CategoryTotal] {
    guard totals.count > limit, limit > 1 else { return totals }
    let kept = Array(totals.prefix(limit - 1))
    let rest = totals.dropFirst(limit - 1)
    return kept + [CategoryTotal(category: "+\(rest.count) more", value: rest.reduce(0) { $0 + $1.value },
                                 count: rest.reduce(0) { $0 + $1.count })]
  }

  var body: some View {
    let shown = Self.fit(totals, limit: limit)
    // The widest bar is the largest total shown: the "+N more" one can outweigh the first.
    let top = max(shown.map(\.value).max() ?? 1, 1)
    VStack(alignment: .leading, spacing: 6) {
      ForEach(shown, id: \.category) { total in
        VStack(alignment: .leading, spacing: 2) {
          HStack {
            Text(total.category.capitalized).font(.caption)
            Spacer(minLength: 4)
            Text(Money.text(total.value)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
          }
          GeometryReader { proxy in
            Capsule().fill(CategoryStyle(total.category, look: looks[total.category]).color.gradient)
              .frame(width: max(4, proxy.size.width * CGFloat(max(total.value, 0) / top)))
          }
          .frame(height: 5)
        }
      }
    }
  }
}
