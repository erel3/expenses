import Foundation

/// Everything one read gives the apps, worked out off the main thread; also what the app shows at
/// launch until the first read is done (`Reading.cached`).
public struct Reading: Codable, Sendable {
  public var pushes: [Push]
  /// Every notification as captured, newest first (parse.js `captured`).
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
  /// Deleted, restorable until the purge (Recently Deleted).
  public var deleted: [Push] = []
  /// What every `value` is in (Settings → Currency).
  public var base = Currency.tenge
  /// Payments no exchange rate could convert yet (offline at the first read in a new currency):
  /// left out of the totals until a read gets the rates.
  public var unconverted = 0

  /// What an app shows before its first read.
  public static let empty = Reading(pushes: [], captured: [], subscriptions: [], rules: [],
                                    categories: ExpenseCategory.starters, uses: [:])

  /// The last reading, saved for the next launch (Caches: the files in iCloud stay the truth).
  public static var cacheURL: URL {
    FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
      // -2: amounts became `value` (base currency); an older cache would show zeroes until a read.
      .appending(path: "com.akim.expenses").appending(path: "reading-2.json")
  }

  public static func cached(at url: URL = cacheURL) -> Reading? {
    guard let data = try? Data(contentsOf: url) else { return nil }
    return try? JSONDecoder().decode(Reading.self, from: data)
  }

  public func cache(at url: URL = cacheURL) {
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? JSONEncoder().encode(self).write(to: url, options: .atomic)
  }
}

/// Reads the container's files and runs parse.js over them on its own (never the main thread):
/// on an iPhone JavaScriptCore has no JIT, and a read of every file takes seconds. Reads one at a
/// time, in the order asked.
public actor Reader {
  private let parser: Parser
  private var last: Loaded?

  public init() throws {
    parser = try Parser()
  }

  public init(parser: Parser) {
    self.parser = parser
  }

  public struct Outcome: Sendable {
    public let files: ICloud.Files
    public let loaded: Loaded
    /// nil: the files are the same as at the last read.
    public let reading: Reading?
  }

  /// Every file in `folder`; `force` reads even when nothing changed (after a statement import).
  public func read(_ folder: URL, force: Bool = false) async throws -> Outcome {
    let files = ICloud.files(in: folder)
    let loaded = try Library.load(files)
    guard force || loaded != last else { return Outcome(files: files, loaded: loaded, reading: nil) }
    let reading = try await read(loaded)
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

  /// How long a delete can be undone before the purge drops the line from its file.
  public static let undoTime: TimeInterval = 7 * 24 * 3600

  /// This install's own data files (`…-<id>.json`: one writer, this app) without the lines that
  /// may go for good. Never another device's file: one writer per file. The Shortcuts-era files
  /// (no install id in the name) were copied by the Mac's `--migrate` and are written by nobody
  /// since, so the Mac purges them too.
  func purge(_ files: ICloud.Files, _ loaded: Loaded, id: String = ICloud.installID) {
    for file in files.data where Self.purges(file.lastPathComponent, id: id) {
      // A plain look first: the coordinated write only when there is something to drop (a write
      // wakes the folder's presenter, and every read would come back here).
      guard let text = try? String(contentsOf: file, encoding: .utf8),
            (try? parser.purge(text, edits: loaded.edits, keep: Self.undoTime)) != nil else { continue }
      try? ICloud.rewrite(file) { text in
        try parser.purge(text, edits: loaded.edits, keep: Self.undoTime)
      }
    }
  }

  /// One read of these texts (the files' or `Sample`'s), never touching a file.
  public func read(_ loaded: Loaded) async throws -> Reading {
    // Statement payments in another currency share the tenge the bank gave by their rates: the
    // cached ones first; a month not cached yet is fetched and read again (once per month).
    let cached = RateSource.cached(base: Currency.tenge)
    var pushes = try parser.reparse(loaded.data, edits: loaded.edits, rules: loaded.rules, rates: cached)
    let wanted = Converter.foreignStatementMonths(pushes).filter { $0 >= RateSource.first && cached[$0] == nil }
    if !wanted.isEmpty {
      let rates = await RateSource.rates(base: Currency.tenge, months: wanted)
      if rates.count > cached.count {
        pushes = try parser.reparse(loaded.data, edits: loaded.edits, rules: loaded.rules, rates: rates)
      }
    }
    // parse.js state of this reparse, taken before the network wait below.
    var subscriptions = (try? parser.subscriptions()) ?? []
    let report = parser.report
    var deleted = parser.deleted
    let base = parser.baseCurrency(edits: loaded.edits)
    var unconverted = 0
    if base != Currency.tenge {
      let rates = await RateSource.rates(base: base, months: Converter.months(pushes))
      pushes = Converter.convert(pushes, to: base, rates: rates)
      subscriptions = Converter.convert(subscriptions, to: base, rates: rates)
      deleted = Converter.convert(deleted, to: base, rates: rates)
      unconverted = pushes.filter { $0.amount != nil && $0.value == nil }.count
    }
    var reading = Reading(
      pushes: pushes,
      captured: (try? parser.captured(loaded.data, rules: loaded.rules, edits: loaded.edits)) ?? [],
      subscriptions: subscriptions,
      rules: (try? parser.rules(loaded.rules)) ?? [],
      banks: (try? parser.banks(loaded.rules)) ?? [],
      categories: parser.categories(edits: loaded.edits),
      uses: Ledger.uses(pushes),
      report: report,
      deleted: deleted
    )
    reading.base = base
    reading.unconverted = unconverted
    return reading
  }
}
