import Foundation

/// Every data file's lines -> the payments and notifications the apps list: repeats dropped,
/// statements folded in, corrections applied.
public enum Reparse {
  /// The automation sometimes runs twice for one push (2026-11-23: a Freedom debit and its
  /// cashback landed twice, a second apart, every field the same but `time`). A real second payment
  /// changes the balance the body prints, so the same app, title, subtitle and body within a minute
  /// is the same push.
  static let samePushMs: Double = 60000

  public struct Result: Sendable {
    /// Oldest first, unreadable lines last.
    public var entries: [Entry]
    /// What the statement merge did (folds, drops, edge keeps, replaced rows).
    public var report: [MergeNote]
    /// What delete corrections took out (Recently Deleted).
    public var deleted: [Entry]
    /// Every notification and typed entry as captured (`captured`), newest first.
    public var captured: [Entry]
  }

  /// A line of a data file with its place among them (what ownRows says about it).
  struct Line {
    let fields: [String: JSON]
    let index: Int
    /// Which file of its statement it came from: the same statement imported on two devices is two
    /// files of one name; the first read is the one shown (`ownRows`).
    var copy = 0
    subscript(key: String) -> JSON? { fields[key] }
    var app: String? { fields["app"]?.string }
    var isStatementRow: Bool { Entry.statementApps[fields["app"].template] != nil }
    var statement: String? { fields["statement"]?.string }
  }

  struct Lines {
    var lines: [Line] = []
    var unreadable: [Entry] = []
    var statements: [Header] = []
  }

  /// Every line of the data files: pushes and statement rows, statement headers, lines that are
  /// no JSON (kept as "unreadable line", never dropped or fatal). Probe lines (a hand run asking the
  /// write permission) and security codes a Don't save rule covers are no push.
  static func lines(_ text: String, rules: RuleSet) -> Lines {
    var out = Lines()
    var copies: [String: Int] = [:]
    for line in JS.split(text) {
      let line = String(line)
      if JS.trim(line).isEmpty { continue }
      guard let value = JSON.parse(line) else {
        var entry = Entry(time: "", app: "", title: "unreadable line", body: line)
        entry.error = "SyntaxError: not JSON"
        entry.id = Entry.pushID(time: "", app: "", title: "", body: line, seq: nil)
        out.unreadable.append(entry)
        continue
      }
      guard let fields = value.object, !fields["probe"].truthy else { continue }
      if fields["app"].truthy,
         !Rules.allowed(Note(app: fields["app"].orFalsy, title: fields["title"].orFalsy, body: fields["body"].orFalsy), rules) {
        continue
      }
      if fields["statement"].truthy, !fields["app"].truthy {
        // One name per period and language; the account tells a Kaspi from a Halyk one.
        let header = Header(fields)
        let key = "\(header.account)|\(header.name)"
        copies[key] = copies[key].map { $0 + 1 } ?? 0
        if copies[key] == 0 { out.statements.append(header) }
        continue
      }
      var read = Line(fields: fields, index: out.lines.count)
      if let name = read.statement, let copy = copies["\(rowAccount(read))|\(name)"] { read.copy = copy }
      out.lines.append(read)
    }
    return out
  }

  /// Every data file's text joined (JSON Lines), every edits file's, every rules file's -> every
  /// push and statement row, oldest first, read by the rules in force with the corrections applied.
  /// `rates`: monthly rates against the tenge ({"2026-03": {"usd": 0.00195}}), for Freedom statement
  /// payments in another currency.
  public static func reparse(_ text: String, edits editsText: String = "", rules rulesText: String = "",
                             rates: [String: [String: Double]] = [:], now: Date = Date()) -> Result {
    reparse(text, edits: Edits(editsText), rules: Rules.active(rulesText), rates: rates, now: now)
  }

