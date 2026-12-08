import ExpensesCore
import Foundation
import GRDB
import Synchronization

/// The last reading, kept on this device: what the app shows at launch before its first read, and
/// (next) what the screens query instead of holding every payment. Derived data only: never in
/// iCloud (the files there stay the truth), never in backups; any read rebuilds it, so a schema
/// change simply starts it over. Only the app writes it; the widget keeps `snapshot.json`.
public final class LocalStore: Sendable {
  let pool: DatabasePool
  /// What the store holds now, as values (shared with the screens' copy, no extra memory): the
  /// next save writes only the rows that differ. nil: unknown (a fresh process), the next save
  /// replaces everything. `saves` tells a whole launch whether a save landed while it read.
  private let state = Mutex<(kept: Kept?, saves: Int)>((nil, 0))

  private struct Kept: Sendable {
    var pushes: [Push]
    var captured: [Push]
    var uses: [String: Ledger.Use]
  }

  /// Application Support/com.akim.expenses/expenses.sqlite. The app's own container, not the App
  /// Group: a lock held on a shared file when iOS suspends the app kills it (0xdead10cc).
  public static var defaultURL: URL {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appending(path: "com.akim.expenses").appending(path: "expenses.sqlite")
  }

  public init(at url: URL = LocalStore.defaultURL) throws {
    var folder = url.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try? folder.setResourceValues(values)
    pool = try LocalStore.open(url)
  }

