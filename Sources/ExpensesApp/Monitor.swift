import AppKit
import ExpensesCore
import ExpensesStore
import ExpensesUI
import Foundation
import WidgetKit

/// Reads every file in the app's iCloud container whenever one changes, keeps the window's feed,
/// and hands the widget this month's and last month's payments through the App Group container.
///
/// Writes only this install's own files (corrections, typed payments, imported statements).
/// iCloud replaces files on every sync, so a vnode watcher would lose them; an NSFilePresenter on
/// the folder follows its items instead, and a 15-minute timer plus a re-read on wake cover a
/// missed notice.
@MainActor
final class Monitor {
  let feed = Feed()
  /// The container's Documents folder, once iCloud has handed it over; nil while iCloud is off.
  private var folder: URL?
  private let reader = Reader()
  /// The last reading kept on this device: the next launch shows it at once (nil: no store, the
  /// launch waits for its read).
  private let store = try? LocalStore()
  private var saving: Task<Void, Never>?
  /// A read was shown: the kept history loading behind the launch is not wanted any more.
  private var readShown = false
  private var presenter: Presenter?
  private var timer: Timer?
  private var lastSnapshot: Snapshot?
  private var reads = 0
  /// Readings counted as they come from the Reader (in order): only the latest is shown.
  private var readSerial = 0

  init() {
    SubscriptionNotifier.listen()
    // The last reading at once; the first read replaces it.
    if let kept = try? store?.launch() { feed.show(kept) }
    showKeptHistory()
  }

  /// The container is asked for off the main thread: the first time, iCloud may take a while.
  func start() {
    feed.applyAll = { [weak self] corrections in self?.apply(corrections) }
    feed.add = { [weak self] entry in self?.add(entry) }
    feed.changeRule = { [weak self] change in self?.changeRule(change) }
    // A newly installed widget has no timeline until its app asks for one.
    WidgetCenter.shared.reloadAllTimelines()
    Task {
      let folder = await Task.detached { ICloud.documents }.value
      guard let folder else {
        feed.problem = "Turn on iCloud Drive for Expenses (System Settings → Apple Account → iCloud)"
        return
      }
      watch(folder)
    }
  }

