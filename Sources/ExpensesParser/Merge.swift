import Foundation

extension Reparse {
  static func sameMerchant(_ lhs: String?, _ rhs: String?) -> Bool {
    let x = JS.trim((lhs ?? "").uppercased())
    let y = JS.trim((rhs ?? "").uppercased())
    return !x.isEmpty && !y.isEmpty && (JS.startsWith(x, y) || JS.startsWith(y, x))
  }

  /// Statements win (owner, 2026-11-25) for every day one covers: the bank's list is complete
  /// there. A push of such a day folds into its statement row (same tenge, the same or a cut
  /// merchant first): the row takes the push's exact time and keeps its id as an alias, so
  /// corrections made on the push still apply; a push with no row is dropped, except on a
  /// statement's first or last day (the payment may sit on the day outside it). A typed entry folds
  /// into a statement transfer of its day with the same tenge, or a purchase with the same tenge and
  /// name a day either side (typed after midnight); never a cash entry. Days no statement covers
  /// are left as they are.
  static func mergeStatements(_ input: [Entry], _ statements: [Header], _ report: inout [MergeNote]) -> [Entry] {
    if statements.isEmpty { return input }
    var list = input
    func note(_ event: String, _ entry: Entry, _ row: Entry? = nil) {
      report.append(MergeNote(event: event, time: entry.time, app: entry.app, merchant: entry.merchant, value: entry.kzt, row: row?.merchant))
    }
    var coveredMemo: [String: Bool] = [:]
    // A day is covered for one account: a push folds only into its own account's statement rows.
    func covered(_ day: String, _ account: String?) -> Bool {
      guard let account else { return false }
      let key = account + "|" + day
      if let known = coveredMemo[key] { return known }
      let found = statements.contains { $0.account == account && $0.covers(day) }
      coveredMemo[key] = found
      return found
    }
    func coveredAny(_ day: String) -> Bool { statements.contains { $0.covers(day) } }
    var shifted: [String: String] = [:]
    func shift(_ day: String, _ count: Int) -> String {
      if count == 0 { return day }
      let key = "\(count)|" + day
      if let known = shifted[key] { return known }
      let value = JSTime.shiftDay(day, count)
      shifted[key] = value
      return value
    }
    var rows: [String: [Int]] = [:]
    var byDay: [String: [Int]] = [:]
    for index in list.indices where list[index].isStatementRow && list[index].amount != nil {
      let entry = list[index]
      rows["\(entry.account ?? "undefined")|\(entry.day)", default: []].append(index)
      byDay[entry.day, default: []].append(index)
    }
    func rowsOf(_ entry: Entry, _ day: String) -> [Int] { rows["\(entry.account ?? "undefined")|\(day)"] ?? [] }
    var used: Set<Int> = []
    var matched: [Int: (row: Int, how: String)] = [:]
    // A push of an account some statement lists (a rule gave it `account`).
    func accountPush(_ entry: Entry) -> Bool { !entry.isStatementRow && !(entry.account ?? "").isEmpty && entry.amount != nil }
    let pushes = list.indices.filter { index in
      accountPush(list[index]) && [-1, 0, 1].contains { covered(shift(list[index].day, $0), list[index].account) }
    }
    func take(_ push: Int, _ candidates: [Int], _ how: String, needName: Bool) {
      let entry = list[push]
      // The same tenge; a row without tenge (Freedom, another currency): the same amount and currency.
      let free = candidates.filter { index in
        let row = list[index]
        return !used.contains(index) && (row.kzt != nil ? row.kzt == entry.kzt : row.amount == entry.amount && row.currency == entry.currency)
      }
      guard let row = free.first(where: { sameMerchant(list[$0].merchant, entry.merchant) }) ?? (needName ? nil : free.first) else { return }
      used.insert(row)
      matched[push] = (row, how)
    }
    // Pushes find their rows on their own day first, then the rest on the day before or after (a
    // push stamped 00:01 for a payment the bank dates the day before). On each, every push that
    // names its row takes it before any push goes by the amount alone: deliberately not parse.js,
    // where a push with an unknown name could take the row of a later push that names it.
    let ownDay = { (push: Int) in rowsOf(list[push], list[push].day) }
    // A push on a day no statement covers is that day's payment, unless it came within hours of
    // midnight (the statement ends on the 30th, the 30th's push is missing: the 1st's own coffee
    // must not take the 30th's row and leave the 1st one short, 2026-12-09 review).
    let nextDays = { (push: Int) -> [Int] in
      let entry = list[push]
      let edge = !covered(entry.day, entry.account)
      let hour = JS.number(JS.slice(entry.time, 11, 13))
      return [-1, 1].filter { !edge || ($0 == -1 ? hour < 3 : hour >= 21) }.flatMap { rowsOf(entry, shift(entry.day, $0)) }
    }
    for push in pushes { take(push, ownDay(push), "push folded", needName: true) }
    for push in pushes where matched[push] == nil { take(push, ownDay(push), "push folded", needName: false) }
    for push in pushes where matched[push] == nil { take(push, nextDays(push), "push folded (next to its day)", needName: true) }
    // Freedom names a payment differently in a push and in its statement ("Arbuz.kz", "Arbuz Group
    // (Арбуз Груп)"): there the amount alone decides.
    for push in pushes where matched[push] == nil && list[push].account != "kaspi-gold" {
      take(push, nextDays(push), "push folded (next to its day)", needName: false)
    }
    func fold(_ row: Int, _ other: Entry, time: Bool) {
      used.insert(row)
      list[row].aliases = (list[row].aliases ?? []) + [other.id ?? ""]
      list[row].merged = (list[row].merged ?? []) + [other.app]
      if time {
        list[row].time = other.time
        list[row].dateOnly = false
      }
      // A Freedom payment in another currency: the statement gives no tenge, the push may.
      if list[row].kzt == nil, let kzt = other.kzt { list[row].kzt = kzt }
    }
    var out: [Int] = []
    for index in list.indices {
      let entry = list[index]
      let day = entry.day
      if let (row, how) = matched[index] {
        fold(row, entry, time: true)
        note(how, entry, list[row])
        continue
      }
      if accountPush(entry), covered(day, entry.account) {
        // Statement wins: a push the bank did not list is no payment of that card. Only inside a
        // statement, though: on its first or last day the payment may sit on the day outside it.
        if covered(shift(day, -1), entry.account), covered(shift(day, 1), entry.account) {
          note("push dropped (not in the statement)", entry)
          continue
        }
        note("push kept (no row; at the edge of a statement)", entry)
        out.append(index)
        continue
      }
      let manual = entry.app == "Manual" && entry.amount != nil
      // A typed entry may belong to the day before or after (typed after midnight).
      guard manual, [-1, 0, 1].contains(where: { coveredAny(shift(day, $0)) }) else {
        out.append(index)
        continue
      }
      let sameTenge = { (row: Int) in !used.contains(row) && list[row].kzt == entry.kzt }
      let free = (byDay[day] ?? []).filter(sameTenge)
      let around = [-1, 0, 1].flatMap { byDay[shift(day, $0)] ?? [] }.filter(sameTenge)
      let row = entry.category == "cash" ? nil
        : free.first { list[$0].transfer == true }
          ?? around.first { list[$0].transfer != true && sameMerchant(list[$0].merchant, (entry.merchant ?? "").isEmpty ? entry.title : entry.merchant) }
      guard let row else {
        out.append(index)
        continue
      }
      note("manual folded", entry, list[row])
      fold(row, entry, time: false)
      if let category = entry.category, !category.isEmpty, (list[row].category ?? "").isEmpty || list[row].category == "transfers" {
        list[row].category = category
      }
    }
    return out.map { list[$0] }
  }
}
