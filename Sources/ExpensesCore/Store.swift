import Foundation
#if os(iOS)
import UIKit
#else
import IOKit
#endif

/// Where the payments are: the app's own iCloud container, `Documents/`. `notes-<yyyy-mm>-<device>-<id>.json`
/// hold what that install captured (Log Payment) or typed (Add Expense) that month,
/// `edits-<yyyy>-<device>-<id>.json` its corrections, `rules-<device>-<id>.json` its rules,
/// `kaspi-…` / `freedom-<from>_<to>-<id>.json` the statements it imported. Files of older names
/// (`<device>-<year>-<id>.json`, `edits-<device>-<id>.json`, the Shortcuts-era ones without an id)
/// are no longer written and stay read. Every file has one writer, which only appends; `<id>`
/// keeps two iPhones, or a reinstall, from ever writing the same file.
public enum ICloud {
  public static let containerID = "iCloud.com.akim.expenses"

  /// The container's Documents folder; nil while iCloud Drive is off for the app. The first call
  /// may wait while iCloud sets the container up: make it off the main thread.
  public static var documents: URL? {
    FileManager.default.url(forUbiquityContainerIdentifier: containerID)?.appending(path: "Documents")
  }

  #if os(iOS)
  public static let device = "iPhone"
  #else
  public static let device = "Mac"
  #endif

  /// This install's id: 6 hex characters made once. Kept in this device's Keychain, which outlives
  /// a reinstall (TestFlight over a test build, the App Store over TestFlight: seen 2026-12-08, the
  /// cleared settings made a new id and new files) and never travels: not synced, not restored
  /// onto another device. Also in UserDefaults, beside the device it was made on, for when the
  /// Keychain cannot be read: a backup restored onto another iPhone (or Migration Assistant onto
  /// another Mac) brings the settings along, the device no longer matches, so that copy makes its
  /// own id and the two never write one file. Device unknown (an iPhone locked since restart):
  /// the kept id.
  public static var installID: String { installID(device: deviceIdentity(), defaults: .standard, keychain: .device) }

  static func installID(device: String?, defaults: UserDefaults, keychain: KeychainSlot) -> String {
    switch keychain.read() {
    case .found(let id):
      defaults.set(id, forKey: "installID")
      if let device { defaults.set(device, forKey: "installDevice") }
      return id
    case .none:
      let id = installID(device: device, defaults: defaults)
      keychain.write(id)
      return id
    case .unavailable:
      // ponytail: locked since restart with the settings cleared too (a reinstall never opened
      // unlocked) makes a stray id for that while; its files are read like any other.
      return installID(device: device, defaults: defaults)
    }
  }

  static func installID(device: String?, defaults: UserDefaults) -> String {
    if let id = defaults.string(forKey: "installID") {
      let madeOn = defaults.string(forKey: "installDevice")
      guard let device, madeOn != device else { return id }
      if madeOn == nil {  // made before the device was kept: this is that device
        defaults.set(device, forKey: "installDevice")
        return id
      }
    }
    let id = String(UUID().uuidString.prefix(6)).lowercased()
    defaults.set(id, forKey: "installID")
    defaults.set(device, forKey: "installDevice")
    return id
  }

  /// This device, never carried over by a backup: the vendor id on the iPhone, the hardware UUID
  /// on the Mac.
  static func deviceIdentity() -> String? {
    #if os(iOS)
    return UIDevice.current.identifierForVendor?.uuidString
    #else
    let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
    defer { IOObjectRelease(service) }
    return IORegistryEntryCreateCFProperty(service, "IOPlatformUUID" as CFString, kCFAllocatorDefault, 0)?
      .takeRetainedValue() as? String
    #endif
  }

  /// What this install captures and types this month: iCloud sends a file whole on every change,
  /// so a month's file keeps that small. Older names (`<device>-<year>-<id>.json`, the
  /// Shortcuts-era ones) are no longer written and read as they are, for good.
  public static func dataFile(in folder: URL, now: Date = .now, calendar: Calendar = .current, id: String = installID) -> URL {
    let month = calendar.dateComponents([.year, .month], from: now)
    return folder.appending(path: String(format: "notes-%04d-%02d-%@-%@.json", month.year ?? 0, month.month ?? 0, device, id))
  }

