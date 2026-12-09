import Foundation

extension Statements {
  /// What a statement's text starts with when it comes as pieces with their place (`layoutRows`).
  static let layout = "layout\n"

  /// A statement's text (every page) -> the lines of its file: a header {"statement": account,
  /// "from", "to", "issued", "language"?, "foreign"?} and one line per row {"app": "Kaspi statement"
  /// | "Freedom statement", "time" (the day, noon), "date", "seq", "body", "statement"}. `seq` is the
  /// row's place in its day counted from the day's oldest, so the same day read from two overlapping
  /// statements gets the same ids and two identical coffees stay two. The day the statement was
  /// issued on is partial: its rows are left out. Throws on anything else.
  public static func parse(_ text: String) throws -> [JSON] {
    if text.hasPrefix(layout) { return try JS.includes(text, "halykbank.kz") ? parseHalyk(text) : parseFreedom(text) }
    let all = text.components(separatedBy: "\n").map(JS.trim)
    let full = all.joined(separator: "\n")
    guard JS.includes(full, "Kaspi Gold") else { throw StatementError("not a Kaspi Gold statement") }
    guard let language = kaspiLanguages.first(where: { $0.period.test(full) }), let period = language.period.match(full) else {
      throw StatementError("no statement period found")
    }
    let iso = { (d: Int, m: Int, y: Int) in "20\(period[y] ?? "")-\(period[m] ?? "")-\(period[d] ?? "")" }
    let from = iso(1, 2, 3)
    let to = iso(4, 5, 6)
    var issued = to
    if let found = language.issued.match(full) {
      let (day, month, year) = language.monthFirst ? (found[2], found[1], found[3]) : (found[1], found[2], found[3])
      if let month, let index = language.months.firstIndex(of: month), let day, let year {
        issued = "\(year)-\(String(format: "%02d", index + 1))-\(day.count < 2 ? "0" + day : day)"
      }
    }
    guard let start = all.firstIndex(where: { JS.startsWith($0, language.header) }) else {
      throw StatementError("no operations table found")
    }
    var rows: [[String]] = []
    for line in all[(start + 1)...] {
      if language.end.contains(where: { JS.startsWith(line, $0) }) { break }
      if line.isEmpty || language.skip.contains(where: { JS.includes(line, $0) }) || JS.startsWith(line, language.header) { continue }
      if rowStart.test(line) {
        rows.append([line])
      } else if !rows.isEmpty {
        rows[rows.count - 1].append(line)
      }
    }
    try checkSummary(full, rows, language)
    // A Kazakh or English copy is its own statement (file, name): it never replaces the Russian one
    // of the same period, and ownRows shows one of them per day.
    var header: [String: JSON] = ["statement": .string("kaspi-gold"), "from": .string(from), "to": .string(to), "issued": .string(issued)]
    if let code = language.code { header["language"] = .string(code) }
    let name = Header.name(from: from, to: to, language: language.code)
    var days = OrderedMap<String, [String]>()
    for row in rows {
      let parts = JS.slice(row[0], 0, 8).components(separatedBy: ".")
      guard parts.count == 3 else { continue }
      let date = "20\(parts[2])-\(parts[1])-\(parts[0])"
      days.set(date, (days[date] ?? []) + [row.joined(separator: "\n")])
    }
    return [.object(header)] + rowLines(days, app: "Kaspi statement", issued: issued, name: name)
  }

  /// The lines of a statement's rows, a day at a time: it lists a day newest first, `seq` counts
  /// from its oldest.
  /// `account`: only for an account its app does not already name (a Freedom Super Card).
  private static func rowLines(_ days: OrderedMap<String, [String]>, app: String, issued: String, name: String,
                               account: String? = nil) -> [JSON] {
    days.entries.filter { $0.key != issued }.flatMap { date, bodies in
      bodies.reversed().enumerated().map { index, body in
        var row: [String: JSON] = [
          "app": .string(app), "time": .string("\(date)T12:00:00+05:00"), "date": .string(date), "seq": .number(Double(index + 1)),
          "body": .string(body), "statement": .string(name)
        ]
        if let account { row["account"] = .string(account) }
        return JSON.object(row)
      }
    }
  }

