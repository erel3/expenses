import Foundation

/// Why a statement was refused: not one, or its rows do not add up to the bank's own summary.
public struct StatementError: Error, CustomStringConvertible, Equatable {
  public let description: String
  init(_ description: String) { self.description = description }
}

/// Bank statements (PDF text, imported by the apps) and their rows. A statement replaces the
/// pushes of every day it covers, so it must be 100% right: every kind of operation must add up
/// to the bank's own summary to the tiyn, or the import is refused (owner, 2026-12-03).
public enum Statements {
  /// A Kaspi Gold statement in one of its languages: the words for what the Russian one says.
  /// Rows are stored as the PDF gives them, so the row reader reads every language.
  struct KaspiLanguage {
    var code: String?
    var period: JSRegex
    var issued: JSRegex
    var months: [String]
    var monthFirst = false
    var header: String
    var end: [String]
    var skip: [String]
    var ops: [(String, String)]
    var summary: [(String, String)]
  }

  /// The operations a Kaspi Gold statement lists, longest first (one is a prefix of another).
  /// "Зачисление кредита": a loan paid out onto the card (money in, never spending; seen 2026-12-09).
  static let statementOps = ["Поступление со своего счета", "Перевод на свой счет", "Зачисление кредита", "Пополнение", "Покупка", "Перевод",
                             "Разное", "Снятие"]