  static func reparse(_ text: String, edits: Edits, rules: RuleSet, rates: [String: [String: Double]], now: Date) -> Result {
    var report: [MergeNote] = []
    // Every line first, then in time order: the files are read one after another, and the repeat
    // rule must meet each push after the earlier ones (2026-11-25: a manual entry vanished behind a
    // later identical one).
    let read = lines(text, rules: rules)
    // Every notification is read once, for the payments and for the captured list alike.
    let pushes = readPushes(read, rules: rules, deleted: edits.deleted, now: now)
    var sameRows: [Int: [String]] = [:]
    let rows = JS.sorted(ownRows(read.lines, read.statements, &report, &sameRows), by: { JSTime.at($0["time"]) })
    var seen: [String: Double] = [:]
    var ids: Set<String> = []
    var list: [Entry] = []
    for line in rows {
      let id = Entry.pushID(line.fields)
      // The same line twice (time included) is one push, wherever it sits.
      guard ids.insert(id).inserted else { continue }
      // Only a bank push can arrive twice: a typed entry is typed on purpose, and every statement
      // row is a payment (two identical coffees on one day carry the same noon time).
      if line.app != "Manual", !line.isStatementRow {
        let key = ["app", "title", "subtitle", "body"].map { Self.repeatKey(line[$0]) }.joined(separator: "\u{0}")
        let at = JSTime.at(line["time"])
        let before = seen[key]
        seen[key] = at
        if let before, at - before < samePushMs { continue }
      }
      var entry = pushes.byLine[line.index] ?? Entry.parse(line.fields, now: now, rules: rules)
      entry.id = id
      entry.aliases = sameRows[line.index]
      list.append(entry)
    }
    foreignInTenge(&list)
    var folded = mergeStatements(list, read.statements, &report)
    freedomTenge(&folded, read.statements, read.lines, rates: rates, now: now)
    halykTenge(&folded, rates: rates)
    var kept: [Entry] = []
    var deleted: [Entry] = []
    for var entry in folded {
      edits.apply(&entry)
      let at = ([entry.id].compactMap { $0 } + (entry.aliases ?? [])).lazy.compactMap { edits.deleted[$0] }.first
      if let at {
        entry.deletedAt = JSTime.isoString(at)
        deleted.append(entry)
      } else {
        kept.append(entry)
      }
    }
    // After the corrections: a Kaspi Gold top-up is the owner's own by their answer.
    halykOwnTransfers(&kept, own: edits.own, notOwn: edits.notOwn)
    return Result(entries: kept + read.unreadable, report: report, deleted: deleted, captured: pushes.captured)
  }

  /// Every push as captured (bank pushes and typed entries, the same line once; no statement rows),
  /// read, with the id `reparse` gives it, newest first: the Notifications list, each marked by
  /// whether `reparse` used it.
  public static func captured(_ text: String, rules rulesText: String = "", edits editsText: String = "", now: Date = Date()) -> [Entry] {
    captured(text, rules: Rules.active(rulesText), deleted: Edits(editsText).deleted, now: now)
  }

  static func captured(_ text: String, rules: RuleSet, deleted: [String: Double], now: Date) -> [Entry] {
    readPushes(lines(text, rules: rules), rules: rules, deleted: deleted, now: now).captured
  }

  /// Every notification and typed entry read (the same line once), by its place among the lines,
  /// and the captured list: the not deleted ones, newest first, unreadable lines last.
  static func readPushes(_ read: Lines, rules: RuleSet, deleted: [String: Double], now: Date) -> (byLine: [Int: Entry], captured: [Entry]) {
    var ids: Set<String> = []
    var byLine: [Int: Entry] = [:]
    var out: [Entry] = []
    for line in read.lines where !line.isStatementRow {
      let id = Entry.pushID(line.fields)
      guard ids.insert(id).inserted else { continue }
      var entry = Entry.parse(line.fields, now: now, rules: rules)
      entry.id = id
      byLine[line.index] = entry
      if deleted[id] == nil { out.append(entry) }
    }
    return (byLine, JS.sorted(out, by: { -$0.at }) + read.unreadable)
  }

