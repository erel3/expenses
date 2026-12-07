import ExpensesCore
import ExpensesUI
import Foundation
import Observation
import WidgetKit

/// The iPhone's reader. iOS gives an app no file watching in the background, so it reads when it
/// opens, when it comes back to the foreground, and right after Log Payment saved a notification.
/// Same files and the same parse.js as the Mac app and `just reparse`; it writes only this
/// install's own files.
@MainActor @Observable
final class PhoneModel {
  static let shared = PhoneModel()

  let feed = Feed()
  /// No notification saved by this phone yet: the app opens the capture setup.
  private(set) var needsSetup = false
  /// The container's Documents folder, once iCloud handed it over.
  @ObservationIgnored private var folder: URL?
  @ObservationIgnored private var resolving: Task<Void, Never>?
  @ObservationIgnored private let parser: Result<Parser, Error> = Result { try Parser() }
  @ObservationIgnored private var lastLoaded: Loaded?
  /// The last read's notification update: Log Payment waits for it, or iOS may suspend the app
  /// before the reminders are scheduled.
  @ObservationIgnored private(set) var notifying: Task<Void, Never>?

  private init() {
    feed.apply = { [weak self] correction in self?.write { try correction.append(to: ICloud.editsFile(in: $0)) } }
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
  func importStatements(_ pdfs: [URL]) -> String {
    guard case .success(let parser) = parser else { return "parse.js is missing" }
    guard let folder else { return "Turn on iCloud Drive for Expenses first" }
    let reports = pdfs.map { pdf in
      let scoped = pdf.startAccessingSecurityScopedResource()
      defer { if scoped { pdf.stopAccessingSecurityScopedResource() } }
      do {
        let result = try StatementImport.run(pdf, parser: parser, into: folder)
        return "\(result.rows) rows, \(result.from) to \(result.to)"
      } catch {
        return "\(pdf.lastPathComponent): \(error.localizedDescription)"
      }
    }
    lastLoaded = nil
    read()
    return reports.joined(separator: "\n")
  }

  /// Reads once the container is known; the first time it is asked for off the main thread.
  func refresh() async {
    if folder == nil {
      folder = await Task.detached { ICloud.documents }.value
    }
    read()
    await notifying?.value
  }

  func read() {
    guard let folder else {
      guard resolving == nil else { return }
      resolving = Task {
        folder = await Task.detached { ICloud.documents }.value
        resolving = nil
        if folder == nil {
          feed.problem = "Turn on iCloud Drive for Expenses (Settings → your name → iCloud → Saved to iCloud)"
        } else {
          read()
        }
      }
      return
    }
    let parser: Parser
    switch self.parser {
    case .success(let value): parser = value
    case .failure(let error):
      feed.problem = "\(error)"
      return
    }
    let files = ICloud.files(in: folder)
    needsSetup = !files.data.contains { $0.lastPathComponent.hasPrefix("\(ICloud.device)-") }
    let loaded: Loaded
    do {
      loaded = try Library.load(files)
    } catch {
      feed.problem = error.localizedDescription
      return
    }
    feed.updated = .now
    do {
      if loaded != lastLoaded {
        feed.pushes = try parser.reparse(loaded.data, edits: loaded.edits, rules: loaded.rules)
        feed.categories = parser.categories(edits: loaded.edits)
        feed.subscriptions = (try? parser.subscriptions()) ?? []
        feed.captured = (try? parser.captured(loaded.data, rules: loaded.rules)) ?? []
        feed.rules = (try? parser.rules(loaded.rules)) ?? []
        feed.teacher = Teacher(parser: parser, loaded: loaded)
        lastLoaded = loaded
      }
      feed.problem = files.data.isEmpty ? "No payments yet: add one, or set up automatic capture" : nil
      handToWidget(feed.pushes)
      notify()
    } catch {
      feed.problem = "\(error)"
    }
  }

  /// As on the Mac: the heartbeat is written every read, a reload is asked for only when the
  /// payments changed or the widget was showing stale numbers.
  private func handToWidget(_ pushes: [Push]) {
    let snapshot = Snapshot(pushes: pushes, subscriptions: feed.subscriptions)
    let shown = Snapshot.load(from: Store.snapshotURL)
    do {
      try snapshot.save(to: Store.snapshotURL)
      if snapshot.payments != shown.payments || snapshot.subscriptions != shown.subscriptions || shown.isStale() { WidgetCenter.shared.reloadAllTimelines() }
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