  /// This install's corrections this year (older ones: `edits-<device>-<id>.json`).
  public static func editsFile(in folder: URL, now: Date = .now, calendar: Calendar = .current, id: String = installID) -> URL {
    folder.appending(path: "edits-\(calendar.component(.year, from: now))-\(device)-\(id).json")
  }

  /// This install's own rules and rule switches.
  public static func rulesFile(in folder: URL, id: String = installID) -> URL {
    folder.appending(path: "rules-\(device)-\(id).json")
  }

  public struct Files: Equatable, Sendable {
    public var data: [URL]
    public var edits: [URL]
    public var rules: [URL] = []
  }

  /// What to read: every data file (captures, typed entries, statements, the migrated copies) and
  /// every edits file, every rules file. A file iCloud evicted shows as ".<name>.icloud" and counts under its real
  /// name, so it can be asked for.
  public static func files(in folder: URL) -> Files {
    let names = names(in: folder).filter { $0.hasSuffix(".json") && $0 != "upload.json" }
    return Files(
      data: names.filter { !$0.hasPrefix("edits-") && !$0.hasPrefix("rules-") }.map { folder.appending(path: $0) },
      edits: names.filter { $0.hasPrefix("edits-") }.map { folder.appending(path: $0) },
      rules: names.filter { $0.hasPrefix("rules-") }.map { folder.appending(path: $0) }
    )
  }

  /// One line at the end of `file` (made with its folder when missing), in a coordinated write:
  /// iCloud may be replacing the file at that moment. The only way this app writes data.
  /// A file iCloud has not brought down (a reinstall, an evicted file) is never written over: the
  /// line goes to a spare file beside it, and the file is asked for, for the next line. A last
  /// line left torn (the app stopped mid-write) gets its end first, so the new line stays whole.
  public static func append(_ line: String, to file: URL) throws {
    var target = file
    var spare = 0
    while isPlaceholder(target) {
      try? FileManager.default.startDownloadingUbiquitousItem(at: target)
      spare += 1
      target = spareFile(file, spare)
    }
    var failure: Error?
    var coordination: NSError?
    let data = Data((line + "\n").utf8)
    NSFileCoordinator().coordinate(writingItemAt: target, options: .forMerging, error: &coordination) { url in
      do {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: url.path) {
          try data.write(to: url, options: .atomic)
          return
        }
        let handle = try FileHandle(forUpdating: url)
        defer { try? handle.close() }
        let end = try handle.seekToEnd()
        if end > 0 {
          try handle.seek(toOffset: end - 1)
          if try handle.read(upToCount: 1) != Data([0x0A]) { try handle.write(contentsOf: Data([0x0A])) }
        }
        try handle.write(contentsOf: data)
      } catch {
        failure = error
      }
    }
    if let error = coordination ?? failure { throw error }
  }

  /// Only iCloud's stand-in (".<name>.icloud") is there: the file itself is not downloaded.
  static func isPlaceholder(_ file: URL) -> Bool {
    let manager = FileManager.default
    let standIn = file.deletingLastPathComponent().appending(path: ".\(file.lastPathComponent).icloud")
    return !manager.fileExists(atPath: file.path) && manager.fileExists(atPath: standIn.path)
  }

  /// "notes-2026-12-iPhone-7f3a9c.json" -> "notes-2026-12-iPhone-spare1-7f3a9c.json": still this
  /// install's (it ends in its id), so only this install writes and purges it.
  static func spareFile(_ file: URL, _ number: Int) -> URL {
    let name = file.deletingPathExtension().lastPathComponent
    let cut = name.lastIndex(of: "-") ?? name.endIndex
    let spare = "\(name[..<cut])-spare\(number)\(name[cut...])"
    return file.deletingLastPathComponent().appending(path: spare + "." + file.pathExtension)
  }

  /// Rewrites one of this install's own files in a single coordinated write: read, `transform`,
  /// write, with no append slipping in between. `transform` returns nil to leave the file alone.
  /// Only the purge uses it (deleted lines and stored security codes out of the text).
  public static func rewrite(_ file: URL, _ transform: (String) throws -> String?) throws {
    var failure: Error?
    var coordination: NSError?
    NSFileCoordinator().coordinate(writingItemAt: file, options: .forReplacing, error: &coordination) { url in
      do {
        let text = try String(contentsOf: url, encoding: .utf8)
        guard let new = try transform(text) else { return }
        try Data(new.utf8).write(to: url, options: .atomic)
      } catch {
        failure = error
      }
    }
    if let error = coordination ?? failure { throw error }
  }

  /// The folder's names, listed inside a coordinated read of the folder: iCloud brings the listing
  /// up to date first. A plain listing on the iPhone missed files another device had just added
  /// (the 7 statements imported on the Mac, 2026-11-25), so the app showed none of them.
  static func names(in folder: URL) -> [String] {
    var names: [String] = []
    var coordination: NSError?
    NSFileCoordinator().coordinate(readingItemAt: folder, options: [.immediatelyAvailableMetadataOnly], error: &coordination) { url in
      names = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
    }
    if coordination != nil { names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] }
    return Set(names.map { name in
      name.hasPrefix(".") && name.hasSuffix(".icloud") ? String(name.dropFirst().dropLast(".icloud".count)) : name
    }).sorted()
  }
}

