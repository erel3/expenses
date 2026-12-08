import Foundation

/// A made-up history of any length in the shapes the apps store (no real data): bank notifications
/// as the phone captures them, typed payments, Kaspi Gold statements as the import writes them,
/// and corrections. Deterministic for a seed, so a number measured on it means the same next time.
/// The 20-year default is the scale the apps are built for (architecture v2): 250 000 notes.
public struct History: Sendable {
  /// File name → content, as the iCloud container would hold them (today's layout).
  public var files: [String: String] = [:]
  public var notes = 0
  public var statementRows = 0
  public var edits = 0

  /// Every data file (notes, statements) joined, then every edits file: what the reader loads.
  public var data: String { joined { !$0.hasPrefix("edits-") } }
  public var editsText: String { joined { $0.hasPrefix("edits-") } }

  private func joined(_ picked: (String) -> Bool) -> String {
    files.filter { picked($0.key) }.sorted { $0.key < $1.key }.map(\.value).joined(separator: "\n")
  }

  /// One notification as captured, and what its Kaspi Gold statement row says after the sign.
  struct Note {
    var app: String
    var title: String
    var body: String
    var row: (signed: Int, rest: String)?
  }

  struct Month {
    let year: Int
    let month: Int
  }

  public init(years: Int = 20, notesPerMonth: Int = 1_040, statementYears: Int = 10, shops: Int = 3_000,
              edits editCount: Int = 5_000, endYear: Int = 2026, endMonth: Int = 12, seed: UInt64 = 1) {
    var random = SplitMix(seed)
    let names = (0..<shops).map(Self.shopName)
    let months = (0..<(years * 12)).map { index -> Month in
      let total = endYear * 12 + endMonth - 1 - (years * 12 - 1) + index
      return Month(year: total / 12, month: total % 12 + 1)
    }
    // Statement rows by day, in capture order.
    var rows: [String: [(time: String, row: (signed: Int, rest: String))]] = [:]
    for month in months {
      var lines: [String] = []
      for _ in 0..<notesPerMonth {
        let time = String(format: "%04d-%02d-%02dT%02d:%02d:%02d+05:00", month.year, month.month, 1 + random.below(28),
                          8 + random.below(15), random.below(60), random.below(60))
        // A few shops take most payments, as in real life.
        let shop = names[min(shops - 1, Int(pow(random.unit(), 3) * Double(shops)))]
        let note = Self.note(roll: random.below(100), shop: shop, tiyn: 20_000 + Int(pow(random.unit(), 2) * 4_000_000),
                             cents: 199 + random.below(20_000))
        if let row = note.row { rows[String(time.prefix(10)), default: []].append((time, row)) }
        lines.append(Self.json(["time": time, "app": note.app, "title": note.title, "subtitle": "", "body": note.body]))
        // The automation once ran twice for one push: a repeat within a minute, now and then.
        if random.below(200) == 0 { lines.append(lines[lines.count - 1]) }
      }
      notes += lines.count
      files[String(format: "iPhone-%04d-%02d-aaaaaa.json", month.year, month.month), default: ""] += lines.joined(separator: "\n") + "\n"
    }
    for month in months.suffix(statementYears * 12) { addStatement(month, rows: rows) }
    addEdits(editCount, months: months, shops: names, random: &random)
  }

  static func note(roll: Int, shop: String, tiyn: Int, cents: Int) -> Note {
    let debit = "\nДоступно 1 ₸\nСписано с Deposit Card **0000"
    switch roll {
    case 0..<55:
      return Note(app: "Kaspi.kz", title: "Kaspi Gold", body: "Покупка: \(money(tiyn)) ₸\n\(shop)\nДоступно: 1 ₸", row: (-tiyn, "₸ Покупка \(shop)"))
    case 55..<57:
      return Note(app: "Kaspi.kz", title: "Kaspi Gold", body: "Отмена покупки: \(money(tiyn / 3)) ₸\n\(shop)\nДоступно: 1 ₸",
                  row: (tiyn / 3, "₸ Покупка \(shop)"))
    case 57..<60:
      return Note(app: "Kaspi.kz", title: "Kaspi Gold", body: "Покупка: \(money(cents)) $ (\(money(cents * 500)) ₸)\n\(shop)\nДоступно: 1 ₸",
                  row: (-cents * 500, "₸ (- \(money(cents, decimals: true)) USD)\nПокупка \(shop)"))
    case 60..<75: return Note(app: "Freedom", title: "Списана сумма за заказ \(shop)", body: "-\(money(tiyn)) ₸" + debit)
    case 75..<77: return Note(app: "Freedom", title: "Перевод Пример П.", body: "-\(money(tiyn)) ₸" + debit)
    case 77..<80: return Note(app: "Freedom", title: "Кешбэк за покупку", body: "+\(money(tiyn / 100)) ₸\n\(shop)")
    case 80..<84:
      return Note(app: "Kaspi.kz", title: "Kaspi Gold", body: "Пополнение: \(money(tiyn * 3)) ₸\nПример П.\nДоступно: 1 ₸",
                  row: (tiyn * 3, "₸ Пополнение Пример П."))
    case 84..<86: return Note(app: "Manual", title: "Lunch \(shop)", body: "\(tiyn / 100)")
    case 86..<88: return Note(app: "Halyk", title: "Presale is live", body: "Tickets are on sale now.")
    default: return Note(app: "Kaspi.kz", title: "Kaspi Рестораны", body: "Ваш счет Кафе оплачен")
    }
  }

