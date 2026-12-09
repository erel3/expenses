import Foundation

/// Corrections the apps write (edits files, every device's together), applied in time order; the
/// last one wins per target. A payment's own category (set by hand, one payment) beats its
/// merchant's (owner 2026-12-09: "every payment of the shop" moves all but the ones moved one by
/// one), unless the merchant correction says `"all": true` and came after it (asked for: "the ones
/// set by hand too"). A merchant correction
/// covers every merchant that starts with it, up to a word's end ("GLOVO" covers "GLOVO GLOVO
/// ALSQ11URK", an order code each time; "SMALL" not "SMALLWORLD"); the longest that fits wins, so
/// "WOLT.COM" beats "WOLT".
final class Edits {
  struct Style {
    var name: String
    var symbol: String?
    var color: String?
  }

  var category: [String: String] = [:]
  var merchant = OrderedMap<String, String>()
  /// When each payment's own category and each merchant's were last set (ms), and which merchant
  /// corrections cover the payments set by hand too.
  private var categoryAt: [String: Double] = [:]
  private var merchantAt: [String: Double] = [:]
  /// The latest "every payment, the ones set one by one too" rule per merchant: a payment set
  /// before it went with its shop then, and goes with every later rule of the shop (a later plain
  /// rule does not hand it its old category back).
  private var merchantAllAt: [String: Double] = [:]
  /// Every rename (from, to) and delete (from, nil) of a category, in time order: also for the
  /// categories no correction gave (a typed payment's, the bank's "transfers"), which keep theirs.
  private var nameChanges: [(from: String, to: String?)] = []
  var amount: [String: Double] = [:]
  var hidden: [String: Bool] = [:]
  var seen: [String: Bool] = [:]
  /// When each deleted id was deleted (ms).
  var deleted: [String: Double] = [:]
  var own: Set<String> = []
  var notOwn: Set<String> = []
  var subscription: [String: Bool] = [:]
  var styles = OrderedMap<String, Style>()
  var order: [String]?
  var base = "KZT"

  /// New users start with these (renamed, restyled or deleted like any other). Symbols are SF
  /// Symbols, colours the apps' named palette.
  static let starters = [
    Style(name: "food", symbol: "fork.knife", color: "green"),
    Style(name: "transport", symbol: "car.fill", color: "blue"),
    Style(name: "subscriptions", symbol: "repeat", color: "purple")
  ]

  private var merchantLengths: [Int] = []
  private var merchantOrder: [String: Int] = [:]
  private var recurringMemo: [String: String] = [:]

  /// The corrections in `text` (every edits file's text joined).
  init(_ text: String) {
    for style in Self.starters { styles.set(style.name, style) }
    var lines: [[String: JSON]] = []
    for line in JS.split(text) where !JS.trim(String(line)).isEmpty {
      // A torn line mid-sync: the next read has it whole.
      if let object = JSON.parse(line)?.object, object["edit"].truthy { lines.append(object) }
    }
    // By the moment, not the text: the two apps may write times in different offsets.
    for line in JS.sorted(lines, by: { JSTime.at($0["time"]) }) { read(line) }
    let keys = merchant.keys
    merchantLengths = Array(Set(keys.map(JS.length))).sorted(by: >)
    for (index, key) in keys.enumerated() { merchantOrder[key] = index }
  }