  /// One data file of this install without the lines it may drop for good: a deleted line once the
  /// undo time (`keepMs`) is over, and a line a BUILT-IN Don't save rule covers (a security code
  /// captured before its rule). An own Don't save rule never purges: a mistaken one must not erase
  /// history. Every other line stays byte for byte, torn and unreadable ones too. `removed` 0
  /// means: leave the file alone.
  public static func purge(_ fileText: String, edits editsText: String, nowMs: Double, keepMs: Double) -> (text: String, removed: Int) {
    let deleted = Edits(editsText).deleted
    let codes = RuleSet(BuiltInRules.all.filter { $0.kind == "dont-save" })
    var kept: [String] = []
    var removed = 0
    for line in JS.split(fileText).map(String.init) where !JS.trim(line).isEmpty {
      if let fields = JSON.parse(line)?.object, fields["app"].truthy {
        let at = deleted[Entry.pushID(fields)]
        let code = !Rules.allowed(Note(app: fields["app"].orEmpty, title: fields["title"].orFalsy, body: fields["body"].orFalsy), codes)
        if code || (at.map { $0 <= nowMs - keepMs } ?? false) {
          removed += 1
          continue
        }
      }
      kept.append(line)
    }
    return (kept.isEmpty ? "" : kept.joined(separator: "\n") + "\n", removed)
  }

  /// What a rule would do to everything captured: the notifications it would read (the first 50,
  /// newest first, with what it reads from each), and the spending it would move, by month.
  public static func preview(_ rule: Rule, data text: String, edits editsText: String, rules rulesText: String, now: Date = Date()) -> RulePreview {
    RulePreviewer(data: text, edits: editsText, rules: rulesText, now: now).preview(rule)
  }

  /// Whether a notification may be written at all (Log Payment asks before writing).
  public static func shouldSave(_ fields: [String: JSON], rules rulesText: String) -> Bool {
    Rules.allowed(Note(app: fields["app"].orFalsy, title: fields["title"].orFalsy, body: fields["body"].orFalsy), Rules.active(rulesText))
  }

  /// One field of the repeat rule's key: values that print the same in JSON are the same.
  private static func repeatKey(_ value: JSON?) -> String {
    switch value {
    case .none, .some(.null): "n"
    case .some(.string(let text)): "s" + text
    case .some(let other): "j" + other.serialized
    }
  }

  // MARK: Statements