/// What the app hands the sandboxed widget through the App Group container: the payments of this
/// month and the last one, so the widget computes today and this month itself and a new day or
/// month needs no app.
public struct Snapshot: Codable, Equatable, Sendable {
  public var payments: [Push]
  /// When the app last read the phone's file, changed or not: a heartbeat. The widget dims and
  /// says so when it is old, because the app stopped (quit, crashed, not started at login) and the
  /// payments it shows may be missing new ones. Nil when no app ever wrote one.
  public var updated: Date?
  /// The subscriptions still charging, coming next first: the widget's "Next:" line.
  public var subscriptions: [Subscription]
  /// Each category's look: the widget draws it as the app does.
  public var categories: [ExpenseCategory] = []
  /// What the payments' values are in.
  public var base = Currency.tenge

  /// How old `updated` may get before the widget calls its numbers stale. The Mac app re-reads
  /// every 15 minutes and on wake, so twice that plus slack never fires while it runs. The iPhone
  /// app reads only when opened or when Log Payment saves a notification, so a quiet afternoon
  /// is normal there: a day.
  #if os(iOS)
  public static let staleAfter: TimeInterval = 24 * 3600
  #else
  public static let staleAfter: TimeInterval = 45 * 60
  #endif

  public init(payments: [Push] = [], updated: Date? = nil, subscriptions: [Subscription] = [], categories: [ExpenseCategory] = []) {
    self.payments = payments
    self.updated = updated
    self.subscriptions = subscriptions
    self.categories = categories
  }

  /// This snapshot with one line just saved (Log Payment, a typed payment) worked out alone, so
  /// the widget follows at once, before a whole read and even when the system stops the app ahead
  /// of one. Rules and corrections apply; a payment already there, or a bank repeat of one within
  /// a minute, changes nothing; statement folds and the rest come with the next read. nil: nothing
  /// to show (not a payment, hidden, a repeat).
  public func adding(_ line: String, edits: String, rules: String, rates: MonthlyRates, now: Date = .now) -> Snapshot? {
    guard var push = Parser().reparse(line, edits: edits, rules: rules, now: now).first, push.isPayment, !push.isHidden,
          let id = push.id, let date = push.date else { return nil }
    let repeated = payments.contains { shown in
      shown.id == id || (push.app != "Manual" && shown.app == push.app && shown.title == push.title && shown.subtitle == push.subtitle
        && shown.body == push.body && abs((shown.date ?? .distantPast).timeIntervalSince(date)) < 60)
    }
    if repeated { return nil }
    if base != Currency.tenge { push = Converter.convert([push], to: base, rates: rates).first ?? push }
    var next = self
    next.payments.append(push)
    return next
  }

  /// A snapshot written before subscriptions were handed over still reads.
  public init(from decoder: Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    payments = try values.decode([Push].self, forKey: .payments)
    updated = try values.decodeIfPresent(Date.self, forKey: .updated)
    subscriptions = try values.decodeIfPresent([Subscription].self, forKey: .subscriptions) ?? []
    categories = try values.decodeIfPresent([ExpenseCategory].self, forKey: .categories) ?? []
    base = try values.decodeIfPresent(String.self, forKey: .base) ?? Currency.tenge
  }

