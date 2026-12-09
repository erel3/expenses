import Foundation

/// A captured line as the parser gives it back: what was received (time, app, title, subtitle,
/// body, and any other field the line carried, kept as is) plus, when something reads it, the
/// payment. `kzt` is the amount in tenge: the amount itself, the bank's conversion, or worked out
/// (balance difference, the month's rate); the apps convert it to the base currency.
public struct Entry: Hashable, Sendable {
  public var time: String
  public var app: String
  public var title: String
  public var body: String
  public var subtitle: JSON?
  /// Every other received field: a statement row's `date`, `seq`, `statement`.
  public var extra: [String: JSON] = [:]

  /// What the payment cost in `currency`: positive for a purchase, negative for a refund.
  public var amount: Double?
  public var currency: String?
  public var kzt: Double?
  public var merchant: String?
  /// "" when nothing gave one.
  public var category: String?
  public var error: String?
  /// A hash of what was received (`Entry.pushID`): what corrections point at.
  public var id: String?
  public var hidden: Bool?
  /// What corrections changed: "category", "amount".
  public var edited: [String]?
  /// Its category was set for this payment alone, and still holds: a shop's category passes it
  /// by. Read by the apps only, never written to a line.
  public var handCategory: Bool?
  /// Listed greyed, never counted: "income", "own"; "ignore" for a known notification that is no money.
  public var kind: String?
  /// A statement row: the bank gives the day, not the time (unless a push was folded into it).
  public var dateOnly: Bool?
  /// A statement row's operation, as the Russian statement names it: "Покупка", "Перевод"…
  public var operation: String?
  /// A transfer to someone.
  public var transfer: Bool?
  /// A foreign payment's final settlement ("Курсовая разница").
  public var settlement: Bool?
  /// A statement row's folded pushes and typed entries, by their ids.
  public var aliases: [String]?
  /// What was folded into a statement row: "Kaspi.kz", "Manual".
  public var merged: [String]?
  /// Money from a person: a refund of something paid together.
  public var payback: Bool?
  /// The card a transfer went to ("*0001"): what an own-account answer is about.
  public var ownKey: String?
  /// A transfer to a card nobody said is the owner's or not yet.
  public var ownQuestion: Bool?
  /// The merchant as its charges recur: what subscriptions group by.
  public var recurring: String?
  /// The card or account the money moved on ("kaspi-gold").
  public var account: String?
  /// A notification no rule reads, looked at: nothing to do.
  public var seen: Bool?
  /// When a delete correction took it out (Recently Deleted).
  public var deletedAt: String?

  public init(time: String, app: String, title: String, body: String) {
    self.time = time
    self.app = app
    self.title = title
    self.body = body
  }

  var note: Note { Note(app: app, title: title, body: body) }
  var statement: String? { extra["statement"]?.string }
  var isStatementRow: Bool { Entry.statementApps[app] != nil }
  /// The local day ("2026-11-23"): what statements and pushes are matched by.
  var day: String { JS.slice(time, 0, 10) }
  var at: Double { JSTime.at(time) }

  /// A statement's rows, by the app their lines carry, and the account they are of.
  static let statementApps = ["Kaspi statement": "kaspi-gold", "Freedom statement": "freedom-deposit", "Halyk statement": "halyk"]

  /// What the parser itself writes: dropped from a line read again, computed anew.
  static let derived: Set<String> = [
    "time", "amount", "kzt", "currency", "merchant", "category", "error", "id", "hidden", "edited", "kind", "dateOnly",
    "operation", "transfer", "settlement", "aliases", "merged", "payback", "ownKey", "ownQuestion", "recurring"
  ]

  /// A push's id: a hash of what was received, so it never changes and corrections can point at
  /// it. FNV-1a over the UTF-16 code units of "time|app|title|body[|seq]", twice with different
  /// seeds, 16 hex digits. `seq` (a statement row's place in its day) only when present.
  static func pushID(time: String, app: String, title: String, body: String, seq: JSON?) -> String {
    var text = time + "|" + app + "|" + title + "|" + body
    if let seq { text += "|" + Optional(seq).orEmpty }
    var first: UInt32 = 2_166_136_261
    var second: UInt32 = 0x811C_9DC5 ^ 0x5BD1_E995
    for unit in text.utf16 {
      first = (first ^ UInt32(unit)) &* 16_777_619
      second = (second ^ UInt32(unit)) &* 16_777_619
    }
    return hex(first) + hex(second)
  }