  private func watch(_ folder: URL) {
    self.folder = folder
    let presenter = Presenter(url: folder) { [weak self] in
      Task { @MainActor in self?.read() }
    }
    NSFileCoordinator.addFilePresenter(presenter)
    self.presenter = presenter
    timer = Timer.scheduledTimer(withTimeInterval: 15 * 60, repeats: true) { [weak self] _ in
      Task { @MainActor in self?.read() }
    }
    timer?.tolerance = 60
    NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
      Task { @MainActor in self?.read() }
    }
    read()
  }

  /// A correction from the window: appended to this install's edits file, then read again so the
  /// window, the widget and the iPhone (through iCloud) all see it.
  func apply(_ corrections: [Correction]) {
    write { folder in
      // Many at once (Mark All Seen): every line written, then one read.
      for correction in corrections { try correction.append(to: ICloud.editsFile(in: folder)) }
    }
  }

  /// A rule added, changed, switched or deleted: appended to this install's rules file.
  func changeRule(_ change: RuleChange) {
    write { try change.append(to: ICloud.rulesFile(in: $0)) }
  }

  /// A payment typed in the window: appended to this install's data file.
  func add(_ entry: ManualEntry) {
    write { try ICloud.append(entry.line, to: ICloud.dataFile(in: $0)) }
  }

  private func write(_ body: (URL) throws -> Void) {
    guard let folder else {
      // Never dropped without a word (a payment typed during launch, iCloud off).
      feed.problem = "Cannot save yet: the iCloud folder is not ready. Check that iCloud Drive is on, then try again."
      return
    }
    do {
      try body(folder)
      read()
    } catch {
      feed.problem = "Cannot save the change: \(error.localizedDescription)"
    }
  }

  /// Bank statements (PDF) into the Expenses folder, then read again. One line per file.
  /// Then reads, and adds what the merge did.
  func importStatements(_ pdfs: [URL]) async -> ImportReport {
    guard let folder else { return ImportReport(lines: ["iCloud Drive is off for Expenses"], imported: 0, total: pdfs.count) }
    var imported = 0
    let reports = pdfs.map { pdf in
      do {
        let result = try StatementImport.run(pdf, into: folder)
        imported += 1
        return "\(pdf.lastPathComponent): \(result.rows) rows, \(result.from) to \(result.to)"
      } catch {
        return "\(pdf.lastPathComponent): \(error.localizedDescription)"
      }
    }
    guard imported > 0 else { return ImportReport(lines: reports, imported: 0, total: pdfs.count) }
    await readNow()
    return ImportReport(lines: reports + ["", MergeNote.summary(feed.report), "Settings → Statement Merge lists every match and drop."],
                        imported: imported, total: pdfs.count)
  }

  /// Reads in the background (the Reader, off the main thread); the window keeps what it shows
  /// until the new reading is there.
  func read() {
    Task { await readNow() }
  }

  private func readNow() async {
    // The sample reads itself; nothing real is read, shown or handed to the widget meanwhile.
    guard let folder, !feed.isSample else { return }
    reads += 1
    feed.isReading = true
    defer {
      reads -= 1
      feed.isReading = reads > 0
    }
    // One reparseLines over all files together, as reparse.mjs does: the duplicate rule, the
    // corrections and the numbers stay the same as `just reparse`.
    let outcome: Reader.Outcome
    do {
      outcome = try await reader.read(folder)
    } catch {
      feed.problem = error.localizedDescription
      return
    }
    feed.updated = .now
    // Nothing captured yet is no problem: Payments says what to do.
    feed.problem = nil
    guard !outcome.files.data.isEmpty else {
      handToWidget([])  // a new Mac: the widget shows nothing spent, not "open Expenses"
      return
    }
    if let reading = outcome.reading {
      // What the screens look up, made here off the main thread (seconds' worth at 20 years).
      readSerial += 1
      let serial = readSerial
      let overview = await Task.detached(priority: .userInitiated) { Overview(reading) }.value
      // An older reading whose overview took longer never covers a newer one.
      guard serial == readSerial else { return }
      readShown = true
      feed.show(reading, overview: overview)
      feed.teacher = Teacher(loaded: outcome.loaded)
      keep(reading)
    } else if feed.teacher == nil {
      feed.teacher = Teacher(loaded: outcome.loaded)
    }
    feed.problem = nil
    handToWidget(feed.pushes)  // also the heartbeat when nothing changed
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

  /// Written on every read, so `updated` beats while the app runs. WidgetKit rations reloads: one
  /// is asked for only when the payments changed, or when the widget was showing stale numbers;
  /// otherwise the widget picks the new stamp up on its own timeline.
  private func handToWidget(_ pushes: [Push]) {
    let snapshot = Snapshot(pushes: pushes, subscriptions: feed.subscriptions, categories: feed.categoryList, base: feed.base)
    do {
      let shown = lastSnapshot ?? Snapshot.load(from: Store.snapshotURL)
      try snapshot.save(to: Store.snapshotURL)
      lastSnapshot = snapshot
      if snapshot.differs(from: shown) { WidgetCenter.shared.reloadAllTimelines() }
    } catch {
      feed.problem = "Cannot hand payments to the widget: \(error.localizedDescription)"
    }
  }

  /// Subscription notifications (when this device has them on) follow every read: a missing charge
  /// depends on the day, not only on the files.
  private func notify() {
    let subscriptions = feed.subscriptions
    Task { await SubscriptionNotifier.update(subscriptions) }
  }
}

/// Tells the monitor when iCloud changed, replaced or delivered a file in the container, or one
/// just appeared.
private final class Presenter: NSObject, NSFilePresenter, @unchecked Sendable {
  let presentedItemURL: URL?
  let presentedItemOperationQueue = OperationQueue()
  private let changed: @Sendable () -> Void

  init(url: URL, changed: @escaping @Sendable () -> Void) {
    presentedItemURL = url
    self.changed = changed
    presentedItemOperationQueue.maxConcurrentOperationCount = 1
  }

  func presentedItemDidChange() { changed() }
  func presentedSubitemDidChange(at url: URL) { changed() }
  func presentedSubitemDidAppear(at url: URL) { changed() }
  func presentedItemDidGain(_ version: NSFileVersion) { changed() }
  func presentedItemDidResolveConflict(_ version: NSFileVersion) { changed() }
  func accommodatePresentedItemDeletion(completionHandler: @escaping @Sendable (Error?) -> Void) {
    changed()
    completionHandler(nil)
  }
}