  private static func open(_ url: URL) throws -> DatabasePool {
    do {
      let pool = try DatabasePool(path: url.path)
      do {
        try migrator.migrate(pool)
        return pool
      } catch {
        try? pool.close()
        throw error
      }
    } catch {
      // Unreadable or from a newer build: derived data, so start over rather than fail.
      for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) }
      let fresh = try DatabasePool(path: url.path)
      try migrator.migrate(fresh)
      return fresh
    }
  }

  static var migrator: DatabaseMigrator {
    var migrator = DatabaseMigrator()
    migrator.registerMigration("v1") { db in
      // `seq`: the place in the read's own order (newest first for captured); `time`: seconds since
      // 1970, nil when the push has none; `body`: the Push as JSON.
      for table in ["push", "captured"] {
        try db.execute(sql: """
          CREATE TABLE \(table) (seq INTEGER PRIMARY KEY, id TEXT, time REAL, use TEXT, body BLOB NOT NULL);
          CREATE INDEX \(table)_time ON \(table)(time);
          """)
      }
      try db.execute(sql: """
        CREATE TABLE deleted (seq INTEGER PRIMARY KEY, body BLOB NOT NULL);
        CREATE TABLE meta (key TEXT PRIMARY KEY, value BLOB NOT NULL);
        """)
    }
    // Rows keyed by what they are (id + occurrence), not by place: a save then rewrites only the
    // rows that changed. Derived data, so the old tables simply go.
    migrator.registerMigration("v2") { db in
      try db.execute(sql: "DROP TABLE push; DROP TABLE captured; DELETE FROM meta")
      for table in ["push", "captured"] {
        try db.execute(sql: """
          CREATE TABLE \(table) (key TEXT PRIMARY KEY, seq INTEGER NOT NULL, id TEXT, time REAL, use TEXT, body BLOB NOT NULL);
          CREATE INDEX \(table)_time ON \(table)(time);
          CREATE INDEX \(table)_seq ON \(table)(seq);
          """)
      }
    }
    return migrator
  }

  /// The start of last month: what a launch shows first (this month and the one before, as the
  /// widget's snapshot).
  public static func lastMonth(_ now: Date = .now, calendar: Calendar = .current) -> Date {
    let month = calendar.dateInterval(of: .month, for: now)?.start ?? now
    return calendar.date(byAdding: .month, value: -1, to: month) ?? month
  }

  /// Makes the store hold this reading, in one transaction: a launch never sees half of one. Only
  /// rows that differ from the last save are written (a whole save took 4 s at 20 years, 2 of
  /// them encoding rows that had not changed).
  public func save(_ reading: Reading) throws {
    let encoder = JSONEncoder()
    var rest = reading
    rest.pushes = []
    rest.captured = []
    rest.deleted = []
    rest.uses = [:]
    rest.report = []
    let meta = try encoder.encode(rest)
    let before = state.withLock { $0.kept }
    try pool.write { db in
      if before == nil { try db.execute(sql: "DELETE FROM push; DELETE FROM captured") }
      try Self.write(db, "push", reading.pushes, uses: [:], before: before.map { ($0.pushes, [:]) }, newestFirst: false)
      try Self.write(db, "captured", reading.captured, uses: reading.uses, before: before.map { ($0.captured, $0.uses) },
                     newestFirst: true)
      try db.execute(sql: "DELETE FROM deleted")
      let deleted = try db.cachedStatement(sql: "INSERT INTO deleted (seq, body) VALUES (?, ?)")
      for (seq, push) in reading.deleted.enumerated() { try deleted.execute(arguments: [seq, encoder.encode(push)]) }
      try db.execute(sql: "INSERT OR REPLACE INTO meta (key, value) VALUES ('reading', ?)", arguments: [meta])
    }
    state.withLock { $0 = (Kept(pushes: reading.pushes, captured: reading.captured, uses: reading.uses), $0.saves + 1) }
  }

  /// A row as the last save wrote it.
  private struct Saved {
    let seq: Int
    let push: Push
    let use: String?
  }

  /// Each row's key: its id, "#n" added for the n-th repeat of one (unreadable lines share theirs).
  static func keys(_ pushes: [Push]) -> [String] {
    var seen: [String: Int] = [:]
    return pushes.map { push in
      let id = push.id ?? ""
      let count = seen[id, default: 0]
      seen[id] = count + 1
      return count == 0 ? id : "\(id)#\(count)"
    }
  }

  /// A list's rows, written against what the table held (`before`; nil: an empty table). `seq`
  /// keeps the list's order; a newest-first list counts it down from its length, so a new
  /// notification on top leaves every other row's place as it was.
  private static func write(_ db: Database, _ table: String, _ pushes: [Push], uses: [String: Ledger.Use],
                            before: (pushes: [Push], uses: [String: Ledger.Use])?, newestFirst: Bool) throws {
    let encoder = JSONEncoder()
    func seq(_ index: Int, _ count: Int) -> Int { newestFirst ? count - index : index }
    func use(_ push: Push, _ uses: [String: Ledger.Use]) -> String? { push.id.flatMap { uses[$0]?.rawValue } }
    var old: [String: Saved] = [:]
    if let before {
      for (index, key) in keys(before.pushes).enumerated() {
        let push = before.pushes[index]
        old[key] = Saved(seq: seq(index, before.pushes.count), push: push, use: use(push, before.uses))
      }
    }
    let upsert = try db.cachedStatement(sql: "INSERT OR REPLACE INTO \(table) (key, seq, id, time, use, body) VALUES (?, ?, ?, ?, ?, ?)")
    let move = try db.cachedStatement(sql: "UPDATE \(table) SET seq = ?, use = ? WHERE key = ?")
    for (index, key) in keys(pushes).enumerated() {
      let push = pushes[index]
      let place = seq(index, pushes.count)
      let used = use(push, uses)
      if let was = old.removeValue(forKey: key), was.push == push {
        if was.seq != place || was.use != used { try move.execute(arguments: [place, used, key]) }
        continue
      }
      try upsert.execute(arguments: [key, place, push.id, push.date?.timeIntervalSince1970, used, encoder.encode(push)])
    }
    let remove = try db.cachedStatement(sql: "DELETE FROM \(table) WHERE key = ?")
    for key in old.keys { try remove.execute(arguments: [key]) }
  }

  /// The kept reading with only the pushes (and captured notifications) from `since` on: enough
  /// for the first screen at any history size; `since` nil: all of it (undated ones too), which
  /// the next save then compares with. nil before the first save. The merge report (one
  /// note per statement row: 80 000 at 20 years) is not kept: the read that follows gives it.
  public func launch(since: Date? = LocalStore.lastMonth()) throws -> Reading? {
    let decoder = JSONDecoder()
    let saves = state.withLock { $0.saves }
    let reading = try pool.read { db -> Reading? in
      guard let meta = try Data.fetchOne(db, sql: "SELECT value FROM meta WHERE key = 'reading'") else { return nil }
      var reading = try decoder.decode(Reading.self, from: meta)
      let start = since?.timeIntervalSince1970
      reading.pushes = try Data.fetchAll(db, sql: "SELECT body FROM push WHERE ?1 IS NULL OR time >= ?1 ORDER BY seq", arguments: [start])
        .map { try decoder.decode(Push.self, from: $0) }
      for row in try Row.fetchAll(db, sql: "SELECT use, body FROM captured WHERE ?1 IS NULL OR time >= ?1 ORDER BY seq DESC",
                                     arguments: [start]) {
        let push = try decoder.decode(Push.self, from: row["body"] as Data)
        reading.captured.append(push)
        if let id = push.id, let use = (row["use"] as String?).flatMap(Ledger.Use.init(rawValue:)) { reading.uses[id] = use }
      }
      reading.deleted = try Data.fetchAll(db, sql: "SELECT body FROM deleted ORDER BY seq").map { try decoder.decode(Push.self, from: $0) }
      return reading
    }
    if since == nil, let reading {
      // What the store holds, unless a save landed meanwhile (then that save's reading is it).
      state.withLock { state in
        guard state.kept == nil, state.saves == saves else { return }
        state.kept = Kept(pushes: reading.pushes, captured: reading.captured, uses: reading.uses)
      }
    }
    return reading
  }
}