  /// The soonest charge still ahead (`today`: "2026-12-07"), nil when none.
  public func nextCharge(today: String) -> Subscription? {
    subscriptions.filter { $0.next >= today }.min { $0.next < $1.next }
  }

  /// This month's and last month's payments from every push, and the subscriptions not stopped.
  public init(pushes: [Push], subscriptions: [Subscription] = [], categories: [ExpenseCategory] = [],
              base: String = Currency.tenge, now: Date = .now, calendar: Calendar = .current) {
    let month = Month(now, calendar: calendar)
    let keep: Set<Month> = [month, month.previous]
    self.init(payments: Ledger.payments(pushes).filter { push in
      push.date.map { keep.contains(Month($0, calendar: calendar)) } ?? false
    }, updated: now, subscriptions: subscriptions.filter { !$0.isStopped })
    self.base = base
    self.categories = categories.filter { $0.symbol != nil || $0.color != nil }.map { ExpenseCategory(name: $0.name, symbol: $0.symbol, color: $0.color) }
  }

  /// Whether the widget must redraw for this snapshot after `shown`: anything it draws changed, or
  /// the one shown went stale (the heartbeat alone moves every read and is no reason).
  public func differs(from shown: Snapshot) -> Bool {
    payments != shown.payments || subscriptions != shown.subscriptions || base != shown.base
      || categories != shown.categories || shown.isStale()
  }

  public func isStale(now: Date = .now) -> Bool {
    guard let updated else { return true }
    return now.timeIntervalSince(updated) > Snapshot.staleAfter
  }

  /// Missing or unreadable reads as empty: the widget then shows zeroes, never an error.
  public static func load(from url: URL) -> Snapshot {
    guard let data = try? Data(contentsOf: url) else { return Snapshot() }
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    // A snapshot an older app wrote holds the amounts as `kzt`: read until the app writes anew
    // (seen 2026-12-07: the updated widget showed 0 ₸ until the app was opened).
    decoder.keyDecodingStrategy = Parser.decoder.keyDecodingStrategy
    return (try? decoder.decode(Snapshot.self, from: data)) ?? Snapshot()
  }

  public func save(to url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    encoder.dateEncodingStrategy = .iso8601
    try encoder.encode(self).write(to: url, options: .atomic)
  }
}

public enum Store {
  /// iOS accepts only the `group.` form; the Mac app predates the iPhone and keeps its team-prefixed
  /// group (both are fine on macOS for a Developer ID app).
  #if os(iOS)
  public static let appGroup = "group.com.akim.expenses"
  #else
  public static let appGroup = "73R36N2A46.com.akim.expenses"
  #endif

  /// Only the signed app and widget touch this folder: macOS 15+ asks the user before an unsigned
  /// process reads another app's group container. `containerURL` returns a path even without the
  /// entitlement, so its result never says whether the group works.
  public static var directory: URL {
    FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
      ?? URL(filePath: NSHomeDirectory()).appending(path: "Library/Group Containers/\(appGroup)")
  }

  public static var snapshotURL: URL { directory.appendingPathComponent("snapshot.json") }
}

/// "Open Add Expense", asked by the Control Center control: a time in the app group, taken once by
/// the app when it comes up. Fresh for a minute, so a stale request never opens the form later.
public enum AddRequest {
  static let key = "addExpenseRequested"

  public static func post(at date: Date = .now, defaults: UserDefaults? = UserDefaults(suiteName: Store.appGroup)) {
    defaults?.set(date.timeIntervalSince1970, forKey: key)
  }

  /// Whether a request of the last minute waits; clears it.
  public static func take(at date: Date = .now, defaults: UserDefaults? = UserDefaults(suiteName: Store.appGroup)) -> Bool {
    guard let defaults, let asked = defaults.object(forKey: key) as? Double else { return false }
    defaults.removeObject(forKey: key)
    return date.timeIntervalSince1970 - asked < 60
  }
}
