import Foundation

/// A notification as the rules see it.
public struct Note: Hashable, Sendable {
  public var app: String
  public var title: String
  public var body: String

  public init(app: String, title: String, body: String) {
    self.app = app
    self.title = title
    self.body = body
  }
}

/// What a rule, a typed entry or a statement row reads: the parsed fields of an `Entry`.
struct Hit {
  var amount: Double?
  var currency: String?
  var kzt: Double?
  var merchant: String?
  var category: String?
  var kind: String?
  var operation: String?
  var transfer: Bool?
  var payback: Bool?
  var settlement: Bool?
  var dateOnly: Bool?
  var account: String?
}

/// A rule's amount could not be read at all (an own rule's regex without an `amount` group): the
/// notification keeps the reason as its `error`, never lost.
struct RuleFailure: Error, CustomStringConvertible {
  let description: String
}

/// The rules in force (own ones first, then the built-ins), each with its app lowercased once.
public struct RuleSet: Sendable {
  struct Active: Sendable {
    let rule: Rule
    /// An own Ignore or Don't save: never takes a notification a built-in money rule matches.
    let guarded: Bool
    let app: String
  }

  let active: [Active]

  init(_ rules: [Rule], guarded: (Rule) -> Bool = { _ in false }) {
    active = rules.map { Active(rule: $0, guarded: guarded($0), app: $0.app.lowercased()) }
  }

  /// Rules as `active` gave them, each with whether it is guarded.
  init(_ pairs: [(rule: Rule, guarded: Bool)]) {
    active = pairs.map { Active(rule: $0.rule, guarded: $0.guarded, app: $0.rule.app.lowercased()) }
  }

  /// The rules in order, each with whether it is guarded.
  var rules: [(rule: Rule, guarded: Bool)] { active.map { ($0.rule, $0.guarded) } }

  /// The built-in rules alone, all on.
  public static let builtIn = RuleSet(BuiltInRules.all)

  /// The index of the rule that reads a notification: the first that matches.
  func ruleFor(_ note: Note) -> Int? {
    let text = Rules.NoteText(note)
    var money: Bool?
    for index in active.indices where Rules.matches(active[index].rule, appLowercased: active[index].app, text) {
      if active[index].guarded {
        if money == nil { money = Rules.isMoneyNote(note) }
        if money == true { continue }
      }
      return index
    }
    return nil
  }

  /// Whether a Don't save rule takes the notification (checked for every line read: most match
  /// no Don't save rule at all, and then nothing else needs to run).
  func dropped(_ note: Note) -> Bool {
    let text = Rules.NoteText(note)
    guard active.contains(where: { $0.rule.kind == "dont-save" && Rules.matches($0.rule, appLowercased: $0.app, text) }) else { return false }
    return ruleFor(note).map { active[$0].rule.kind == "dont-save" } ?? false
  }

  func rule(for note: Note) -> Rule? { ruleFor(note).map { active[$0].rule } }
}

/// Bank notifications are read by rules: data, not code, so a user can see them, switch one off
/// and teach their own from a real notification. The first matching rule wins; a notification no
/// rule matches is kept as received ("not used"), so a format nobody has seen yet is never hidden.
public enum Rules {
  static let moneyKinds: Set<String> = ["payment", "refund", "transfer", "money-in", "own"]
  static let kinds: Set<String> = moneyKinds.union(["ignore", "dont-save"])

  /// The banks with built-in rules, by the name their notifications carry.
  static let banks: [(app: String, name: String)] = [("Kaspi", "Kaspi.kz"), ("Freedom", "Freedom"), ("Halyk", "Halyk")]

  static let builtInMoney = BuiltInRules.all.filter { moneyKinds.contains($0.kind) }

