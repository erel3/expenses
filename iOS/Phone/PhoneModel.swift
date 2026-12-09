import ExpensesCore
import ExpensesStore
import ExpensesUI
import Foundation
import Observation
import WidgetKit

/// The iPhone's reader. iOS gives an app no file watching in the background, so it reads when it
/// opens, when it comes back to the foreground, and right after Log Payment saved a notification.
/// Same files and the same parser as the Mac app and `just reparse`; it writes only this
/// install's own files.
@MainActor @Observable
final class PhoneModel {
  static let shared = PhoneModel()

  let feed = Feed()
  /// No notification saved by this phone yet: the app opens the capture setup.
  private(set) var needsSetup = false
  /// The container's Documents folder, once iCloud handed it over.
  @ObservationIgnored private(set) var folder: URL?
  @ObservationIgnored private var resolving: Task<Void, Never>?
  @ObservationIgnored private let reader = Reader()
  /// The last reading kept on this device: the next launch shows it at once (nil: no store, the
  /// launch waits for its read).
  @ObservationIgnored private let store = try? LocalStore()
  @ObservationIgnored private var saving: Task<Void, Never>?
  /// A read was shown: the kept history loading behind the launch is not wanted any more.
  @ObservationIgnored private var readShown = false
  @ObservationIgnored private var reads = 0
  /// The last read's notification update: Log Payment waits for it, or iOS may suspend the app
  /// before the reminders are scheduled.
  @ObservationIgnored private(set) var notifying: Task<Void, Never>?

  private init() {
    SubscriptionNotifier.listen()
    // The last reading at once (no empty screen while the first read runs, seconds on an iPhone).
    if let kept = try? store?.launch() { feed.show(kept) }
    showKeptHistory()
    feed.applyAll = { [weak self] corrections in
      // Many at once (Mark All Seen): every line written, then one read.
      self?.write { folder in for correction in corrections { try correction.append(to: ICloud.editsFile(in: folder)) } }
    }
    feed.add = { [weak self] entry in self?.write { try ICloud.append(entry.line, to: ICloud.dataFile(in: $0)) } }
    feed.changeRule = { [weak self] change in self?.write { try change.append(to: ICloud.rulesFile(in: $0)) } }
  }

  /// A correction or a typed payment: appended to this install's own file, then read again; the
  /// Mac sees it when iCloud brings the file over.
  private func write(_ body: (URL) throws -> Void) {
    guard let folder else {
      feed.problem = "Turn on iCloud Drive for Expenses first"
      return
    }
    do {
      try body(folder)
    } catch {
      feed.problem = "Cannot save the change: \(error.localizedDescription)"
      return
    }
    read()
  }

  /// Kaspi Gold statements picked in Files or shared from another app, into the container.
  /// Then reads, and adds what the merge did.
  func importStatements(_ pdfs: [URL]) async -> ImportReport {
    // Shared in before the first read found the container (the Share extension's inbox at launch).
    if folder == nil { folder = await Task.detached { ICloud.documents }.value }
    guard let folder else { return ImportReport(lines: ["Turn on iCloud Drive for Expenses first"], imported: 0, total: pdfs.count) }
    let (reports, imported) = await StatementImport.run(pdfs, into: folder)
    guard imported > 0 else { return ImportReport(lines: reports, imported: 0, total: pdfs.count) }
    await readOnce()
    return ImportReport(lines: reports + ["", MergeNote.summary(feed.report), "Settings → Statement Merge lists every match and drop."],
                        imported: imported, total: pdfs.count)
  }

  /// Reads once the container is known; the first time it is asked for off the main thread.
  func refresh() async {
    if folder == nil {
      folder = await Task.detached { ICloud.documents }.value
    }
    await readOnce()
    await notifying?.value
  }

  /// A line just saved (Log Payment, Log Expense) straight into the widget's snapshot, worked out
  /// alone: the widget is right even if iOS stops the app before the whole read that follows.
  /// Nothing here waits on iCloud or the network.
  func show(saved line: String, rules: String, folder: URL) {
    guard !feed.isSample else { return }
    let shown = Snapshot.load(from: Store.snapshotURL)
    let edits = Library.present(ICloud.files(in: folder).edits)
    guard let next = shown.adding(line, edits: edits, rules: rules, rates: RateSource.cached(base: shown.base)) else { return }
    guard (try? next.save(to: Store.snapshotURL)) != nil else { return }
    WidgetCenter.shared.reloadAllTimelines()
  }