  private static let rowAmount = JSRegex(#"^\S+ ([-+]) ?([\d\s,.]+?) (\S+)"#, fixed: ())
  private static let anySpace = JSRegex(#"\s"#, "g", fixed: ())

  static func rowAccount(_ line: Line) -> String {
    line["account"].truthy ? line["account"].orEmpty : Entry.statementApps[line["app"].template] ?? "undefined"
  }

  /// A statement row's payment, in any language: account, day, place in the day, signed amount.
  static func rowKey(_ line: Line) -> String {
    let body = line["body"].template
    // A Halyk row's first line is all numbers and codes (tab separated), its words below it.
    let amount = rowAmount.match(body).map { ($0[1] ?? "") + anySpace.replace($0[2] ?? "", with: "", all: true) + ($0[3] ?? "") }
      ?? (JS.includes(body, "\t") ? String(body.split(separator: "\n", omittingEmptySubsequences: false)[0]) : body)
    return "\(rowAccount(line))|\(line["date"].template)|\(line["seq"].template)|\(amount)"
  }

  /// Every day takes its rows from ONE statement: the latest issued that covers it (issued the same
  /// day, the Russian copy before the Kazakh and English). Two statements overlap, and the bank may
  /// have changed a row between them: matching rows by id alone would count both versions. The
  /// same payment in another statement (another language, the same rows issued again) answers to
  /// the shown row's id (`sameRows`), so a correction made on either copy follows it; rows a later
  /// statement replaced and does not list the same are reported, never silent.
  static func ownRows(_ lines: [Line], _ statements: [Header], _ report: inout [MergeNote], _ sameRows: inout [Int: [String]]) -> [Line] {
    if statements.isEmpty { return lines }
    var owners: [String: String?] = [:]
    let languages: [String?] = ["en", "kz", nil]
    // How many rows each statement lists on a day: of the statements issued on a day (each lists
    // it so far), the one listing most of it shows it; a file imported before 2026-12-09 lists none.
    var listedOn: [String: Int] = [:]
    for line in lines where line.isStatementRow {
      if let name = line.statement { listedOn["\(rowAccount(line))|\(name)|\(line["date"].template)", default: 0] += 1 }
    }
    func owner(_ day: String?, _ account: String) -> String? {
      let key = "\(account)|\(day ?? "undefined")"
      if let known = owners[key] { return known }
      let rank = { (header: Header) in
        "\(header.issued ?? header.to ?? "undefined")|\(header.to ?? "undefined")|\(languages.firstIndex(of: header.language) ?? -1)"
      }
      // A statement listing the whole day; none: of those issued that day, the one listing most of it.
      func newest(_ lists: (Header) -> Bool, _ rank: (Header) -> String) -> Header? {
        var newest: Header?
        for header in statements where header.account == account && lists(header) {
          if newest == nil || JS.less(rank(newest!), rank(header)) { newest = header }
        }
        return newest
      }
      let most = { (header: Header) in String(format: "%09d|", listedOn["\(account)|\(header.name)|\(day ?? "undefined")"] ?? 0) + rank(header) }
      let newest = newest({ $0.covers(day) }, rank) ?? newest({ $0.lists(day) }, most)
      owners[key] = newest?.name
      return newest?.name
    }
    func mine(_ line: Line) -> Bool {
      guard line.isStatementRow, line["statement"].truthy else { return true }
      let own = owner(line["date"]?.string, rowAccount(line))
      return (own == nil || own == line.statement) && line.copy == 0
    }
    let kept = lines.filter(mine)
    let rowText = { (line: Line) in "\(line["date"].template)|\(line["seq"].template)|\(line["body"].template)" }
    let listed = Set(kept.filter(\.isStatementRow).map(rowText))
    var same: [String: Line] = [:]
    for line in kept where line.isStatementRow && line["statement"].truthy { same[rowKey(line)] = line }
    for line in lines where !mine(line) {
      if let shown = same[rowKey(line)] {
        let id = Entry.pushID(line.fields)
        if id != Entry.pushID(shown.fields) { sameRows[shown.index, default: []].append(id) }
        continue
      }
      if !listed.contains(rowText(line)) {
        report.append(MergeNote(event: "statement row replaced by a later statement", time: line["time"]?.string, app: line.app,
                                merchant: line["body"].template.replacingOccurrences(of: "\n", with: " "), value: nil, row: nil))
      }
    }
    return kept
  }

  private static let balance = JSRegex(#"Доступно:?\s*([\d\s]+(?:,\d+)?)\s*(?:₸|KZT)"#, fixed: ())

  /// A Freedom payment in another currency prints no tenge ("Покупка Aws emea", "-125,74 $"), but
  /// every Freedom push prints the balance after it: the balance before (the previous Freedom push,
  /// within a day) minus the one after is what it cost. An operation that sent no push (deposit
  /// interest) would spoil the difference, so it is trusted only within 3% of the rate the bank
  /// gave for that currency within a week (Kaspi prints "9,90 $ (4 554,59 ₸)"); otherwise the amount
  /// is converted at that rate. Neither known: no tenge.
  static func foreignInTenge(_ list: inout [Entry]) {
    // The rates the banks gave, per currency, in time order (the list is).
    var known: [String: [(at: Double, rate: Double)]] = [:]
    for entry in list {
      guard let currency = entry.currency, currency != "₸", let amount = entry.amount, amount != 0, !amount.isNaN,
            let kzt = entry.kzt, kzt != 0, !kzt.isNaN else { continue }
      known[currency, default: []].append((entry.at, abs(kzt / amount)))
    }
    // The nearest within a week; equally near: the earlier.
    func rate(_ entry: Entry) -> Double? {
      guard let rates = known[entry.currency ?? "₸"], !rates.isEmpty else { return nil }
      let at = entry.at
      var low = 0
      var high = rates.count
      while low < high {
        let middle = (low + high) / 2
        if rates[middle].at < at { low = middle + 1 } else { high = middle }
      }
      var best: Int?
      if low > 0 {
        var before = low - 1
        while before > 0, rates[before - 1].at == rates[before].at { before -= 1 }
        best = before
      }
      if low < rates.count, best.map({ rates[low].at - at < at - rates[$0].at }) ?? true { best = low }
      guard let best, abs(rates[best].at - at) <= 7 * JSTime.day else { return nil }
      return rates[best].rate
    }
    var before: (at: Double, value: Double)?
    for index in list.indices where list[index].app == "Freedom" {
      let entry = list[index]
      let after = balance.match(entry.body)?[1].map(Money.number)
      if let amount = entry.amount, amount != 0, !amount.isNaN, (entry.currency ?? "₸") != "₸", entry.currency != "", entry.kzt == nil,
         let known = rate(entry), known != 0, !known.isNaN {
        let spent = before.flatMap { before in after.flatMap { entry.at - before.at <= JSTime.day ? JS.round2(before.value - $0) : nil } }
        if let spent, JS.sign(spent) == JS.sign(amount), abs(abs(spent / amount) - known) <= 0.03 * known {
          list[index].kzt = spent
        } else {
          list[index].kzt = JS.round2(amount * known)
        }
      }
      if let after { before = (entry.at, after) }
    }
  }

  private static let currencyCodes = ["$": "usd", "€": "eur", "₽": "rub", "¥": "cny", "₺": "try", "£": "gbp"]

  /// A Freedom statement row in another currency has no tenge (owner, 2026-12-08: the push's,
  /// else the month's rate, scaled). The statement says what all of them cost in tenge per
  /// operation (`foreign`): the rows a push lent its tenge keep it, the rest share what is left,
  /// each by its amount at its month's rate (the nearest month's; by the amount alone with no
  /// rates), so the rows add up to the bank's figure. When another statement shows some of those
  /// days, the share is unknown: the rows left take the rate alone.
  static func freedomTenge(_ list: inout [Entry], _ statements: [Header], _ lines: [Line], rates: [String: [String: Double]], now: Date) {
    let headers = statements.filter { $0.foreign != nil }
    if headers.isEmpty { return }
    let months = JS.sorted(Array(rates.keys))
    let monthIndex = { (month: String) in JS.number(JS.slice(month, 0, 4)) * 12 + JS.number(JS.slice(month, 5, 7)) }
    let indices = months.map(monthIndex)
    // The month with rates nearest to `month`; equally near: the earlier.
    func nearestMonth(_ month: String) -> String? {
      if rates[month] != nil { return month }
      let target = monthIndex(month)
      var low = 0
      var high = indices.count
      while low < high {
        let middle = (low + high) / 2
        if indices[middle] < target { low = middle + 1 } else { high = middle }
      }
      let before = low > 0 ? low - 1 : nil
      let after = low < indices.count ? low : nil
      guard let pick = [before, after].compactMap({ $0 }).min(by: { abs(indices[$0] - target) < abs(indices[$1] - target) }) else {
        return nil
      }
      return months[pick]
    }
    // Each statement's rows in the list, and its lines, gathered once.
    var rowsOf: [String: [Int]] = [:]
    for index in list.indices where list[index].app == "Freedom statement" {
      if let name = list[index].statement { rowsOf[name, default: []].append(index) }
    }
    var linesOf: [String: [Line]] = [:]
    for line in lines where line.app == "Freedom statement" {
      if let name = line.statement { linesOf[name, default: []].append(line) }
    }
    func inTenge(_ entry: Entry) -> Double? {
      let month = JS.slice(entry.time, 0, 7)
      let nearest = nearestMonth(month)
      let code = entry.currency.flatMap { currencyCodes[$0] } ?? (entry.currency ?? "undefined").lowercased()
      guard let nearest, let rate = rates[nearest]?[code], rate > 0 else { return nil }
      return (entry.amount ?? .nan) / rate
    }
    for header in headers {
      guard let foreign = header.foreign else { continue }
      for (op, spentValue) in foreign {
        let spent = Optional(spentValue).numeric
        let foreignRow = { (entry: Entry) in
          entry.app == "Freedom statement" && entry.statement == header.name && entry.operation == op && entry.currency != "₸"
        }
        let rows = (rowsOf[header.name] ?? []).filter { foreignRow(list[$0]) && list[$0].amount != nil }
        let open = rows.filter { list[$0].kzt == nil }
        if open.isEmpty { continue }
        let listed = Set((linesOf[header.name] ?? []).map { Entry.parse($0.fields, now: now) }.filter(foreignRow).map(\.pushID))
        let estimates = open.map { inTenge(list[$0]) }
        if rows.count != listed.count {
          for (index, estimate) in zip(open, estimates) { if let estimate { list[index].kzt = JS.round2(estimate) } }
          continue
        }
        // The bank sums some operations unsigned (Σ|out| + Σ|in|: every Перевод, a Super Card's
        // Покупка): shared out by size, each row keeping its direction.
        let unsigned = op == "Перевод" || (op == "Покупка" && header.account == "freedom-super")
        let size = { (value: Double) in unsigned ? abs(value) : value }
        // The issue day's rows are in the bank's figure, not in the rows kept: their tenge out first.
        let issueDay = (header.foreignIssueDay?[op]?.array ?? []).map { row -> Double? in
          let object = row.object ?? [:]
          guard let month = nearestMonth(object["month"].orEmpty), let rate = rates[month]?[object["currency"].orEmpty.lowercased()],
                rate > 0 else { return nil }
          return object["amount"].numeric / rate
        }
        if issueDay.contains(where: { $0 == nil }) {
          for (index, estimate) in zip(open, estimates) { if let estimate { list[index].kzt = JS.round2(estimate) } }
          continue
        }
        let rest = spent - rows.reduce(0) { sum, index in sum + size(list[index].kzt ?? 0) } - issueDay.reduce(0) { $0 + size($1 ?? 0) }
        let weights = estimates.allSatisfy { $0 != nil } ? estimates.map { $0! } : open.map { list[$0].amount ?? .nan }
        if weights.contains(where: \.isNaN) { continue }
        let sameWay = unsigned || weights.allSatisfy { $0 >= 0 } || weights.allSatisfy { $0 <= 0 }
        if sameWay {
          let total = weights.reduce(0) { $0 + size($1) }
          if total == 0 { continue }
          // In whole tiyn, by the largest remainder: the shares add up to the bank's figure exactly,
          // and no row takes more than a tiyn of the rounding (deliberately not parse.js, where the
          // last row took all of it).
          for (index, (tiyn, weight)) in zip(open, zip(Self.apportion(JS.round(rest * 100), weights.map { size($0) / total }), weights)) {
            list[index].kzt = Double(tiyn) / 100 * (unsigned && weight < 0 ? -1 : 1)
          }
        } else {
          // Out and back (a payment and its refund) netted: each its estimate, the difference to the
          // bank's figure shared by size.
          let base = weights.map { JS.round($0 * 100) }
          let total = weights.reduce(0) { $0 + abs($1) }
          if total == 0 { continue }
          let shift = Self.apportion(JS.round(rest * 100) - base.reduce(0, +), weights.map { abs($0) / total })
          for (index, (tiyn, extra)) in zip(open, zip(base, shift)) { list[index].kzt = (tiyn + Double(extra)) / 100 }
        }
      }
    }
  }

  /// A Halyk row that moved another sub-account's money (dollars spent abroad) has no tenge on the
  /// statement: its amount at its month's rate (the nearest month's), else none (Reader fetches
  /// the month and reads again).
  static func halykTenge(_ list: inout [Entry], rates: [String: [String: Double]]) {
    let months = JS.sorted(Array(rates.keys))
    for index in list.indices where list[index].app == "Halyk statement" && list[index].kzt == nil {
      guard let amount = list[index].amount, let currency = list[index].currency else { continue }
      let code = currencyCodes[currency] ?? currency.lowercased()
      let month = JS.slice(list[index].time, 0, 7)
      // ponytail: the nearest month by a scan of every month, per row; a few rows abroad.
      let nearest = rates[month] != nil ? month : months.min { distance($0, month) < distance($1, month) }
      guard let nearest, let rate = rates[nearest]?[code], rate > 0 else { continue }
      list[index].kzt = JS.round2(amount / rate)
    }
    func distance(_ a: String, _ b: String) -> Double {
      abs((JS.number(JS.slice(a, 0, 4)) * 12 + JS.number(JS.slice(a, 5, 7))) - (JS.number(JS.slice(b, 0, 4)) * 12 + JS.number(JS.slice(b, 5, 7))))
    }
  }

  /// A Halyk "transfer to another card" names no card: when another account shows the same tenge
  /// coming in as the owner's own or as income within a day, it was the owner's own move (a salary
  /// sent on to Kaspi Gold: 8 of 9 in the owner's 2026 statement), not spending. Each money-in
  /// answers one transfer; the rest stay spending, as a transfer with no card named does.
  /// Each such transfer answers to "halyk:<its id>" like a card (`ownKey`): the owner's own / not
  /// own (the payment's menu) decides over the match.
  static func halykOwnTransfers(_ list: inout [Entry], own: Set<String>, notOwn: Set<String>) {
    let out = list.indices.filter { list[$0].app == "Halyk statement" && list[$0].transfer == true }
    if out.isEmpty { return }
    for index in out { list[index].ownKey = "halyk:" + (list[index].id ?? "") }
    var arrived: [Double: [Double]] = [:]
    // Money that came IN, on another bank: never an own move out (Kaspi Gold to its Deposit) or a
    // Halyk notification of money arriving at Halyk.
    for entry in list where !JS.startsWith(entry.app, "Halyk")
      && (entry.kind == "income" || (entry.kind == "own" && entry.operation == "Поступление со своего счета")) {
      if let kzt = entry.kzt { arrived[JS.round(abs(kzt) * 100), default: []].append(entry.at) }
    }
    for index in out {
      let answer = list[index].ownKey ?? ""
      if own.contains(answer) { list[index].kind = "own" }
      guard !own.contains(answer), !notOwn.contains(answer), let kzt = list[index].kzt else { continue }
      let key = JS.round(abs(kzt) * 100)
      // Statement rows are dated noon; a day either side, as the merge allows.
      guard let match = arrived[key]?.firstIndex(where: { abs($0 - list[index].at) <= 1.5 * JSTime.day }) else { continue }
      arrived[key]?.remove(at: match)
      list[index].kind = "own"
    }
  }

  /// `units` shared by `shares` (adding up to 1), each a whole unit: the floor of its exact share,
  /// then one more for the largest remainders (equal ones: the earlier) until all are given.
  static func apportion(_ units: Double, _ shares: [Double]) -> [Int] {
    let exact = shares.map { Double(units) * $0 }
    var given = exact.map { Int($0.rounded(.down)) }
    let left = Int(units) - given.reduce(0, +)
    let order = given.indices.sorted { (exact[$0] - Double(given[$0]), $1) > (exact[$1] - Double(given[$1]), $0) }
    for index in order.prefix(max(0, left)) { given[index] += 1 }
    return given
  }
}