  private func read(_ e: [String: JSON]) {
    let edit = e["edit"]?.string ?? ""
    let id = e["id"]
    let value = e["value"]
    if edit == "category", id.truthy {
      if let id = id?.string {
        category[id] = value.orEmpty
        categoryAt[id] = JSTime.at(e["time"])
      }
    } else if edit == "category", e["merchant"].truthy, value == .null {
      // A merchant rule with "value": null is taken away (the Categories screen).
      merchant.delete(e["merchant"].orEmpty.uppercased())
      merchantAllAt[e["merchant"].orEmpty.uppercased()] = nil
    } else if edit == "category", e["merchant"].truthy {
      let key = e["merchant"].orEmpty.uppercased()
      merchant.set(key, value.orEmpty)
      merchantAt[key] = JSTime.at(e["time"])
      if e["all"] == .bool(true) { merchantAllAt[key] = JSTime.at(e["time"]) }
    } else if edit == "category-style", e["name"].truthy {
      // The category list itself, in the same time order, so a rename or delete changes only the
      // corrections made before it (a category made again later under the old name is a new one).
      let name = e["name"].orEmpty
      var style = styles[name] ?? Style(name: name)
      style.name = name
      if e["symbol"].truthy { style.symbol = e["symbol"].orEmpty }
      if e["color"].truthy { style.color = e["color"].orEmpty }
      styles.set(name, style)
    } else if edit == "category-rename", e["name"].truthy, value.truthy, e["name"] != value {
      // A becomes B; into an existing B, a merge.
      let from = e["name"].orEmpty
      let to = value.orEmpty
      for (key, name) in category where name == from { category[key] = to }
      for (key, name) in merchant.entries where name == from { merchant.set(key, to) }
      let style = styles[from]
      styles.delete(from)
      if style != nil || styles.has(to) {
        let into = styles[to]
        styles.set(to, Style(name: to, symbol: into?.symbol ?? style?.symbol, color: into?.color ?? style?.color))
      }
      order = order?.map { $0 == from ? to : $0 }
      nameChanges.append((from, to))
    } else if edit == "category-delete", e["name"].truthy {
      // Gone; its payments fall back to their merchant's rule, or none.
      let name = e["name"].orEmpty
      category = category.filter { $0.value != name }
      for (key, value) in merchant.entries where value == name { merchant.delete(key) }
      styles.delete(name)
      nameChanges.append((name, nil))
    } else if edit == "category-order", let names = value?.array {
      order = names.map(\.text)
    } else if edit == "base-currency", value.template.utf8.count == 3, value.template.allSatisfy({ ("A"..."Z").contains($0) }) {
      // What the apps show totals in; every amount here stays in tenge (`kzt`), the apps convert.
      base = value.template
    } else if edit == "amount", id.truthy, value.numeric.isFinite {
      if let id = id?.string { amount[id] = value.numeric }
    } else if edit == "hide" || edit == "unhide", let id = truthy(id) {
      hidden[id] = edit == "hide"
    } else if edit == "seen" || edit == "unseen", let id = truthy(id) {
      // A notification no rule reads (an ad), looked at, nothing to do. Unlike hide it never
      // touches money: a rule made later still reads it and counts it.
      seen[id] = edit == "seen"
    } else if edit == "delete" || edit == "undelete", let id = truthy(id) {
      // Gone from every list and total on every device, for good (the line stays: the apps never
      // erase a deleted one, `Reader.purge`).
      deleted[id] = edit == "delete" ? JSTime.at(e["time"]) : nil
    } else if edit == "subscription", e["merchant"].truthy {
      // The owner's word on whether a merchant's charges are a subscription.
      subscription[e["merchant"].orEmpty] = value == .string("yes")
    } else if edit == "own" || edit == "not-own", value.truthy {
      // A transfer whose details hold this is to the owner's own card or account, so no spending.
      // "not-own" takes it back, and is the answer "not mine" to the apps' question.
      let key = value.orEmpty
      if edit == "own" {
        own.insert(key)
        notOwn.remove(key)
      } else {
        notOwn.insert(key)
        own.remove(key)
      }
    }
  }

  private func truthy(_ id: JSON?) -> String? {
    id.truthy ? id?.string : nil
  }

  // MARK: Applying