  /// Reads in the background (the Reader, off the main thread); the screen keeps what it shows
  /// until the new reading is there.
  func read() {
    Task { await readOnce() }
  }

  /// Reads asked for while one runs (three notifications at once: a payment, its cashback, a
  /// balance) make one more read after it, not one each.
  @ObservationIgnored private var running: Task<Void, Never>?
  @ObservationIgnored private var again = false

  private func readOnce() async {
    if let running {
      again = true
      await running.value
      return
    }
    // Done is said in the same step as the last check of `again` (the main actor's): a read asked
    // for in between must not wait on a finished task and be dropped.
    let task = Task {
      repeat {
        again = false
        await readNow()
      } while again
      running = nil
    }
    running = task
    await task.value
  }

  private func readNow() async {
    // The sample reads itself; nothing real is read, shown or handed to the widget meanwhile.
    guard !feed.isSample else { return }
    guard let folder else {
      guard resolving == nil else { return }
      resolving = Task {
        folder = await Task.detached { ICloud.documents }.value
        resolving = nil
        if folder == nil {
          feed.problem = "Turn on iCloud Drive for Expenses (Settings → your name → iCloud → Saved to iCloud)"
        } else {
          await readNow()
        }
      }
      return
    }
    reads += 1
    feed.isReading = true
    defer {
      reads -= 1
      feed.isReading = reads > 0
    }
    // Notifications Log Payment kept while iCloud was out of reach go in first.
    do {
      try await Task.detached {
        let rules = ICloud.files(in: folder).rules
        try PendingLines.move(into: folder, rules: (try? Library.read(rules)) ?? Library.present(rules))
      }.value
    } catch {
      feed.problem = "Cannot save the notifications kept on this iPhone yet: \(error.localizedDescription)"
    }
    let outcome: Reader.Outcome
    do {
      outcome = try await reader.read(folder)
    } catch {
      feed.problem = error.localizedDescription
      return
    }
    needsSetup = !outcome.files.data.contains { file in
      let name = file.lastPathComponent
      return name.hasPrefix("\(ICloud.device)-") || (name.hasPrefix("notes-") && name.contains("-\(ICloud.device)-"))
    }
    feed.updated = .now
    if let reading = outcome.reading {
      // What the screens look up, made here off the main thread (seconds' worth at 20 years).
      let overview = await Task.detached(priority: .userInitiated) { Overview(reading) }.value
      readShown = true
      feed.show(reading, overview: overview)
      feed.teacher = Teacher(loaded: outcome.loaded)
      keep(reading)
    } else if feed.teacher == nil {
      feed.teacher = Teacher(loaded: outcome.loaded)
    }
    // Nothing captured yet is no problem: Payments says what to do.
    feed.problem = nil
    handToWidget(feed.pushes)
    notify()
  }

  /// Launch shows two months at once; the rest of the kept history follows from the store
  /// (seconds at 20 years, well before the read has gone through every file), unless the read
  /// is already there.
  private func showKeptHistory() {
    guard let store else { return }
    Task {
      let kept = await Task.detached(priority: .userInitiated) { () -> (Reading, Overview)? in
        guard let reading = try? store.launch(since: nil) else { return nil }
        return (reading, Overview(reading))
      }.value
      if let (reading, overview) = kept, !readShown { feed.show(reading, overview: overview) }
    }
  }

  /// Saved off the main thread (seconds at 20 years), one after another: an older reading never
  /// lands after a newer one.
  private func keep(_ reading: Reading) {
    guard let store else { return }
    saving = Task.detached(priority: .utility) { [previous = saving] in
      await previous?.value
      try? store.save(reading)
    }
  }

  /// As on the Mac: the heartbeat is written every read, a reload is asked for only when the
  /// payments changed or the widget was showing stale numbers.
  private func handToWidget(_ pushes: [Push]) {
    let snapshot = Snapshot(pushes: pushes, subscriptions: feed.subscriptions, categories: feed.categoryList, base: feed.base)
    let shown = Snapshot.load(from: Store.snapshotURL)
    do {
      try snapshot.save(to: Store.snapshotURL)
      if snapshot.differs(from: shown) { WidgetCenter.shared.reloadAllTimelines() }
    } catch {
      feed.problem = "Cannot hand payments to the widget: \(error.localizedDescription)"
    }
  }

  /// Subscription notifications (when this device has them on) follow every read: a missing charge
  /// depends on the day, not only on the files.
  private func notify() {
    let subscriptions = feed.subscriptions
    notifying = Task { await SubscriptionNotifier.update(subscriptions) }
  }
}