  private static func hex(_ value: UInt32) -> String {
    let text = String(value, radix: 16)
    return String(repeating: "0", count: 8 - text.count) + text
  }

  /// The id of a line as read (missing fields count as empty).
  static func pushID(_ line: [String: JSON]) -> String {
    pushID(time: line["time"].orEmpty, app: line["app"].orEmpty, title: line["title"].orEmpty, body: line["body"].orEmpty,
           seq: line["seq"])
  }

  var pushID: String { Entry.pushID(time: time, app: app, title: title, body: body, seq: extra["seq"]) }

  /// The fields as received, for reading the entry again.
  var received: [String: JSON] {
    var fields = extra
    fields["time"] = .string(time)
    fields["app"] = .string(app)
    fields["title"] = .string(title)
    fields["body"] = .string(body)
    if let subtitle { fields["subtitle"] = subtitle }
    if let account { fields["account"] = .string(account) }
    return fields
  }

  /// One line read: what the automation sent (time, app, title, subtitle, body, any other field
  /// kept as is), the parsed fields computed anew. A line without a time is stamped `now`.
  public static func parse(_ line: [String: JSON], now: Date = Date(), rules: RuleSet = .builtIn) -> Entry {
    var entry = Entry(time: line["time"].truthy ? line["time"].orEmpty : JSTime.localIso(now),
                      app: line["app"].orFalsy, title: line["title"].orFalsy, body: line["body"].orFalsy)
    for (key, value) in line where !derived.contains(key) {
      switch key {
      case "app", "title", "body": continue
      case "subtitle": entry.subtitle = value
      case "account" where value.string != nil: entry.account = value.string
      default: entry.extra[key] = value
      }
    }
    // Capturing every push matters more than reading it: a parser that fails on a format nobody
    // has seen yet must not cost the line, so it is kept with the error instead.
    do {
      let rule = entry.app == "Manual" || entry.isStatementRow ? nil : rules.rule(for: entry.note)
      let hit: Hit? = if let rule {
        try Rules.apply(rule, entry.note)
      } else {
        switch entry.app {
        case "Manual": manual(entry)
        case "Kaspi statement": Statements.kaspiRow(entry.body)
        case "Freedom statement": Statements.freedomRow(entry.body)
        case "Halyk statement": Statements.halykRow(entry.body)
        default: nil
        }
      }
      guard var hit else { return entry }
      // The account its money moved on: the rule's, or a statement row's.
      var account = rule != nil ? rule?.account : entry.isStatementRow ? (entry.account ?? statementApps[entry.app]) : nil
      // Freedom names the card ("Списано с Super Card **0000"): a Super Card is an account of its
      // own, so its notifications fold into its own statement, never a Deposit Card's.
      if account == "freedom-deposit", !entry.isStatementRow, JS.includes(entry.body, "Super Card") { account = "freedom-super" }
      if let account, !account.isEmpty, hit.amount != nil { hit.account = account }
      entry.apply(hit)
      // Money in, a move between own accounts: understood, listed greyed, never counted.
      if hit.amount == nil || !(hit.kind ?? "").isEmpty { return entry }
      entry.kzt = hit.kzt ?? (hit.currency == "₸" ? hit.amount : nil)
      // A parser's own category (a typed entry's pick, a statement's transfer); corrections add the rest.
      entry.category = (hit.category ?? "").isEmpty ? "" : hit.category
      return entry
    } catch {
      entry.error = "\(error)"
      return entry
    }
  }