  /// What an own-account answer is about: the card's end a transfer names ("На карту Halyk
  /// Bank*0001" -> "*0001"). Only a card can be told apart: "На Kaspi Gold" may be anyone's.
  private static let card = JSRegex(#"\*\d{4}"#, fixed: ())
  /// A transfer that may be to the owner's own card: to a card, not to a person (owner,
  /// 2026-12-03: ask, and count it as spending until answered).
  private static let askOwn = JSRegex("^(?:На карту|To card|Картаға) ", fixed: ())

  func apply(_ entry: inout Entry) {
    // A row a push or a typed entry folded into answers to their ids too: a correction made on the
    // push before the statement came keeps working.
    let ids = [entry.id].compactMap { $0 } + (entry.aliases ?? [])
    func latest<Value>(_ map: [String: Value]) -> Value? {
      for id in ids { if let value = map[id] { return value } }
      return nil
    }
    if entry.transfer == true, let key = Self.card.match(entry.merchant ?? "")?[0] {
      entry.ownKey = key
      if own.contains(key) {
        entry.kind = "own"
      } else if Self.askOwn.test(entry.merchant ?? ""), !notOwn.contains(key) {
        entry.ownQuestion = true
      }
    }
    var changed: [String] = []
    if entry.amount != nil, (entry.kind ?? "").isEmpty, entry.transfer != true { entry.recurring = recurring(entry.merchant) }
    if entry.amount != nil {
      let own = ids.lazy.compactMap { id in self.category[id].map { (value: $0, at: self.categoryAt[id] ?? 0) } }.first
      let rule = merchantCategory(entry)
      let ruleWins = rule.map { rule in own.map { (rule.allAt ?? -.infinity) > $0.at } ?? true } ?? false
      let picked = ruleWins ? rule?.value : own?.value
      if own != nil, !ruleWins { entry.handCategory = true }
      if let picked, picked != entry.category {
        entry.category = picked == "other" ? "" : picked
        changed.append("category")
      } else if picked == nil, var name = entry.category, !name.isEmpty {
        // ponytail: every rename applies, also to payments typed later under the old name.
        for change in nameChanges where change.from == name { name = change.to ?? "" }
        entry.category = name
      }
      if let amount = latest(amount) {
        entry.kzt = amount
        changed.append("amount")
      }
    }
    if latest(hidden) == true { entry.hidden = true }
    if entry.amount == nil, (entry.kind ?? "").isEmpty, latest(seen) == true { entry.seen = true }
    if !changed.isEmpty { entry.edited = changed }
  }

  /// The category the longest merchant correction that fits gives: matched on the name as printed
  /// or as it recurs ("MBE KZ" for 'TOO "MBE KZ"'), up to a word's end.
  private func merchantCategory(_ entry: Entry) -> (value: String, at: Double, allAt: Double?)? {
    guard !merchantLengths.isEmpty else { return nil }
    let names = [(entry.merchant ?? "").uppercased(), entry.recurring ?? recurring(entry.merchant)].filter { !$0.isEmpty }
    var best: (length: Int, order: Int, key: String)?
    for name in names {
      let units = Array(name.utf16)
      for length in merchantLengths where length <= units.count {
        if let best, length < best.length { break }
        let key = JS.string(units[0..<length])
        guard let order = merchantOrder[key], merchant.has(key) else { continue }
        if length > 0, Self.isWord(units[length - 1]), length < units.count, Self.isWord(units[length]) { continue }
        if best == nil || length > best!.length || order < best!.order { best = (length, order, key) }
        break
      }
    }
    return best.flatMap { best in
      merchant[best.key].map { (value: $0, at: merchantAt[best.key] ?? 0, allAt: merchantAllAt[best.key]) }
    }
  }

  /// A letter or a digit (one UTF-16 unit; half a surrogate pair is neither).
  private static func isWord(_ unit: UInt16) -> Bool {
    guard let scalar = Unicode.Scalar(unit) else { return false }
    switch scalar.properties.generalCategory {
    case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
         .decimalNumber, .letterNumber, .otherNumber: return true
    default: return false
    }
  }

  private static let quotes = JSRegex(#"["«»]"#, "g", fixed: ())
  private static let invoice = JSRegex(#"[\s*]+(?=[A-Z0-9]*\d)[A-Z0-9]{6,}(?:[\s,].*)?$"#, fixed: ())
  private static let legalStart = JSRegex(#"^(?:ТОО|TOO|ИП|IP)\s+"#, fixed: ())
  private static let legalEnd = JSRegex(#"[\s,]+(?:AB|LLC|INC\.?|LTD\.?|LIMITED|B\.V\.?|GMBH)$"#, fixed: ())
  private static let spaces = JSRegex(#"\s+"#, "g", fixed: ())

  /// A merchant as its charges recur: upper case, no quotes, no invoice code (a last word of 6 or
  /// more letters and digits with a digit in it: "LinkedIn P0000000000", "STEAMGAMES.COM
  /// 4259522985"), no legal form ("Spotify AB" and "SPOTIFY", "ИП GOOD" and "IP GOOD" are one
  /// merchant), one space.
  static func recurringKey(_ merchant: String?) -> String {
    var key = quotes.replace((merchant ?? "").uppercased(), with: " ", all: true)
    key = invoice.replace(key, with: "")
    key = legalStart.replace(key, with: "")
    key = legalEnd.replace(key, with: "")
    return JS.trim(spaces.replace(key, with: " ", all: true))
  }

  func recurring(_ merchant: String?) -> String {
    let name = merchant ?? ""
    if let known = recurringMemo[name] { return known }
    let key = Self.recurringKey(name)
    recurringMemo[name] = key
    return key
  }

  // MARK: Categories

  /// Every category: the made ones (starters included, unless renamed or deleted), the ones
  /// corrections gave, in the owner's order (the rest after, as they came), then "other". Each
  /// with its look and the merchant rules that give it.
  var categories: [ExpenseCategory] {
    var names: [String] = []
    for name in styles.keys + JS.sorted(Array(category.values) + merchant.keys.compactMap { merchant[$0] })
    where !name.isEmpty && name != "other" && !names.contains(name) {
      names.append(name)
    }
    let order = order ?? []
    let at = { (name: String) in Double(order.firstIndex(of: name) ?? order.count) }
    let sorted = JS.sorted(names) { at($0) - at($1) }
    return (sorted + ["other"]).map { name in
      let style = styles[name]
      let rules = JS.sorted(merchant.entries.filter { $0.value == name }.map(\.key))
      return ExpenseCategory(name: name, symbol: style?.symbol, color: style?.color, merchants: rules.isEmpty ? nil : rules)
    }
  }
}

public extension Reparse {
  /// Every category in use, in the owner's order, then "other".
  static func categories(edits: String) -> [ExpenseCategory] { Edits(edits).categories }

  /// The currency the apps show totals in: the last base-currency correction, else tenge.
  static func baseCurrency(edits: String) -> String { Edits(edits).base }
}