  static let kaspiLanguages: [KaspiLanguage] = [
    KaspiLanguage(
      period: JSRegex(#"за период с (\d\d)\.(\d\d)\.(\d\d) по (\d\d)\.(\d\d)\.(\d\d)"#, fixed: ()),
      issued: JSRegex(#"от (\d{1,2}) ([а-я]+) (\d{4})"#, fixed: ()),
      months: ["января", "февраля", "марта", "апреля", "мая", "июня", "июля", "августа", "сентября", "октября", "ноября", "декабря"],
      header: "Дата Сумма Операция",
      end: ["- Сумма заблокирована", "Раздел «"],
      skip: ["Приложение к Справке", "АО «Kaspi Bank»"],
      ops: [],
      summary: [
        ("Поступления со своих счетов", "Поступление со своего счета"), ("Переводы на свои счета", "Перевод на свой счет"),
        ("Зачисления кредитов", "Зачисление кредита"), ("Пополнения", "Пополнение"), ("Покупки", "Покупка"),
        ("Переводы", "Перевод"), ("Разное", "Разное"), ("Снятия", "Снятие")
      ]
    ),
    // Kazakh is printed with the Latin schwa ("Əртүрлі"); the Cyrillic one is listed too.
    KaspiLanguage(
      code: "kz",
      period: JSRegex(#"(\d\d)\.(\d\d)\.(\d\d)ж\. бастап (\d\d)\.(\d\d)\.(\d\d)ж\. дейінгі кезең"#, fixed: ()),
      issued: JSRegex(#"(\d{1,2}) ([а-яәіңғүұқөһ]+) (\d{4}) №"#, fixed: ()),
      months: ["қаңтар", "ақпан", "наурыз", "сәуір", "мамыр", "маусым", "шілде", "тамыз", "қыркүйек", "қазан", "қараша", "желтоқсан"],
      header: "Күні Сомасы Операция",
      end: ["- Сомаға тосқауыл", "«Карта бойынша операциялардың"],
      skip: ["анықтамаға қосымша", "«Kaspi Bank» АҚ"],
      ops: [
        ("Өз шотыңыздан түскені", "Поступление со своего счета"), ("Өз шоттарыңыздан түскені", "Поступление со своего счета"),
        ("Өз шотыңызға аудару", "Перевод на свой счет"), ("Өз шоттарыңызға аудару", "Перевод на свой счет"),
        ("Толықтыру", "Пополнение"), ("Зат сатып алу", "Покупка"), ("Аударым", "Перевод"),
        ("Əртүрлі", "Разное"), ("Әртүрлі", "Разное"), ("Ақша алу", "Снятие")
      ],
      summary: [
        ("Өз шоттарыңыздан түскені", "Поступление со своего счета"), ("Өз шоттарыңызға аудару", "Перевод на свой счет"),
        ("Кредиттер сомасын шотқа түсіру", "Зачисление кредита"), ("Толықтыру", "Пополнение"), ("Зат сатып алу", "Покупка"),
        ("Аударым", "Перевод"), ("Əртүрлі", "Разное"), ("Әртүрлі", "Разное"), ("Ақша алу", "Снятие")
      ]
    ),
    KaspiLanguage(
      code: "en",
      period: JSRegex(#"for the period from (\d\d)\.(\d\d)\.(\d\d) to (\d\d)\.(\d\d)\.(\d\d)"#, fixed: ()),
      issued: JSRegex(#"dated ([A-Z][a-z]+) (\d{1,2}) (\d{4})"#, fixed: ()),
      months: ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"],
      monthFirst: true,
      header: "Date Amount Transaction",
      end: ["- The amount is blocked", "The section “"],
      skip: ["Appendix to Statement", "JSC «Kaspi Bank»"],
      ops: [
        ("Receipt from your account", "Поступление со своего счета"), ("Receipts from your accounts", "Поступление со своего счета"),
        ("Transfer to your account", "Перевод на свой счет"), ("Transfers to your accounts", "Перевод на свой счет"),
        ("Replenishment", "Пополнение"), ("Purchases", "Покупка"), ("Transfers", "Перевод"), ("Others", "Разное"), ("Withdrawals", "Снятие")
      ],
      summary: [
        ("Receipts from your accounts", "Поступление со своего счета"), ("Transfers to your accounts", "Перевод на свой счет"),
        ("Credit proceeds", "Зачисление кредита"), ("Replenishment", "Пополнение"), ("Purchases", "Покупка"),
        ("Transfers", "Перевод"), ("Others", "Разное"), ("Withdrawals", "Снятие")
      ]
    )
  ]

  /// Every language's word for an operation, longest first, with the Russian one it means.
  static let kaspiOps: [(word: String, op: String)] = JS.sorted(
    statementOps.map { ($0, $0) } + kaspiLanguages.flatMap(\.ops)
  ) { Double(JS.length($1.0) - JS.length($0.0)) }.map { (word: $0.0, op: $0.1) }

  /// The operation a row's text starts with, as the Russian statement names it.
  static func kaspiOp(_ text: String) -> (word: String, op: String)? {
    kaspiOps.first { JS.startsWith(text, $0.word) }
  }

  /// A foreign payment's final settlement, its own row: "Курсовая разница" in every language.
  static let settlement = JSRegex(#"\s*(?:Курсовая разница|Foreign exchange difference|Бағамдық айырма)$"#, fixed: ())

  private static let kaspiRowHead = JSRegex(#"^\d\d\.\d\d\.\d\d ([-+]) ([\d\s]+,\d\d) ₸ ?(.*)$"#, fixed: ())
  /// The amount in another currency, on its own line or before the operation on the same one (the
  /// summary check reads both; PDFKit gives either).
  private static let kaspiRowForeign = JSRegex(#"^\(([-+]) ([\d\s]+,\d\d) ([A-Z]{3})\)\s*([\s\S]*)$"#, fixed: ())
  private static let spaces = JSRegex(#"\s+"#, "g", fixed: ())

  /// A row of a Kaspi Gold statement, its text as PDFKit gives it: "23.11.26 - 14 607,97 ₸ (- 28,74
  /// EUR)\nПокупка LinkedIn P0000000000", or "22.11.26 - 581,03 ₸ Покупка FACEIT\nКурсовая разница".
  /// Spending only (owner, 2026-11-25): what is no spending carries `kind` and is shown greyed:
  /// "income" (salary, ATM cash-in, other banks) and "own" (the Deposit and own accounts, both
  /// ways). Money from a person is a refund (a payback): negative spending in `transfers`.
  static func kaspiRow(_ body: String) -> Hit? {
    let lines = body.components(separatedBy: "\n")
    guard let head = kaspiRowHead.match(lines[0]), let sign = head[1], let tenge = head[2] else { return nil }
    var parts = ([head[3] ?? ""] + lines.dropFirst()).map(JS.trim).filter { !$0.isEmpty }
    let foreign = kaspiRowForeign.match(parts.first ?? "")
    if let foreign {
      let after = foreign[4] ?? ""
      if after.isEmpty { parts.removeFirst() } else { parts[0] = after }
    }
    let rest = parts.joined(separator: "\n")
    guard let found = kaspiOp(rest) else { return nil }
    let op = found.op
    var details = JS.trim(spaces.replace(JS.slice(rest, JS.length(found.word)), with: " ", all: true))
    let isSettlement = settlement.test(details)
    if isSettlement { details = settlement.replace(details, with: "") }
    let spent = (sign == "-" ? 1 : -1) * Money.number(tenge)
    var hit = Hit(amount: spent, currency: "₸", kzt: spent, merchant: details, operation: op, dateOnly: true)
    if let foreign {
      hit.amount = (foreign[1] == "-" ? 1 : -1) * Money.number(foreign[2] ?? "")
      hit.currency = foreign[3]
    }
    if sign == "+", op != "Покупка" {
      if op == "Пополнение", Rules.person.test(details) {
        hit.category = "transfers"
        hit.payback = true
        return hit
      }
      // Shown as money in (positive), never counted.
      hit.amount = hit.amount.map { -$0 }
      hit.kzt = -spent
      hit.kind = op == "Поступление со своего счета" ? "own" : "income"
      return hit
    }
    switch op {
    case "Перевод на свой счет": hit.kind = "own"
    case "Перевод":
      hit.category = "transfers"
      hit.transfer = true
    case "Разное": hit.category = "fees"
    case "Снятие": hit.category = "cash"
    default: if isSettlement { hit.settlement = true }
    }
    return hit
  }

  // MARK: Freedom

  /// A Freedom Deposit Card statement (bankffin.kz) in Russian, English or Kazakh: what the period
  /// and the issue day are called, and every operation (the same words in the summary and in the
  /// rows), in the order of the Russian ones they mean.
  struct FreedomLanguage {
    var code: String?
    var period: JSRegex
    var issued: JSRegex
    var ops: [String]
  }

  static let freedomLanguages: [FreedomLanguage] = [
    FreedomLanguage(
      period: JSRegex(#"за период с (\d\d)\.(\d\d)\.(\d{4}) по (\d\d)\.(\d\d)\.(\d{4})"#, fixed: ()),
      issued: JSRegex(#"^Дата: (\d\d)\.(\d\d)\.(\d{4})$"#, "m", fixed: ()),
      ops: ["Платеж", "Перевод", "Покупка", "Снятие", "Платеж по кредиту", "Пополнение", "Сумма в обработке", "Погашение", "Овердрафт", "Другое"]
    ),
    FreedomLanguage(
      code: "en",
      period: JSRegex(#"for the period from (\d\d)\.(\d\d)\.(\d{4}) to (\d\d)\.(\d\d)\.(\d{4})"#, fixed: ()),
      issued: JSRegex(#"^Date: (\d\d)\.(\d\d)\.(\d{4})$"#, "m", fixed: ()),
      ops: ["Payment", "Transfer", "Acquiring", "Withdrawal", "Credit payment", "Replenishment", "Pending amount", "Repayment", "Overdraft", "Others"]
    ),
    FreedomLanguage(
      code: "kz",
      period: JSRegex(#"(\d\d)\.(\d\d)\.(\d{4})-(\d\d)\.(\d\d)\.(\d{4})\s+кезеңі"#, fixed: ()),
      issued: JSRegex(#"^Күні: (\d\d)\.(\d\d)\.(\d{4})$"#, "m", fixed: ()),
      ops: ["Төлем", "Аудару", "Сатып алу", "Қолма-қол ақша алу", "Несие бойынша төлем", "Толықтыру", "Сома қарастырылып жатыр", "Қарызды өтеу",
            "Овердрафт", "Басқа"]
    )
  ]

  static let freedomOps: [String: String] = {
    var ops: [String: String] = [:]
    for language in freedomLanguages {
      for (index, word) in language.ops.enumerated() { ops[word] = freedomLanguages[0].ops[index] }
    }
    return ops
  }()

  private static let freedomRowHead = JSRegex(#"^\d\d\.\d\d\.\d{4} ([-+])([\d,]+\.\d\d) (\S+) ([A-Z]{3}) (.+)$"#, fixed: ())
  private static let ownMove = JSRegex("Перевод с карты на карту|Между своими счетами|Перевод валюты Freedom", fixed: ())
  private static let giftDot = JSRegex(#"\s+\.\s*$"#, fixed: ())
  private static let order = JSRegex(#"за заказ\s+\d*\s*(.+)$"#, fixed: ())
  private static let forWord = JSRegex(#"\s+За\s+"#, fixed: ())
  private static let legalForm = JSRegex(#"^(?:ТОО|ИП|АО)\s+"#, fixed: ())
  private static let quotes = JSRegex(#"["«»]"#, "g", fixed: ())

  /// A row of a Freedom Deposit Card statement: "07.12.2026 -32,949.00 ₸ KZT Платеж" and its
  /// details, "ТОО "Arbuz Group (Арбуз Груп)" За оплату …". The operation is printed in the
  /// statement's language; the details are the bank's own text, Russian in every copy. A payment in
  /// another currency carries no tenge: a push folded into it lends its own, else `freedomTenge`.
  static func freedomRow(_ body: String) -> Hit? {
    let parts = body.components(separatedBy: "\n")
    let details = parts.count > 1 ? parts[1] : ""
    guard let head = freedomRowHead.match(parts[0]), let words = head[5], let op = freedomOps[words],
          let sign = head[1], let currency = head[3], let code = head[4] else { return nil }
    let spent = (sign == "-" ? 1 : -1) * JS.number((head[2] ?? "").replacingOccurrences(of: ",", with: ""))
    var hit = Hit(amount: spent, currency: currency, kzt: code == "KZT" ? spent : nil, merchant: details, operation: op, dateOnly: true)
    let gift = details.components(separatedBy: "Безвозмездный перевод")
    let person = gift.count > 1 ? JS.trim(giftDot.replace(gift[0], with: "")) : ""
    let named = !person.isEmpty && person != "." ? person : ""
    let isOwnMove = ownMove.test(details)
    func moneyIn(_ kind: String) -> Hit {
      var out = hit
      out.amount = -spent
      out.kzt = hit.kzt.map { -$0 }
      out.kind = kind
      return out
    }
    if sign == "+" {
      if isOwnMove { return moneyIn("own") }
      if !named.isEmpty {
        hit.merchant = named
        hit.category = "transfers"
        hit.payback = true
        return hit
      }
      // "Пополнение. Возврат денег за заказ 0000000 Arbuz", "Возврат. Отмена покупки": a refund.
      if details.contains("Возврат") || op == "Покупка" || op == "Платеж" {
        hit.merchant = order.match(details)?[1].map(JS.trim) ?? details
        return hit
      }
      // Deposit interest ("Пополнение. Выплата процентов по вкладу"), other money in.
      return moneyIn("income")
    }
    switch op {
    case "Перевод":
      if details.contains("Между своими счетами") {
        hit.kind = "own"
      } else {
        hit.merchant = named.isEmpty ? details : named
        hit.category = "transfers"
        hit.transfer = true
      }
    case "Платеж":
      // "ТОО "Arbuz Group (Арбуз Груп)" За оплату …": the company, without its legal form.
      let company = JS.trim(quotes.replace(legalForm.replace(forWord.before(details), with: ""), with: "", all: true))
      hit.merchant = company.isEmpty ? details : company
    case "Снятие": hit.category = "cash"
    case "Другое": hit.category = "fees"
    // A loan or an overdraft paid back: the spending was the purchase.
    case "Платеж по кредиту", "Погашение", "Овердрафт": hit.kind = "own"
    default: break
    }
    return hit
  }
}

// MARK: Halyk

extension Statements {
  /// What a Halyk row's description starts with, in the three languages.
  static let halykPayment = ["Операция оплаты у коммерсанта", "Merchant payment transaction", "Коммерсанттың төлеу операциясы"]
  static let halykTransferOut = ["Перевод на другую карту", "Transfer to another card", "Басқа картаға аударым"]
  static let halykTransferIn = ["Поступление перевода", "Receipt of transfer", "Аударым түсімі"]
  /// Money between the client's own sub-accounts or accounts, anywhere in the description (lower
  /// case): a conversion ("Клиент айырбастауды Homebank–те жүзеге асырады"), a debt paid off.
  static let halykOwn = ["конвертац", "conversion", "айырбаста", "погашение задолженности", "repayment", "берешекті өтеу"]
  static let halykSymbols = ["KZT": "₸", "USD": "$", "EUR": "€", "RUB": "₽", "CNY": "¥", "GBP": "£", "TRY": "₺"]

  /// A row of a Halyk statement: "06.01.2025\t-5 000,00\tKRW\t0,00\t-3,40\t0,00\tUSD" (date,
  /// amount, its currency, in, out and fee in the sub-account's currency, the sub-account) and the
  /// description, "Операция оплаты у коммерсанта BASKIN ROBBINS". What moved is the sub-account's:
  /// a payment abroad from the dollar one is dollars (its tenge: the month's rate, `halykTenge`).
  static func halykRow(_ body: String) -> Hit? {
    let parts = body.components(separatedBy: "\n")
    let head = parts[0].components(separatedBy: "\t")
    guard head.count == 7, !head[6].isEmpty else { return nil }
    let number = { (text: String) in JS.number(text.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: ",", with: ".")) }
    let description = parts.count > 1 ? parts[1] : ""
    let spent = -JS.round2(number(head[3]) + number(head[4]) + number(head[5]))
    let account = head[6]
    var hit = Hit(amount: spent, currency: halykSymbols[account] ?? account, kzt: account == "KZT" ? spent : nil,
                  merchant: description, dateOnly: true)
    let starts = { (words: [String]) in words.first { JS.startsWith(description, $0) } }
    func moneyIn(_ kind: String) -> Hit {
      var out = hit
      out.amount = -spent
      out.kzt = hit.kzt.map { -$0 }
      out.kind = kind
      return out
    }
    if let word = starts(halykPayment) {
      hit.merchant = JS.trim(JS.slice(description, JS.length(word)))
      return hit
    }
    if halykOwn.contains(where: { JS.includes(description.lowercased(), $0) }) {
      if spent < 0 { return moneyIn("own") }
      hit.kind = "own"
      return hit
    }
    if starts(halykTransferOut) != nil, spent > 0 {
      hit.category = "transfers"
      hit.transfer = true
      return hit
    }
    // A card's monthly fee: nothing moved but the fee.
    if number(head[3]) == 0, number(head[4]) == 0, number(head[5]) != 0 {
      hit.category = "fees"
      return hit
    }
    // Money in (a transfer received, anything else coming in); anything else going out is spent.
    return spent < 0 ? moneyIn("income") : hit
  }
}
