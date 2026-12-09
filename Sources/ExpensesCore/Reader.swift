import Foundation

/// Everything one read gives the apps, worked out off the main thread; the app's `LocalStore`
/// keeps it for the next launch.
public struct Reading: Codable, Sendable {
  public var pushes: [Push]
  /// Every notification as captured, newest first (the parser's `captured`).
  public var captured: [Push]
  public var subscriptions: [Subscription]
  public var rules: [Rule]
  public var banks: [Bank] = []
  public var categories: [ExpenseCategory]
  /// What became of each captured notification, by id (`Ledger.uses`): worked out once per read,
  /// not on every redraw.
  public var uses: [String: Ledger.Use]
  /// What the statement merge did on this read.
  public var report: [MergeNote] = []
  /// Deleted within the undo time, restorable (Recently Deleted).
  public var deleted: [Push] = []
  /// What every `value` is in (Settings → Currency).
  public var base = Currency.tenge
  /// Payments no exchange rate could convert yet (offline at the first read in a new currency):
  /// left out of the totals until a read gets the rates.
  public var unconverted = 0

  /// What an app shows before its first read.
  public static let empty = Reading(pushes: [], captured: [], subscriptions: [], rules: [],
                                    categories: ExpenseCategory.starters, uses: [:])
}

/// Reads the container's files and parses them on its own (never the main thread): a read of
/// every file takes a while on an iPhone. Reads one at a time, in the order asked.
public actor Reader {
  private let parser = Parser()
  private var last: Loaded?
  /// The read before: each waits for it (an actor takes the next call at every `await`, and the
  /// rates wait would let a newer read finish first and an older one be shown last).
  private var queue: Task<Outcome, Error>?
  /// The last read lacked rates (offline): the next one reads again though no file changed.
  private var lacksRates = false

  public init() {}

  public struct Outcome: Sendable {
    public let files: ICloud.Files
    public let loaded: Loaded
    /// nil: the files are the same as at the last read.
    public let reading: Reading?
  }

  /// Every file in `folder`; `force` reads even when nothing changed (after a statement import).
  public func read(_ folder: URL, force: Bool = false) async throws -> Outcome {
    let previous = queue
    let task = Task {
      _ = try? await previous?.value
      return try await readInTurn(folder, force: force)
    }
    queue = task
    return try await task.value
  }

  private func readInTurn(_ folder: URL, force: Bool) async throws -> Outcome {
    let files = ICloud.files(in: folder)
    let loaded = try Library.load(files)
    guard force || lacksRates || loaded != last else { return Outcome(files: files, loaded: loaded, reading: nil) }
    let reading = await read(loaded)
    last = loaded
    purge(files, loaded)
    return Outcome(files: files, loaded: loaded, reading: reading)
  }

  static func purges(_ name: String, id: String) -> Bool {
    if name.hasSuffix("-\(id).json") { return true }
    #if os(macOS)
    return name.range(of: #"-[0-9a-f]{6}\.json$"#, options: .regularExpression) == nil
    #else
    return false
    #endif
  }

  /// How long a delete can be undone (Recently Deleted).
  public static let undoTime: TimeInterval = 7 * 24 * 3600

  /// This install's own data files (`…-<id>.json`: one writer, this app) without the lines that
  /// may go for good: the bank's security codes (built-in Don't save). Never another device's
  /// file: one writer per file. The Shortcuts-era files (no install id in the name) were copied by
  /// the Mac and are written by nobody since, so the Mac purges them too.
  /// A deleted line is never erased, only hidden by its delete (2026-12-09 review): erased, a
  /// statement imported later found no push to be deleted through and counted its row again, a
  /// repeat of it counted, a Freedom row's tenge went to the rows left, an undelete from another
  /// device not synced yet came too late.
  func purge(_ files: ICloud.Files, _ loaded: Loaded, id: String = ICloud.installID) {
    for file in files.data where Self.purges(file.lastPathComponent, id: id) {
      // A plain look first: the coordinated write only when there is something to drop (a write
      // wakes the folder's presenter, and every read would come back here).
      guard let text = try? String(contentsOf: file, encoding: .utf8),
            Parser.purge(text, edits: loaded.edits, keep: .infinity) != nil else { continue }
      try? ICloud.rewrite(file) { text in
        Parser.purge(text, edits: loaded.edits, keep: .infinity)
      }
    }
  }

  /// One read of these texts (the files' or `Sample`'s), never touching a file.
  public func read(_ loaded: Loaded) async -> Reading {
    // Statement payments in another currency share the tenge the bank gave by their rates: the
    // cached ones first; a month not cached yet is fetched and read again (once per month).
    let cached = RateSource.cached(base: Currency.tenge)
    var pushes = parser.reparse(loaded.data, edits: loaded.edits, rules: loaded.rules, rates: cached)
    let wanted = Converter.foreignStatementMonths(pushes).filter { $0 >= RateSource.first && cached[$0] == nil }
    if !wanted.isEmpty {
      let rates = await RateSource.rates(base: Currency.tenge, months: wanted)
      if rates.count > cached.count {
        pushes = parser.reparse(loaded.data, edits: loaded.edits, rules: loaded.rules, rates: rates)
      }
      lacksRates = wanted.contains { rates[$0] == nil }
    } else {
      lacksRates = false
    }
    // This reparse's findings, taken before the network wait below.
    var subscriptions = parser.subscriptions()
    let report = parser.report
    // Restorable for the undo time; after it a delete stays, out of the list.
    let restorableSince = Date.now.addingTimeInterval(-Self.undoTime)
    var deleted = parser.deleted.filter { ($0.deletedAt.flatMap(Push.parseTime) ?? .distantPast) > restorableSince }
    let base = Reparse.baseCurrency(edits: loaded.edits)
    var unconverted = 0
    if base != Currency.tenge {
      let rates = await RateSource.rates(base: base, months: Converter.months(pushes))
      pushes = Converter.convert(pushes, to: base, rates: rates)
      subscriptions = Converter.convert(subscriptions, to: base, rates: rates)
      deleted = Converter.convert(deleted, to: base, rates: rates)
      unconverted = pushes.filter { $0.amount != nil && $0.value == nil }.count
      if unconverted > 0 { lacksRates = true }
    }
    var reading = Reading(
      pushes: pushes,
      captured: parser.captured,
      subscriptions: subscriptions,
      rules: Rules.list(loaded.rules),
      banks: Rules.banks(loaded.rules),
      categories: Reparse.categories(edits: loaded.edits),
      uses: Ledger.uses(pushes),
      report: report,
      deleted: deleted
    )
    reading.base = base
    reading.unconverted = unconverted
    return reading
  }
}
