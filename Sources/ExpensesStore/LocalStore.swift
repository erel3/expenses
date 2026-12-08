import ExpensesCore
import Foundation
import GRDB

/// The last reading, kept on this device: what the app shows at launch before its first read, and
/// (next) what the screens query instead of holding every payment. Derived data only: never in
/// iCloud (the files there stay the truth), never in backups; any read rebuilds it, so a schema
/// change simply starts it over. Only the app writes it; the widget keeps `snapshot.json`.
public final class LocalStore: Sendable {
  let pool: DatabasePool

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
    return migrator
  }

  /// The start of last month: what a launch shows first (this month and the one before, as the
  /// widget's snapshot).
  public static func lastMonth(_ now: Date = .now, calendar: Calendar = .current) -> Date {
    let month = calendar.dateInterval(of: .month, for: now)?.start ?? now
    return calendar.date(byAdding: .month, value: -1, to: month) ?? month
  }

  /// Replaces what is kept with this reading, in one transaction: a launch never sees half of one.
  /// ponytail: whole replace per changed read (4 s at 20 years, off the main thread, after the
  /// screen already shows the reading); a diff by (id, seq) if it shows up in a profile.
  public func save(_ reading: Reading) throws {
    let encoder = JSONEncoder()
    var rest = reading
    rest.pushes = []
    rest.captured = []
    rest.deleted = []
    rest.uses = [:]
    rest.report = []
    let meta = try encoder.encode(rest)
    try pool.write { db in
      try db.execute(sql: "DELETE FROM push; DELETE FROM captured; DELETE FROM deleted")
      for (table, pushes) in [("push", reading.pushes), ("captured", reading.captured)] {
        let insert = try db.cachedStatement(sql: "INSERT INTO \(table) (seq, id, time, use, body) VALUES (?, ?, ?, ?, ?)")
        for (seq, push) in pushes.enumerated() {
          let use = table == "captured" ? push.id.flatMap { reading.uses[$0]?.rawValue } : nil
          try insert.execute(arguments: [seq, push.id, push.date?.timeIntervalSince1970, use, encoder.encode(push)])
        }
      }
      let deleted = try db.cachedStatement(sql: "INSERT INTO deleted (seq, body) VALUES (?, ?)")
      for (seq, push) in reading.deleted.enumerated() { try deleted.execute(arguments: [seq, encoder.encode(push)]) }
      try db.execute(sql: "INSERT OR REPLACE INTO meta (key, value) VALUES ('reading', ?)", arguments: [meta])
    }
  }

  /// The kept reading with only the pushes (and captured notifications) from `since` on: enough
  /// for the first screen at any history size; nil before the first save. The merge report (one
  /// note per statement row: 80 000 at 20 years) is not kept: the read that follows gives it.
  public func launch(since: Date = LocalStore.lastMonth()) throws -> Reading? {
    let decoder = JSONDecoder()
    return try pool.read { db -> Reading? in
      guard let meta = try Data.fetchOne(db, sql: "SELECT value FROM meta WHERE key = 'reading'") else { return nil }
      var reading = try decoder.decode(Reading.self, from: meta)
      let start = since.timeIntervalSince1970
      reading.pushes = try Data.fetchAll(db, sql: "SELECT body FROM push WHERE time >= ? ORDER BY seq", arguments: [start])
        .map { try decoder.decode(Push.self, from: $0) }
      for row in try Row.fetchAll(db, sql: "SELECT use, body FROM captured WHERE time >= ? ORDER BY seq", arguments: [start]) {
        let push = try decoder.decode(Push.self, from: row["body"] as Data)
        reading.captured.append(push)
        if let id = push.id, let use = (row["use"] as String?).flatMap(Ledger.Use.init(rawValue:)) { reading.uses[id] = use }
      }
      reading.deleted = try Data.fetchAll(db, sql: "SELECT body FROM deleted ORDER BY seq").map { try decoder.decode(Push.self, from: $0) }
      return reading
    }
  }
}
