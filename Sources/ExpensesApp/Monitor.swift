import AppKit
import ExpensesCore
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
  private let parser: Result<Parser, Error>
  private var presenter: Presenter?
  private var timer: Timer?
  private var lastLoaded: Loaded?
  private var lastSnapshot: Snapshot?

  init() {
    parser = Result { try Parser() }
  }

  /// The container is asked for off the main thread: the first time, iCloud may take a while.
  func start() {
    feed.apply = { [weak self] correction in self?.apply(correction) }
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
  func apply(_ correction: Correction) {
    write { try correction.append(to: ICloud.editsFile(in: $0)) }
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
    guard let folder else { return }
    do {
      try body(folder)
      read()
    } catch {
      feed.problem = "Cannot save the change: \(error.localizedDescription)"
    }
  }

  /// Kaspi Gold statements (PDF) into the Expenses folder, then read again. One line per file.
  func importStatements(_ pdfs: [URL]) -> [String] {
    guard case .success(let parser) = parser else { return ["parse.js is missing"] }
    guard let folder else { return ["iCloud Drive is off for Expenses"] }
    let reports = pdfs.map { pdf in
      do {
        let result = try StatementImport.run(pdf, parser: parser, into: folder)
        return "\(pdf.lastPathComponent): \(result.rows) rows, \(result.from) to \(result.to)"
      } catch {
        return "\(pdf.lastPathComponent): \(error.localizedDescription)"
      }
    }
    read()
    return reports
  }

  func read() {
    guard let folder else { return }
    let parser: Parser
    switch self.parser {
    case .success(let value): parser = value
    case .failure(let error):
      feed.problem = "\(error)"
      return
    }
    let files = ICloud.files(in: folder)
    guard !files.data.isEmpty else {
      feed.problem = "No payments yet: add one, or set up automatic capture on the iPhone"
      return
    }
    // One reparseLines over all files together, as reparse.mjs does: the duplicate rule, the
    // corrections and the numbers stay the same as `just reparse`.
    let loaded: Loaded
    do {
      loaded = try Library.load(files, presenter: presenter)
    } catch {
      feed.problem = error.localizedDescription
      return
    }
    feed.updated = .now
    guard loaded != lastLoaded else {
      feed.problem = nil
      handToWidget(feed.pushes)  // the heartbeat
      notify()
      return
    }
    do {
      let pushes = try parser.reparse(loaded.data, edits: loaded.edits, rules: loaded.rules)
      lastLoaded = loaded
      feed.pushes = pushes
      feed.categories = parser.categories(edits: loaded.edits)
      feed.subscriptions = (try? parser.subscriptions()) ?? []
      feed.captured = (try? parser.captured(loaded.data, rules: loaded.rules)) ?? []
      feed.rules = (try? parser.rules(loaded.rules)) ?? []
      feed.teacher = Teacher(parser: parser, loaded: loaded)
      feed.problem = nil
      handToWidget(pushes)
      notify()
    } catch {
      feed.problem = "\(error)"
    }
  }

  /// Written on every read, so `updated` beats while the app runs. WidgetKit rations reloads: one
  /// is asked for only when the payments changed, or when the widget was showing stale numbers;
  /// otherwise the widget picks the new stamp up on its own timeline.
  private func handToWidget(_ pushes: [Push]) {
    let snapshot = Snapshot(pushes: pushes, subscriptions: feed.subscriptions)
    do {
      let shown = lastSnapshot ?? Snapshot.load(from: Store.snapshotURL)
      try snapshot.save(to: Store.snapshotURL)
      lastSnapshot = snapshot
      if snapshot.payments != shown.payments || snapshot.subscriptions != shown.subscriptions || shown.isStale() { WidgetCenter.shared.reloadAllTimelines() }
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