  /// A person as banks print one: names, then an initial ("Пример П.", "Əсел Тестқызы Т.").
  static let person = JSRegex(#"^[\p{L}-]+(?: [\p{L}-]+)* \p{L}\.$"#, "u", fixed: ())
  private static let loneInitial = JSRegex(#"\s\p{L}$"#, "u", fixed: ())

  /// The number banks print: "3 080", "100 000,00", "-16 586" (spaces may be NBSP), then the currency,
  /// then maybe the bank's own tenge in brackets.
  static let amountPattern = #"([-−+]?)\s*(\d[\d\s]*(?:,\d+)?)\s*(\S+)(?:\s*\((\d[\d\s]*(?:,\d+)?)\s*₸\))?"#
  private static let amountAtStart = JSRegex(#"^\s*"# + amountPattern, fixed: ())
  private static let amounts = JSRegex(amountPattern, "g", fixed: ())
  private static let currencyWord = JSRegex("^(₸|\\$|€|₽|£|KZT|USD|EUR|RUB|GBP|тг|тенге)", "i", fixed: ())

  /// Regexes built from rule words, compiled once per process.
  private static let cache = RegexCache()

  // MARK: Matching

  /// Whether text meets a `when` part: every test given holds, a list meaning any of its words.
  /// A title or body as the tests read it, each form worked out once for every rule.
  final class Text {
    let text: String
    private(set) lazy var start = JS.trimStart(text)
    private(set) lazy var lines = JS.lines(text).map(JS.trim)
    init(_ text: String) { self.text = text }
  }

  /// A notification as the tests read it: its app lowercased, its title and body.
  struct NoteText {
    let app: String
    let title: Text
    let body: Text
    init(_ note: Note) {
      app = note.app.lowercased()
      title = Text(note.title)
      body = Text(note.body)
    }
  }

  static func meets(_ text: String, _ test: Rule.Test?) -> Bool { meets(Text(text), test) }

  static func meets(_ form: Text, _ test: Rule.Test?) -> Bool {
    guard let test else { return true }
    let text = form.text
    if let words = test.starts?.all {
      let start = form.start
      if !words.contains(where: { JS.startsWith(start, $0) }) { return false }
    }
    if let words = test.contains?.all, !words.contains(where: { JS.includes(text, $0) }) { return false }
    if let words = test.line?.all {
      let lines = form.lines
      if !words.contains(where: { word in lines.contains { JS.startsWith($0, word) } }) { return false }
    }
    // An empty "does not contain" is no test (the editor's empty field), not "contains nothing".
    if let words = test.without?.all.filter({ !$0.isEmpty }), words.contains(where: { JS.includes(text, $0) }) { return false }
    return true
  }

  static func matches(_ rule: Rule, _ note: Note) -> Bool {
    matches(rule, appLowercased: rule.app.lowercased(), NoteText(note))
  }

  static func matches(_ rule: Rule, appLowercased: String, _ note: NoteText) -> Bool {
    JS.includes(note.app, appLowercased) && meets(note.title, rule.when?.title) && meets(note.body, rule.when?.body)
  }

  static func isMoneyNote(_ note: Note) -> Bool {
    builtInMoney.contains { matches($0, note) }
  }

  // MARK: Reading

  struct Read {
    var sign = ""
    var value: Double
    var currency: String?
    var local: Double?
    var merchant: String?
  }

  static func readAmount(_ rule: Rule, _ note: Note) throws -> Read? {
    guard let spec = rule.amount else { throw RuleFailure(description: "the rule reads no amount") }
    if let pattern = spec.regex, !pattern.isEmpty {
      guard let compiled = cache.regex(pattern) else { throw RuleFailure(description: "the rule's regex does not compile") }
      guard let match = compiled.regex.match(note.body), !compiled.names.isEmpty else { return nil }
      guard let amount = match.named("amount") else { throw RuleFailure(description: "the rule's regex has no amount") }
      return Read(value: Money.number(amount), currency: match.named("currency"), merchant: match.named("merchant"))
    }
    let match: JSRegex.Match?
    if spec.start == true {
      match = amountAtStart.match(note.body)
    } else if let after = spec.after, !after.isEmpty {
      match = cache.regex(JS.escape(after) + #"\s*"# + amountPattern)?.regex.match(note.body)
    } else {
      throw RuleFailure(description: "the rule reads no amount")
    }
    guard let match else { return nil }
    let local = rule.local == "brackets" ? match[4].flatMap { $0.isEmpty ? nil : Money.number($0) } : nil
    return Read(sign: match[1] ?? "", value: Money.number(match[2] ?? ""), currency: match[3], local: local)
  }

  static func readMerchant(_ rule: Rule, _ note: Note, _ read: Read) -> String {
    if let merchant = read.merchant { return JS.trim(merchant) }
    let spec = rule.merchant
    if spec?.title == true { return JS.trim(note.title) }
    if let after = spec?.lineAfter, !after.isEmpty {
      // Deliberately not parse.js: a missing line reads nothing (parse.js read the first line).
      let lines = JS.lines(note.body)
      guard let at = lines.firstIndex(where: { JS.startsWith(JS.trim($0), after) }), at + 1 < lines.count else { return "" }
      return JS.trim(lines[at + 1])
    }
    for word in spec?.titleAfter?.all ?? [] {
      // (?:^|\s), not \b: word boundaries are ASCII only and never match before "за".
      let pattern = #"(?:^|\s)"# + word.split(separator: " ", omittingEmptySubsequences: false).map { JS.escape(String($0)) }
        .joined(separator: #"\s+"#) + #"\s+(.+)$"#
      if let match = cache.regex(pattern)?.regex.match(note.title), let rest = match[1] { return JS.trim(rest) }
    }
    return ""
  }

  /// What a matching rule reads from a notification, or nil (nothing to read).
  static func apply(_ rule: Rule, _ note: Note) throws -> Hit? {
    if rule.kind == "ignore" { return Hit(kind: "ignore") }
    guard let read = try readAmount(rule, note) else { return nil }
    let merchant = readMerchant(rule, note, read)
    let value = read.value
    switch rule.kind {
    case "money-in":
      // A sender ending in a lone initial gets its dot back ("Пример П..: note" read "Пример П").
      let from = loneInitial.test(merchant) ? merchant + "." : merchant
      return person.test(from)
        ? Hit(amount: -value, currency: read.currency, merchant: from, category: "transfers", payback: true)
        : Hit(amount: value, currency: read.currency, kzt: value, merchant: from, kind: "income")
    case "own":
      return Hit(amount: value, currency: read.currency, kzt: value, merchant: merchant, kind: "own",
                 operation: read.sign == "+" ? "Поступление со своего счета" : "Перевод на свой счет")
    case "refund", "payment", "transfer":
      let sign: Double = rule.kind == "refund" ? -1 : 1
      var hit = Hit(amount: sign * value, currency: read.currency, merchant: merchant)
      if let local = read.local { hit.kzt = sign * local }
      if rule.kind == "transfer" {
        hit.category = "transfers"
        hit.transfer = true
      }
      return hit
    default:
      return nil
    }
  }

  // MARK: The rules files

  /// What the rules files say: own rules (usable ones, in the order first added), the rules
  /// switched off by id, the banks switched off.
  struct Files {
    var own: [Rule] = []
    var off: Set<String> = []
    var banksOff: Set<String> = []
  }

  /// The rules files (rules-<device>-<id>.json), every device's together, oldest first; the last
  /// line per rule id wins:
  ///   {"time", "rule": {id, app, kind, …}}     an own rule, added or changed
  ///   {"time", "rule-off" | "rule-on": id}      a rule (own or built-in) switched
  ///   {"time", "rule-delete": id}               an own rule gone
  ///   {"time", "app-on" | "app-off": "Kaspi"}    a bank's rules switched together (a bank with no
  ///                                             line is on)
  /// An own rule that cannot work (no app or kind, a money kind without an amount, a regex that
  /// does not compile) is left out rather than breaking every read. `adding`: one more own rule,
  /// newest of all (a preview).
  static func files(_ text: String, adding extra: Rule? = nil) -> Files {
    var lines: [[String: JSON]] = []
    for line in JS.split(text) where !JS.trim(String(line)).isEmpty {
      // A torn line mid-sync: the next read has it whole.
      if let object = JSON.parse(line)?.object { lines.append(object) }
    }
    lines = JS.sorted(lines, by: { JSTime.at($0["time"]) })
    var own = OrderedMap<String, JSON>()
    var files = Files()
    for e in lines {
      if e["app-off"].truthy {
        files.banksOff.insert(e["app-off"].orEmpty)
      } else if e["app-on"].truthy {
        files.banksOff.remove(e["app-on"].orEmpty)
      } else if let rule = e["rule"], rule["id"].truthy {
        own.set(rule["id"].orEmpty, rule)
      } else if e["rule-delete"].truthy {
        own.delete(e["rule-delete"].orEmpty)
      } else if e["rule-off"].truthy {
        files.off.insert(e["rule-off"].orEmpty)
      } else if e["rule-on"].truthy {
        files.off.remove(e["rule-on"].orEmpty)
      }
    }
    var rules = own.entries.compactMap { decode($0.value) }
    if let extra {
      rules.removeAll { $0.id == extra.id }
      rules.append(extra)
    }
    let builtIn = Set(BuiltInRules.all.map(\.id))
    files.own = rules.filter { !builtIn.contains($0.id) && usable($0) }
    return files
  }

  static func decode(_ value: JSON) -> Rule? {
    guard let data = value.serialized.data(using: .utf8) else { return nil }
    return try? JSONDecoder().decode(Rule.self, from: data)
  }

  static func usable(_ rule: Rule) -> Bool {
    guard !rule.id.isEmpty, !rule.app.isEmpty, kinds.contains(rule.kind) else { return false }
    if moneyKinds.contains(rule.kind) {
      guard let amount = rule.amount, !(amount.after ?? "").isEmpty || amount.start == true || !(amount.regex ?? "").isEmpty else {
        return false
      }
    }
    // Don't save throws a notification away before it is written, for good: never for every
    // notification of an app, only for ones a title or body condition names.
    if rule.kind == "dont-save", rule.when?.title == nil, rule.when?.body == nil { return false }
    if let regex = rule.amount?.regex, !regex.isEmpty, cache.regex(regex) == nil { return false }
    return true
  }

  /// The group a rule belongs to: a bank with built-in rules when its app is that bank's ("Kaspi.kz"
  /// -> Kaspi), else its own app name (a bank the user taught: "Jusan").
  static func groupOf(_ rule: Rule) -> String {
    banks.first { JS.includes(rule.app.lowercased(), $0.app.lowercased()) }?.app ?? rule.app
  }

  /// The rules in force: own rules first (a user's rule beats a built-in one), then the built-ins,
  /// each unless switched off. Don't save works whatever its bank's switch: a code must never be
  /// saved. An own Ignore or Don't save is guarded: it never takes a notification a built-in money
  /// rule matches, switched on or off (owner 2026-12-07).
  public static func active(_ rulesText: String, adding extra: Rule? = nil) -> RuleSet {
    let files = files(rulesText, adding: extra)
    let own = files.own.filter { !files.off.contains($0.id) && ($0.kind == "dont-save" || !files.banksOff.contains(groupOf($0))) }
    let builtIn = BuiltInRules.all.filter { !files.off.contains($0.id) && ($0.kind == "dont-save" || !files.banksOff.contains($0.app)) }
    let ownIDs = Set(own.map(\.id))
    return RuleSet(own + builtIn) { ownIDs.contains($0.id) && !moneyKinds.contains($0.kind) }
  }

  /// Every rule, for the rules screen: own first, each with its switch and what it reads from its
  /// example.
  public static func list(_ rulesText: String) -> [Rule] {
    let files = files(rulesText)
    let all = files.own.map { ($0, false) } + BuiltInRules.all.map { ($0, true) }
    return all.map { rule, builtIn in
      var out = rule
      out.builtIn = builtIn
      out.enabled = !files.off.contains(rule.id)
      if files.banksOff.contains(groupOf(rule)) { out.bankOff = true }
      if let example = rule.example, let hit = try? apply(rule, Note(app: rule.app, title: example.title ?? "", body: example.body ?? "")) {
        out.reads = Rule.Reads(amount: hit.amount, currency: hit.currency, value: hit.kzt, merchant: hit.merchant, kind: hit.kind)
      }
      return out
    }
  }

  /// Every group with its switch and how many rules it has: the banks with built-in rules, then
  /// every other app the user made rules for. A switch covers a group's rules, built-in and own.
  public static func banks(_ rulesText: String) -> [Bank] {
    let files = files(rulesText)
    let ownOf = { (app: String) in files.own.filter { groupOf($0) == app }.count }
    let builtIn = banks.map { bank in
      Bank(app: bank.app, name: bank.name, on: !files.banksOff.contains(bank.app),
           rules: BuiltInRules.all.filter { $0.app == bank.app }.count + ownOf(bank.app))
    }
    var taught: [String] = []
    for rule in files.own {
      let app = groupOf(rule)
      if !taught.contains(app), !banks.contains(where: { $0.app == app }) { taught.append(app) }
    }
    return builtIn + taught.map { Bank(app: $0, name: $0, on: !files.banksOff.contains($0), rules: ownOf($0), builtIn: false) }
  }

  /// Whether a captured notification may be written at all: not when a Don't save rule takes it.
  public static func shouldSave(_ note: Note, rules rulesText: String) -> Bool {
    allowed(note, active(rulesText))
  }

  static func allowed(_ note: Note, _ rules: RuleSet) -> Bool {
    !rules.dropped(note)
  }

  // MARK: Teaching

  /// The amounts a notification holds, each with where it starts in the body, for the owner to
  /// pick one ("What is this?").
  public static func amounts(in note: Note) -> [NoteAmount] {
    amounts.matches(note.body).compactMap { match in
      guard let word = match[3], let currency = currencyWord.match(word)?[1] else { return nil }
      return NoteAmount(at: match.index, text: JS.trim(match[0] ?? ""), value: Money.number(match[2] ?? ""), currency: currency)
    }
  }

  /// The words before the first digit, trimmed: what stays the same from one notification of a
  /// kind to the next (amounts, balances, card digits and order numbers change).
  static func stem(_ text: String) -> String {
    JS.trim(String(text.prefix { !("0"..."9").contains($0) }))
  }

  /// Where the merchant is in a notification: its title, or a body line (counted from 0).
  public enum MerchantPlace: Hashable, Sendable {
    case title
    case line(Int)
  }

  /// A rule from one notification: `kind`, and for money which amount (its `at` from `amounts`)
  /// and where the merchant is. Tests come from the text before the amount (its line's start) and
  /// the title's stem; never digits, never the merchant itself. Nil when nothing stable is left to
  /// recognise the notification by.
  public static func suggest(_ note: Note, kind: String, id: String? = nil, amount at: Int? = nil, merchant place: MerchantPlace? = nil) -> Rule? {
    var rule = Rule(id: id.flatMap { $0.isEmpty ? nil : $0 } ?? "own-new", app: note.app, kind: kind)
    let lines = JS.lines(note.body)
    let title = stem(note.title)
    if !moneyKinds.contains(kind) {
      // Not money: the title as it starts (ads keep their title), else the body's first line. Never
      // a title payments share ("Kaspi Gold"): the rule would cover every notification under it.
      let shared = builtInMoney.contains { builtIn in
        builtIn.example.map { stem($0.title ?? "") == title } == true && JS.includes(note.app.lowercased(), builtIn.app.lowercased())
      }
      if JS.length(title) >= 3, !shared {
        rule.when = Rule.When(title: Rule.Test(starts: Rule.Words([title])))
      } else if let first = lines.first, JS.length(stem(first)) >= 3 {
        rule.when = Rule.When(body: Rule.Test(starts: Rule.Words([stem(first)])))
      } else {
        return nil
      }
      return rule
    }
    let found = amounts(in: note)
    guard let amount = found.first(where: { $0.at == at }) ?? found.first else { return nil }
    let units = Array(note.body.utf16)
    var lineStart = amount.at
    while lineStart > 0, units[lineStart - 1] != 0x0A { lineStart -= 1 }
    let before = JS.trim(signAtEnd.replace(JS.string(units[lineStart..<amount.at]), with: ""))
    if !before.isEmpty {
      rule.when = Rule.When(body: Rule.Test(line: Rule.Words([before])))
      rule.amount = Rule.Amount(after: before)
    } else {
      rule.amount = Rule.Amount(start: true)
      if lineStart != 0 { return nil } // an amount alone on a later line: nothing to find it by
    }
    if JS.length(title) >= 3 {
      rule.when = Rule.When(title: Rule.Test(starts: Rule.Words([title])), body: rule.when?.body)
    }
    if rule.when == nil { return nil }
    rule.local = "brackets"
    if case .line(let line) = place, line > 0, line - 1 < lines.count, !stem(lines[line - 1]).isEmpty {
      rule.merchant = Rule.Merchant(lineAfter: stem(lines[line - 1]))
    } else {
      rule.merchant = Rule.Merchant(title: true)
    }
    return rule
  }

  private static let signAtEnd = JSRegex(#"[-−+]\s*$"#, fixed: ())
}

/// Regexes built at run time (rule words, own rules' patterns), compiled once.
final class RegexCache: @unchecked Sendable {
  struct Compiled {
    let regex: JSRegex
    /// Its named groups: a regex without any reads nothing.
    let names: [String]
  }

  private let lock = NSLock()
  private var compiled: [String: Compiled?] = [:]
  private static let groupName = JSRegex(#"\(\?<([A-Za-z_][A-Za-z0-9_]*)>"#, "g", fixed: ())

  func regex(_ pattern: String) -> Compiled? {
    lock.lock()
    defer { lock.unlock() }
    if let found = compiled[pattern] { return found }
    let made = (try? JSRegex(pattern)).map { Compiled(regex: $0, names: Self.groupName.matches(pattern).compactMap { $0[1] }) }
    compiled[pattern] = made
    return made
  }
}

/// Numbers as banks print them.
enum Money {
  /// "3 080" or "100 000,00" (spaces may be NBSP / narrow NBSP) -> 3080, 100000 (parse.js
  /// `number`: every space out, the first comma a point).
  static func number(_ text: String) -> Double {
    var units = text.utf16.filter { !JS.isSpace($0) }
    if let comma = units.firstIndex(of: 0x2C) { units[comma] = 0x2E }
    return JS.number(JS.string(units))
  }
}