  private static let rowStart = JSRegex(#"^\d\d\.\d\d\.\d\d [-+] "#, fixed: ())
  private static let summaryRow = JSRegex(
    #"^\d\d\.\d\d\.\d\d ([-+]) ([\d\s]+,\d\d) ₸\s*(?:\([-+] [\d\s]+,\d\d [A-Z]{3}\)\s*)?([\s\S]*)$"#, fixed: ()
  )

  /// The statement's own summary ("Покупки - 1 181 493,61 ₸", one line per kind of operation)
  /// against the rows read: every kind must add up to the tiyn, the issue day included, or the
  /// import is refused (a page read wrong, a row split in two, an operation nobody reads).
  static func checkSummary(_ full: String, _ rows: [[String]], _ language: KaspiLanguage) throws {
    let cents = { (text: String) in JS.round(abs(Money.number(text)) * 100) }
    let labels = JS.sorted(language.summary.map(\.0)) { Double(JS.length($1) - JS.length($0)) }
    let summaryLine = try JSRegex("^(" + labels.map(JS.escape).joined(separator: "|") + #") [-+] ([\d\s]+,\d\d) ₸"#, "gm")
    let opOf = Dictionary(language.summary, uniquingKeysWith: { first, _ in first })
    var said = OrderedMap<String, Double>()
    for match in summaryLine.matches(full) {
      guard let label = match[1], let op = opOf[label], !said.has(op) else { continue }
      said.set(op, cents(match[2] ?? ""))
    }
    guard said.has("Покупка") else { throw StatementError("no summary of operations found") }
    var sums = OrderedMap<String, Double>()
    for row in rows {
      guard let match = summaryRow.match(row.joined(separator: "\n")), let found = kaspiOp(match[3] ?? "") else {
        throw StatementError("a row nobody reads: \(row[0])")
      }
      let value = (match[1] == "-" ? -1 : 1) * JS.round(Money.number(match[2] ?? "") * 100)
      sums.set(found.op, (sums[found.op] ?? 0) + value)
    }
    var ops = said.keys
    for op in sums.keys where !ops.contains(op) { ops.append(op) }
    for op in ops {
      let read = abs(sums[op] ?? 0)
      let bank = said[op] ?? 0
      if read != bank {
        throw StatementError("\(op): the rows add up to \(JS.fixed2(read / 100)) ₸, the statement says \(JS.fixed2(bank / 100)) ₸")
      }
    }
  }

  // MARK: Freedom

  struct Piece {
    var page: Double
    var y: Double
    var x: Double
    var text: String
  }

  struct LayoutRow {
    var y: Double
    var head: String
    var details: [(y: Double, text: String)]
  }

  private static let layoutRowStart = JSRegex(#"^\d\d\.\d\d\.\d{4}(?: [-+]|$)"#, fixed: ())

  /// The text of a PDF whose rows PDFKit's plain text interleaves (Freedom: a row's details wrap
  /// around it in their own column, and rows meet at a page break) comes as its pieces with their
  /// place: "layout", then one "page\ty\tx\ttext" line per piece (StatementImport). A row starts
  /// with its date in the first column; the details column's pieces (x ≈ 384) belong to the row
  /// whose block they sit in (a row's details are centred on it, ~12.7 pt apart; rows are ≥ 22 pt
  /// apart). Details left at the bottom of a page go to the next page's first row, details at the
  /// top of a page with no row to the previous page's last one.
  static func layoutRows(_ text: String) throws -> (rows: [LayoutRow], text: String) {
    let pieces = JS.slice(text, JS.length(layout)).components(separatedBy: "\n").filter { !$0.isEmpty }.map { line in
      let parts = line.components(separatedBy: "\t")
      return Piece(page: JS.number(parts[0]), y: parts.count > 1 ? JS.number(parts[1]) : .nan,
                   x: parts.count > 2 ? JS.number(parts[2]) : .nan, text: parts.dropFirst(3).joined(separator: "\t"))
    }
    var pages: [Double] = []
    for piece in pieces where !pages.contains(piece.page) { pages.append(piece.page) }
    var rows: [LayoutRow] = []
    var carry: [(y: Double, text: String)] = []
    for page in pages {
      let on = pieces.filter { $0.page == page }
      // A block item: a row (its own columns, PDFKit may cut its line in two) or a details piece.
      var items: [(y: Double, row: LayoutRow?, text: String)] = on
        .filter { $0.x >= 60 && $0.x < 150 && layoutRowStart.test($0.text) }
        .map { start in
          // Its own line, then what its first columns wrap onto, printed up to 10 pt under it (a
          // Super Card's "Сумма в" / "обработке YANDEX.GO ALMATY KZ"; rows are ≥ 22 pt apart).
          let line = on.filter { $0.x < 370 && abs($0.y - start.y) < 2 }.sorted { $0.x < $1.x }
          let wrapped = on.filter { $0.x >= 150 && $0.x < 370 && start.y - $0.y >= 2 && start.y - $0.y < 10 }
            .sorted { abs($0.y - $1.y) < 2 ? $0.x < $1.x : $0.y > $1.y }
          let head = (line + wrapped).map(\.text).joined(separator: " ")
          return (start.y, LayoutRow(y: start.y, head: head, details: []), "")
        }
      items += on.filter { $0.x >= 380 && $0.x < 390 }.map { ($0.y, nil, $0.text) }
      items = JS.sorted(items) { $1.y - $0.y }
      var blocks: [[(y: Double, row: LayoutRow?, text: String)]] = []
      var last: Double?
      for item in items {
        if last == nil || last! - item.y > 16 { blocks.append([]) }
        blocks[blocks.count - 1].append(item)
        last = item.y
      }
      for (index, block) in blocks.enumerated() {
        let own = block.compactMap(\.row)
        let details = block.filter { $0.row == nil }.map { (y: $0.y, text: $0.text) }
        if own.isEmpty {
          if index == 0, !rows.isEmpty, carry.isEmpty {
            rows[rows.count - 1].details += details.map { (y: -Double.infinity, text: $0.text) }
          } else if index == blocks.count - 1 {
            carry = details.map { (y: Double.infinity, text: $0.text) }
          } else {
            throw StatementError("details with no row on page \(JS.string(page))")
          }
          continue
        }
        if own.count > 1 { throw StatementError("two rows read as one on page \(JS.string(page))") }
        var row = own[0]
        row.details = carry + details
        carry = []
        rows.append(row)
      }
    }
    if !carry.isEmpty { throw StatementError("details with no row at the end") }
    return (rows, pieces.map(\.text).joined(separator: "\n"))
  }

  private static let freedomSummaryLine = JSRegex(#"^(.+?) ([-+]?[\d,]+\.\d\d)₸$"#, "gm", fixed: ())
  private static let freedomHead = JSRegex(#"^(\d\d)\.(\d\d)\.(\d{4}) ([-+])([\d,]+\.\d\d) (\S+) ([A-Z]{3}) (.+)$"#, fixed: ())

  /// A Freedom Deposit Card or Super Card statement (layoutRows) -> a header {"statement":
  /// "freedom-deposit" (or "freedom-super": its own account, its rows say so and its name ends in
  /// "-super", so a Deposit Card statement of the same days stays apart),
  /// "from", "to", "issued", "foreign"?} and one line per row {"app": "Freedom statement", …}.
  /// Checked against the bank's summary per operation, to the tiyn: the bank counts a transfer in as
  /// well as out (both as minus), and an operation's payments in another currency in tenge, which
  /// the rows do not give: what the summary says beyond the tenge rows is kept as `foreign`
  /// ({"Покупка": 233968.81}, spent), so the rows' tenge can be made to add up to it.
  static func parseFreedom(_ text: String) throws -> [JSON] {
    guard JS.includes(text, "bankffin.kz") else { throw StatementError("not a Freedom statement") }
    let (rows, full) = try layoutRows(text)
    guard let language = freedomLanguages.first(where: { $0.period.test(full) }), let period = language.period.match(full) else {
      throw StatementError("no statement period found")
    }
    let from = "\(period[3] ?? "")-\(period[2] ?? "")-\(period[1] ?? "")"
    let to = "\(period[6] ?? "")-\(period[5] ?? "")-\(period[4] ?? "")"
    let issued = language.issued.match(full).map { "\($0[3] ?? "")-\($0[2] ?? "")-\($0[1] ?? "")" } ?? to
    let cents = { (text: String) in JS.round(JS.number(text.replacingOccurrences(of: ",", with: "")) * 100) }
    var said = OrderedMap<String, Double>()
    for match in freedomSummaryLine.matches(full) {
      guard let label = match[1], language.ops.contains(label), let op = freedomOps[label], !said.has(op) else { continue }
      // The summary prints the amount on hold unsigned ("Сумма в обработке 1,250.00₸"), its rows as
      // spent ("-1,250.00 ₸"). ponytail: assumes nothing on hold comes in; a pending refund would fail the check.
      said.set(op, op == "Сумма в обработке" ? -abs(cents(match[2] ?? "")) : cents(match[2] ?? ""))
    }
    guard said.has("Покупка") else { throw StatementError("no summary of operations found") }
    // A Super Card's summary counts a refund into "Покупка" like a payment (Σ|out| + Σ|in|), as
    // every Freedom summary does "Перевод"; a Deposit Card's nets it out.
    let account = JS.includes(full, "Super Card") ? "freedom-super" : "freedom-deposit"
    let unsigned: Set<String> = account == "freedom-super" ? ["Перевод", "Покупка"] : ["Перевод"]
    var tenge = OrderedMap<String, Double>()
    var foreign = OrderedMap<String, Double>()
    var foreignSigns: [String: Set<Double>] = [:]
    // Rows in another currency on the issue day: counted in the summary, not kept (the day is
    // partial), so their share of its tenge is taken out by their rate (`freedomTenge`).
    var issueDayForeign: [String: [JSON]] = [:]
    var lines: [(date: String, body: String)] = []
    for row in rows {
      let match = freedomHead.match(row.head)
      let rest = match?[8] ?? ""
      let word = JS.sorted(language.ops.filter { rest == $0 || JS.startsWith(rest, $0 + " ") }) { Double(JS.length($1) - JS.length($0)) }.first
      guard let match, let word, let op = freedomOps[word] else { throw StatementError("a row nobody reads: \(JS.slice(row.head, 0, 10))") }
      let value = (match[4] == "-" ? -1 : 1) * cents(match[5] ?? "")
      if match[7] == "KZT" {
        tenge.set(op, (tenge[op] ?? 0) + (unsigned.contains(op) ? -abs(value) : value))
      } else {
        foreign.set(op, (foreign[op] ?? 0) + (unsigned.contains(op) ? -abs(value) : value))
        foreignSigns[op, default: []].insert(JS.sign(value))
        if "\(match[3] ?? "")-\(match[2] ?? "")-\(match[1] ?? "")" == issued {
          issueDayForeign[op, default: []].append(.object([
            "amount": .number(-value / 100), "currency": .string(match[7] ?? ""), "month": .string("\(match[3] ?? "")-\(match[2] ?? "")")
          ]))
        }
      }
      // The line's own text after the operation sits on the row's line, among its details.
      let inline = JS.trim(JS.slice(rest, JS.length(word)))
      let details = JS.sorted(row.details + (inline.isEmpty ? [] : [(y: row.y, text: inline)])) { $1.y - $0.y }
      let (day, month, year) = (match[1] ?? "", match[2] ?? "", match[3] ?? "")
      let detailText = JS.trim(Self.spacesAll.replace(details.map(\.text).joined(separator: " "), with: " ", all: true))
      lines.append((date: "\(year)-\(month)-\(day)",
                    body: "\(day).\(month).\(year) \(match[4] ?? "")\(match[5] ?? "") \(match[6] ?? "") \(match[7] ?? "") \(word)\n\(detailText)"))
    }
    var spentAbroad: [String: JSON] = [:]
    var ops = said.keys
    for op in tenge.keys + foreign.keys where !ops.contains(op) { ops.append(op) }
    for op in ops {
      let rest = (said[op] ?? 0) - (tenge[op] ?? 0)
      guard let abroad = foreign[op] else {
        if rest != 0 {
          throw StatementError("\(op): the rows add up to \(JS.fixed2((tenge[op] ?? 0) / 100)) ₸, the statement says \(JS.fixed2((said[op] ?? 0) / 100)) ₸")
        }
        continue
      }
      // What the payments in another currency cost, in tenge: the same direction as they went
      // (unknown when some went out and some came back: a payment refunded, netted).
      let mixed = (foreignSigns[op]?.count ?? 0) > 1 && !unsigned.contains(op)
      if !mixed, rest == 0 || JS.sign(rest) != JS.sign(abroad) {
        throw StatementError("\(op): the payments in other currencies do not add up")
      }
      spentAbroad[op] = .number(-rest / 100)
    }
    var header: [String: JSON] = ["statement": .string(account), "from": .string(from), "to": .string(to), "issued": .string(issued)]
    if let code = language.code { header["language"] = .string(code) }
    if !spentAbroad.isEmpty { header["foreign"] = .object(spentAbroad) }
    if !issueDayForeign.isEmpty { header["foreignIssueDay"] = .object(issueDayForeign.mapValues { .array($0) }) }
    var days = OrderedMap<String, [String]>()
    for line in lines { days.set(line.date, (days[line.date] ?? []) + [line.body]) }
    let isSuper = account == "freedom-super"
    return [.object(header)] + rowLines(days, app: "Freedom statement", issued: issued,
                                        name: Header.name(from: from, to: to, language: language.code, account: account),
                                        account: isSuper ? account : nil)
  }

  static let spacesAll = JSRegex(#"\s+"#, "g", fixed: ())

  // MARK: Anonymize

  /// A statement's own vocabulary: kept by `anonymize`.
  static let words: Set<String> = Set("""
    выписка дата даты сумма суммы операция операции детали описание покупка покупки перевод переводы
    пополнение пополнения снятие снятия разное поступление поступления зачисление зачисления кредитов
    кредит со своего своих свой свои счета счетов счет счёт на с по от за до период остаток доступно
    баланс карта карты карте номер валюта комиссия комиссии возврат отмена кешбэк итого начальный
    конечный лимит платеж платёж платежи оплата сумма приход расход дебет кредит в и из банк банка
    мобильный перевод между депозит проценты вознаграждение тенге тг
    statement date amount operation operations details description purchase purchases transfer
    transfers deposit deposits withdrawal withdrawals balance card account period from to total fee
    fees refund payment payments cash currency credit debit opening closing available income expense
    kaspi gold red halyk freedom jusan forte bcc homebank kzt usd eur rub
    replenishment receipt receipts others your accounts acquiring repayment overdraft pending
    күні сомасы толығырақ толықтыру аударым аудару зат сатып алу ақша əртүрлі әртүрлі шот шоттар
    шотыңыздан шоттарыңыздан шотыңызға шоттарыңызға түскені картаға карта бойынша кезең кезеңге
    бастап дейінгі қолжетімді валютасы төлем басқа
    """.split(whereSeparator: \.isWhitespace).map(String.init))

  private static let digit = JSRegex(#"\d"#, "g", fixed: ())
  private static let letters = JSRegex(#"[\p{L}]+"#, "gu", fixed: ())
  private static let cyrillic = JSRegex(#"[Ѐ-ӿ]"#, fixed: ())

  /// A statement of a bank nobody reads yet, made safe to send ("Request support"): the layout
  /// kept, every digit 0, every word masked letter by letter (Latin x, Cyrillic ж, case kept)
  /// unless it is a statement's own vocabulary. Names, merchants, card and account numbers never
  /// survive. The user sees the result before sending.
  public static func anonymize(_ text: String) -> String {
    if text.hasPrefix(layout) {
      // A layout keeps every piece's page and place: only its text is masked.
      return layout + JS.slice(text, JS.length(layout)).components(separatedBy: "\n").map { line in
        let parts = line.components(separatedBy: "\t")
        return parts.count < 4 ? line : (parts.prefix(3) + [anonymize(parts.dropFirst(3).joined(separator: "\t"))]).joined(separator: "\t")
      }.joined(separator: "\n")
    }
    return letters.replace(digit.replace(text, with: "0", all: true), all: true) { match in
      let word = match[0] ?? ""
      // A lone lowercase letter is a preposition (в, с, и); a capital one may be a name's initial.
      if words.contains(word.lowercased()) || (JS.length(word) == 1 && word == word.lowercased()) { return word }
      return String(word.unicodeScalars.map { scalar -> String in
        let char = String(scalar)
        let mask = cyrillic.test(char) ? "ж" : "x"
        return char != char.lowercased() ? mask.uppercased() : mask
      }.joined())
    }
  }
}

/// A statement file's first line: the days it covers.
struct Header {
  /// The account it is of ("kaspi-gold").
  let account: String
  let from: String?
  let to: String?
  let issued: String?
  let language: String?
  let foreign: [String: JSON]?
  /// Rows in another currency on the issue day, left out: {op: [{amount, currency, month}]}.
  let foreignIssueDay: [String: JSON]?
  /// What tells its rows from another statement's: its period, and its language when not Russian.
  let name: String

  init(_ line: [String: JSON]) {
    account = line["statement"].orFalsy.isEmpty ? "kaspi-gold" : line["statement"].orFalsy
    from = line["from"]?.string
    to = line["to"]?.string
    issued = line["issued"].truthy ? line["issued"]?.string : nil
    language = line["language"].truthy ? line["language"].orEmpty : nil
    foreign = line["foreign"]?.object
    foreignIssueDay = line["foreignIssueDay"]?.object
    name = "\(line["from"].template)_\(line["to"].template)" + (language.map { "-\($0)" } ?? "") + (account == "freedom-super" ? "-super" : "")
  }

  static func name(from: String, to: String, language: String?, account: String? = nil) -> String {
    "\(from)_\(to)" + (language.map { "-\($0)" } ?? "") + (account == "freedom-super" ? "-super" : "")
  }

  /// Whether it lists `day` whole: from <= day < to, and `to` itself only when the statement was
  /// issued later (the issue day is partial and never written).
  func covers(_ day: String?) -> Bool {
    guard let day, let from, let to, !JS.less(day, from) else { return false }
    return JS.less(day, to) || (issued.map { day == to && JS.less(to, $0) } ?? false)
  }
}

// MARK: Halyk

extension Statements {
  /// A Halyk Bank account statement (halykbank.kz, "transaction-report.pdf") in Russian, English or
  /// Kazakh: what its period, issue day and totals are called, and the descriptions it gives an
  /// operation (the bank's text, in the statement's language).
  struct HalykLanguage {
    var code: String?
    var period: JSRegex
    var issued: JSRegex
    var total: String
  }

  static let halykLanguages: [HalykLanguage] = [
    HalykLanguage(period: JSRegex(#"Период выписки: с (\d\d)\.(\d\d)\.(\d{4}) по (\d\d)\.(\d\d)\.(\d{4})"#, fixed: ()),
                  issued: JSRegex(#"Дата формирования выписки: (\d\d)\.(\d\d)\.(\d{4})"#, fixed: ()), total: "Всего:"),
    HalykLanguage(code: "en", period: JSRegex(#"Period of statement: between (\d\d)\.(\d\d)\.(\d{4}) and (\d\d)\.(\d\d)\.(\d{4})"#, fixed: ()),
                  issued: JSRegex(#"Date of statement: (\d\d)\.(\d\d)\.(\d{4})"#, fixed: ()), total: "Total:"),
    HalykLanguage(code: "kz",
                  period: JSRegex(#"Үзінді көшірменің кезеңі: бастап (\d\d)\.(\d\d)\.(\d{4}) дейін (\d\d)\.(\d\d)\.(\d{4})"#, fixed: ()),
                  issued: JSRegex(#"Үзінді көшірме жасақталған күн: (\d\d)\.(\d\d)\.(\d{4})"#, fixed: ()), total: "Барлығы:")
  ]

  private static let halykDate = JSRegex(#"^\d\d\.\d\d\.\d{4}$"#, fixed: ())
  private static let halykNumber = JSRegex(#"^-?\d[\d\s]*,\d\d$"#, fixed: ())
  private static let halykCode = JSRegex(#"^[A-Z]{3}$"#, fixed: ())
  private static let halykMarker = JSRegex(#"^\(([A-Z]{3})\)$"#, fixed: ())

  /// A Halyk statement (the layout: PDFKit's plain text interleaves its rows after the first page)
  /// -> a header {"statement": "halyk", "from", "to", "issued", "language"?} and one line per row
  /// {"app": "Halyk statement", …}, its body "date\tamount\tcurrency\tin\tout\tfee\taccount
  /// currency" and the description. A row is one printed line (its date in the first column) and the
  /// description wrapped under it; the account it moved on is a multi-currency one, the sub-account
  /// printed under the card or account number ("(KZT)") except for card rows: those are given the
  /// sub-account the bank's totals ("Всего:", in, out and fee per currency, to the tiyn) say, a
  /// whole group (fees, or one payment currency) at a time. Anything that does not add up throws.
  static func parseHalyk(_ text: String) throws -> [JSON] {
    let pieces = JS.slice(text, JS.length(layout)).components(separatedBy: "\n").filter { !$0.isEmpty }.map { line in
      let parts = line.components(separatedBy: "\t")
      return Piece(page: JS.number(parts[0]), y: parts.count > 1 ? JS.number(parts[1]) : .nan,
                   x: parts.count > 2 ? JS.number(parts[2]) : .nan, text: parts.dropFirst(3).joined(separator: "\t"))
    }
    let full = pieces.map(\.text).joined(separator: "\n")
    guard let language = halykLanguages.first(where: { $0.period.test(full) }), let period = language.period.match(full) else {
      throw StatementError("no statement period found")
    }
    let from = "\(period[3] ?? "")-\(period[2] ?? "")-\(period[1] ?? "")"
    let to = "\(period[6] ?? "")-\(period[5] ?? "")-\(period[4] ?? "")"
    let issued = language.issued.match(full).map { "\($0[3] ?? "")-\($0[2] ?? "")-\($0[1] ?? "")" } ?? to
    let cents = { (text: String) in JS.round(JS.number(text.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: ",", with: ".")) * 100) }

    // The totals: under "Всего:", a currency per line with what came in, went out, and the fees.
    guard let total = pieces.first(where: { $0.text == language.total }) else { throw StatementError("no totals found") }
    var totals = OrderedMap<String, [Double]>()
    var last = total.y
    for code in pieces.filter({ $0.page == total.page && $0.x < 60 && $0.y < total.y && halykCode.test($0.text) }).sorted(by: { $0.y > $1.y }) {
      guard last - code.y < 16 else { break }
      let numbers = pieces.filter { $0.page == code.page && abs($0.y - code.y) < 1 && halykNumber.test($0.text) }.sorted { $0.x < $1.x }
      guard numbers.count == 3 else { throw StatementError("\(code.text): totals not read") }
      totals.set(code.text, numbers.map { cents($0.text) })
      last = code.y
    }
    guard !totals.keys.isEmpty else { throw StatementError("no totals found") }

    struct Row {
      var date: String
      var amount: String
      var code: String
      var sums: [String]
      var account: String?
      var description: String
    }
    var rows: [Row] = []
    let starts = pieces.filter { $0.x < 50 && halykDate.test($0.text) }
    for (index, start) in starts.enumerated() {
      let next = index + 1 < starts.count && starts[index + 1].page == start.page ? starts[index + 1].y : -Double.infinity
      let line = pieces.filter { $0.page == start.page && abs($0.y - start.y) < 1 }.sorted { $0.x < $1.x }
      // Wrapped lines are centred: a long shop name starts left of the column (x 99.8), never as far
      // as the page's footer (x 22.7).
      let under = pieces.filter { $0.page == start.page && $0.y <= start.y - 1 && $0.y > max(next + 1, start.y - 30) && $0.x > 60 }
      let numbers = line.filter { $0.x > 200 && halykNumber.test($0.text) }.map(\.text)
      guard numbers.count == 4 else { throw StatementError("a row nobody reads: \(start.text)") }
      let description = (line.filter { $0.x > 100 } + under).filter { $0.x < 215 }
        .sorted { abs($0.y - $1.y) < 1 ? $0.x < $1.x : $0.y > $1.y }.map(\.text).joined(separator: " ")
      let code = line.first { $0.x > 260 && $0.x < 310 && halykCode.test($0.text) }?.text ?? ""
      let marker = under.first { $0.x > 480 }.flatMap { halykMarker.match($0.text)?[1] }
      // A card row moving exactly its own amount in a currency the account has: that sub-account.
      let moved = cents(numbers[1]) + cents(numbers[2])
      let account = marker ?? (totals.has(code) && abs(moved) == abs(cents(numbers[0])) && moved != 0 ? code : nil)
      let parts = start.text.components(separatedBy: ".")
      rows.append(Row(date: "\(parts[2])-\(parts[1])-\(parts[0])", amount: numbers[0], code: code, sums: Array(numbers[1...]),
                      account: account, description: JS.trim(Self.spacesAll.replace(description, with: " ", all: true))))
    }

    // The rows left without a sub-account, a group at a time (fees; payments in one currency): each
    // group in the one currency that makes every total add up.
    let open = rows.indices.filter { rows[$0].account == nil }
    var groups: [String] = []
    for index in open where !groups.contains(rows[index].code) { groups.append(rows[index].code) }
    let currencies = totals.keys
    func adds(_ rows: [Row]) -> Bool {
      currencies.allSatisfy { currency in
        let mine = rows.filter { $0.account == currency }
        return (0..<3).allSatisfy { column in mine.reduce(0) { $0 + cents($1.sums[column]) } == totals[currency]![column] }
      }
    }
    var choice = [Int](repeating: 0, count: groups.count)
    var found: [Row]?
    // ponytail: every combination, currencies^groups (3^3 for a trip abroad); fine below ~6 groups.
    for _ in 0..<Int(pow(Double(currencies.count), Double(groups.count))) {
      var tried = rows
      for index in open { tried[index].account = currencies[choice[groups.firstIndex(of: rows[index].code)!]] }
      if adds(tried) {
        found = tried
        break
      }
      for place in choice.indices {
        choice[place] += 1
        if choice[place] < currencies.count { break }
        choice[place] = 0
      }
    }
    guard let read = found else {
      throw StatementError("the rows do not add up to the statement's totals (\(currencies.joined(separator: ", ")))")
    }

    var header: [String: JSON] = ["statement": .string("halyk"), "from": .string(from), "to": .string(to), "issued": .string(issued)]
    if let code = language.code { header["language"] = .string(code) }
    // The statement lists oldest first; rowLines wants a day newest first.
    var days = OrderedMap<String, [String]>()
    for row in read {
      let body = ([row.date.components(separatedBy: "-").reversed().joined(separator: "."), row.amount, row.code] + row.sums + [row.account ?? ""])
        .joined(separator: "\t") + "\n" + row.description
      days.set(row.date, [body] + (days[row.date] ?? []))
    }
    return [.object(header)] + rowLines(days, app: "Halyk statement", issued: issued, name: Header.name(from: from, to: to, language: language.code))
  }
}