  /// A Kaspi Gold statement of days 1–28, issued on the 29th, as the import writes it.
  private mutating func addStatement(_ month: Month, rows: [String: [(time: String, row: (signed: Int, rest: String))]]) {
    let from = String(format: "%04d-%02d-01", month.year, month.month)
    let to = String(format: "%04d-%02d-28", month.year, month.month)
    let name = "\(from)_\(to)"
    var lines = [Self.json(["statement": "kaspi-gold", "from": from, "to": to, "issued": String(format: "%04d-%02d-29", month.year, month.month)])]
    for day in 1...28 {
      let date = String(format: "%04d-%02d-%02d", month.year, month.month, day)
      let short = String(format: "%02d.%02d.%02d", day, month.month, month.year % 100)
      for (seq, entry) in (rows[date] ?? []).sorted(by: { $0.time < $1.time }).enumerated() {
        let body = "\(short) \(entry.row.signed < 0 ? "-" : "+") \(Self.money(abs(entry.row.signed), decimals: true)) \(entry.row.rest)"
        lines.append(Self.json(["app": "Kaspi statement", "time": "\(date)T12:00:00+05:00", "date": date, "seq": seq + 1,
                                "body": body, "statement": name]))
      }
    }
    statementRows += lines.count - 1
    files["kaspi-\(name)-aaaaaa.json"] = lines.joined(separator: "\n") + "\n"
  }

  /// Categories for the shops, changed now and then over the years (last wins).
  private mutating func addEdits(_ count: Int, months: [Month], shops: [String], random: inout SplitMix) {
    let categories = ["food", "transport", "shopping", "subscriptions", "games", "health", "home"]
    let lines = (0..<count).map { index -> String in
      let month = months[index * months.count / max(count, 1)]
      return Self.json(["time": String(format: "%04d-%02d-15T12:00:00+05:00", month.year, month.month), "edit": "category",
                        "merchant": shops[min(shops.count - 1, Int(pow(random.unit(), 3) * Double(shops.count)))],
                        "value": categories[random.below(categories.count)]])
    }
    edits = lines.count
    files["edits-iPhone-aaaaaa.json"] = lines.joined(separator: "\n") + "\n"
  }

  static func shopName(_ index: Int) -> String {
    let first = ["MAGNUM", "SMALL", "GALMART", "ARBUZ", "WOLT", "GLOVO", "YANDEX", "KFC", "COFFEE", "SULPAK", "TECHNODOM", "MECHTA"]
    let second = ["ALMATY", "ASTANA", "MEGA", "DOSTYK", "CENTER", "EXPRESS", "MARKET", "PLUS"]
    return "\(first[index % first.count]) \(second[(index / first.count) % second.count]) \(index)"
  }

  /// "12 345,67" as the banks print tenge (space thousands, comma decimals; none when whole,
  /// unless `decimals`, as statements print).
  static func money(_ tiyn: Int, decimals: Bool = false) -> String {
    let grouped = String(tiyn / 100).reversed().enumerated().reduce(into: "") { out, pair in
      if pair.offset > 0, pair.offset % 3 == 0 { out.append(" ") }
      out.append(pair.element)
    }
    let text = String(grouped.reversed())
    return tiyn % 100 == 0 && !decimals ? text : text + String(format: ",%02d", tiyn % 100)
  }

  static func json(_ object: [String: Any]) -> String {
    let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
    return String(bytes: data, encoding: .utf8) ?? ""
  }
}

/// SplitMix64: small, fast, the same numbers for the same seed on every platform.
struct SplitMix {
  private var state: UInt64
  init(_ seed: UInt64) { state = seed }
  mutating func next() -> UInt64 {
    state &+= 0x9E37_79B9_7F4A_7C15
    var mixed = state
    mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
    mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
    return mixed ^ (mixed >> 31)
  }
  mutating func unit() -> Double { Double(next() >> 11) / Double(UInt64(1) << 53) }
  mutating func below(_ bound: Int) -> Int { Int(next() % UInt64(bound)) }
}