  private mutating func apply(_ hit: Hit) {
    amount = hit.amount
    currency = hit.currency
    kzt = hit.kzt
    merchant = hit.merchant
    category = hit.category
    kind = hit.kind
    operation = hit.operation
    transfer = hit.transfer
    payback = hit.payback
    settlement = hit.settlement
    dateOnly = hit.dateOnly
    if let account = hit.account { self.account = account }
  }

  /// A payment typed in by hand (Add Expense, the Log Expense action): title = what it was,
  /// subtitle = the category picked, body = the amount in tenge ("1500", "1 500,5", "-1500" for a
  /// correction). The picked category wins over the merchant's correction; "other" means none.
  private static func manual(_ entry: Entry) -> Hit? {
    let body = entry.body.replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: "–", with: "-")
    let amount = Money.number(body)
    guard !JS.trim(entry.body).isEmpty, amount.isFinite else { return nil }
    let picked = entry.subtitle.truthy && entry.subtitle != .string("other") ? entry.subtitle.orEmpty : ""
    return Hit(amount: amount, currency: "₸", merchant: JS.trim(entry.title), category: picked.isEmpty ? nil : picked)
  }

  /// The entry as parse.js wrote it: JSON with its field names (`kzt`), absent fields left out.
  public var json: [String: JSON] {
    var out = extra
    out["time"] = .string(time)
    out["app"] = .string(app)
    out["title"] = .string(title)
    out["body"] = .string(body)
    out["subtitle"] = subtitle
    let numbers: [(String, Double?)] = [("amount", amount), ("kzt", kzt)]
    for (key, value) in numbers { if let value { out[key] = value.isFinite ? .number(value) : .null } }
    let strings: [(String, String?)] = [
      ("currency", currency), ("merchant", merchant), ("category", category), ("error", error), ("id", id), ("kind", kind),
      ("operation", operation), ("ownKey", ownKey), ("recurring", recurring), ("account", account), ("deletedAt", deletedAt)
    ]
    for (key, value) in strings { if let value { out[key] = .string(value) } }
    let flags: [(String, Bool?)] = [
      ("hidden", hidden), ("dateOnly", dateOnly), ("transfer", transfer), ("settlement", settlement), ("payback", payback),
      ("ownQuestion", ownQuestion), ("seen", seen)
    ]
    for (key, value) in flags { if let value { out[key] = .bool(value) } }
    let lists: [(String, [String]?)] = [("edited", edited), ("aliases", aliases), ("merged", merged)]
    for (key, value) in lists { if let value { out[key] = .array(value.map(JSON.string)) } }
    return out
  }
}

extension Entry {
  /// An entry as `json` wrote it (a stored or recorded one, read back).
  public init(json fields: [String: JSON]) {
    self.init(time: fields["time"].orEmpty, app: fields["app"].orEmpty, title: fields["title"].orEmpty, body: fields["body"].orEmpty)
    let known: Set<String> = Entry.derived.union(["app", "title", "body", "subtitle", "account", "seen", "deletedAt"])
    extra = fields.filter { !known.contains($0.key) }
    subtitle = fields["subtitle"]
    amount = fields["amount"].map { $0 == .null ? .nan : $0.numeric }
    kzt = fields["kzt"].map { $0 == .null ? .nan : $0.numeric }
    currency = fields["currency"]?.string
    merchant = fields["merchant"]?.string
    category = fields["category"]?.string
    error = fields["error"]?.string
    id = fields["id"]?.string
    kind = fields["kind"]?.string
    operation = fields["operation"]?.string
    ownKey = fields["ownKey"]?.string
    recurring = fields["recurring"]?.string
    account = fields["account"]?.string
    deletedAt = fields["deletedAt"]?.string
    let flag = { (key: String) -> Bool? in if case .bool(let value) = fields[key] { value } else { nil } }
    hidden = flag("hidden")
    dateOnly = flag("dateOnly")
    transfer = flag("transfer")
    settlement = flag("settlement")
    payback = flag("payback")
    ownQuestion = flag("ownQuestion")
    seen = flag("seen")
    let list = { (key: String) in fields[key]?.array?.compactMap(\.string) }
    edited = list("edited")
    aliases = list("aliases")
    merged = list("merged")
  }
}
