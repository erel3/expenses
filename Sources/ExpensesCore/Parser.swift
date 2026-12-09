import Foundation

/// The apps' door to `ExpensesParser`: its entries as `Push`es (amounts in tenge as `value`; the
/// Reader converts for another base), and what the last reparse also found (merge report, deleted
/// payments, the payments subscriptions are worked out from). One per reader: not shared across
/// threads.
public final class Parser {
  /// Stored payments and older snapshots name the tenge amount `kzt`; the apps hold every amount
  /// as `value`, in the base currency. One decoder, one renamed key.
  static let decoder: JSONDecoder = {
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .custom { path in
      let key = path[path.count - 1]
      return key.stringValue == "kzt" ? AnyKey("value") : key
    }
    return decoder
  }()

  private struct AnyKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init(_ string: String) { stringValue = string }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
  }

  /// The last reparse's entries and corrections: what `subscriptions` reads.
  private var last: (entries: [Entry], edits: String)?
  /// What the last reparse's statement merge did (folds, drops, edge keeps, replaced rows).
  public private(set) var report: [MergeNote] = []
  /// What delete corrections took out on the last reparse (Recently Deleted).
  public private(set) var deleted: [Push] = []
  /// Every push as the last reparse captured it, newest first: the Notifications list.
  public private(set) var captured: [Push] = []

  public init() {}

  /// Every data file's text joined -> every push, oldest first, probes and repeats dropped, the
  /// corrections in `edits` (every edits file's text joined) applied, read by the rules in force
  /// (`rules`: every rules file's text joined).
  /// `rates`: monthly rates against the tenge, for Freedom statement payments in another currency;
  /// without them those share the bank's tenge by amount.
  public func reparse(_ text: String, edits: String = "", rules: String = "", rates: MonthlyRates = [:], now: Date = .now) -> [Push] {
    let result = Reparse.reparse(text, edits: edits, rules: rules, rates: rates, now: now)
    last = (result.entries, edits)
    report = result.report
    deleted = result.deleted.map(Push.init)
    captured = result.captured.map(Push.init)
    return result.entries.map(Push.init)
  }

  /// Whether Log Payment may write this line (`Capture.notificationLine`): false when a Don't save
  /// rule (a security code) matches. Anything unexpected: true, capture beats parsing.
  public static func shouldSave(_ line: String, rules: String = "") -> Bool {
    guard let fields = JSON.parse(line)?.object else { return true }
    return Reparse.shouldSave(fields, rules: rules)
  }

  /// Every push as captured, once, newest first, with the ids `reparse` gives: the Notifications list.
  public static func captured(_ text: String, rules: String = "", edits: String = "") -> [Push] {
    Reparse.captured(text, rules: rules, edits: edits).map(Push.init)
  }

  /// One file's text without what may go for good: deleted lines older than `keep`, stored
  /// security codes. nil: nothing to drop, leave the file alone.
  public static func purge(_ text: String, edits: String, now: Date = .now, keep: TimeInterval) -> String? {
    let result = Reparse.purge(text, edits: edits, nowMs: (now.timeIntervalSince1970 * 1000).rounded(.down), keepMs: keep * 1000)
    return result.removed > 0 ? result.text : nil
  }

  /// The subscriptions among the last `reparse`'s payments, coming next first; none before one.
  public func subscriptions(now: Date = .now) -> [Subscription] {
    guard let last else { return [] }
    return Reparse.subscriptions(last.entries, edits: last.edits, now: now)
  }

  /// A statement's text (every page) -> the JSON lines of its file: a header, then one per row.
  /// Throws when its rows do not add up to the bank's own summary.
  public static func parseStatement(_ text: String) throws -> [String] {
    try Statements.parse(text).map(\.serialized)
  }
}

extension Push {
  /// An entry as the apps hold it: the tenge amount as `value`, a non-finite number as none.
  init(_ entry: Entry) {
    let finite = { (number: Double?) in number.flatMap { $0.isFinite ? $0 : nil } }
    self.init(time: entry.time, app: entry.app, title: entry.title, subtitle: entry.subtitle?.string, body: entry.body,
              amount: finite(entry.amount), currency: entry.currency, value: finite(entry.kzt), merchant: entry.merchant,
              category: entry.category, error: entry.error, id: entry.id, hidden: entry.hidden, edited: entry.edited,
              kind: entry.kind, dateOnly: entry.dateOnly)
    seen = entry.seen
    merged = entry.merged
    operation = entry.operation
    transfer = entry.transfer
    ownKey = entry.ownKey
    ownQuestion = entry.ownQuestion
    recurring = entry.recurring
    aliases = entry.aliases
    deletedAt = entry.deletedAt
    handCategory = entry.handCategory
  }
}
