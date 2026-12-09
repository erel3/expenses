import ExpensesCore
import SwiftUI

/// What sample mode keeps aside: the made-up texts with every change made to them, its own
/// parser, and the app's real state and savers to put back.
struct SampleSession {
  var loaded: Loaded
  let reader: Reader
  let before: Reading
  /// The real reading's lookups, put back with it (made again, seconds at 20 years on the main thread).
  let beforeOverview: Overview?
  let teacher: Teacher?
  let applyAll: (([Correction]) -> Void)?
  let add: ((ManualEntry) -> Void)?
  let changeRule: ((RuleChange) -> Void)?
}

extension Feed {
  /// The app with about two months of made-up payments (`Sample`), read by the real parser on a
  /// reader of its own. Corrections, typed payments and rules work, on the sample texts in memory:
  /// nothing reaches iCloud, the widget or the notifications. For App Review and a new user.
  public func startSample(reader: Reader = Reader(), now: Date = .now) async {
    guard !isSample else { return }
    let before = Reading(feed: self)
    sample = SampleSession(loaded: Sample.loaded(now: now), reader: reader, before: before, beforeOverview: currentOverview, teacher: teacher,
                           applyAll: applyAll, add: add, changeRule: changeRule)
    isSample = true
    applyAll = { [weak self] corrections in
      self?.changeSample { $0.edits += "\n" + corrections.map { $0.line() }.joined(separator: "\n") }
    }
    add = { [weak self] entry in self?.changeSample { $0.data += "\n" + entry.line } }
    changeRule = { [weak self] change in self?.changeSample { $0.rules += "\n" + change.line() } }
    await readSample()
  }

  /// Back to the payments shown before; the app's next read brings what changed meanwhile.
  public func endSample() {
    guard let sample else { return }
    isSample = false
    self.sample = nil
    teacher = sample.teacher
    applyAll = sample.applyAll
    add = sample.add
    changeRule = sample.changeRule
    display(sample.before, overview: sample.beforeOverview)
  }

  private func changeSample(_ change: (inout Loaded) -> Void) {
    guard sample != nil else { return }
    change(&sample!.loaded)
    Task { await readSample() }
  }

  private func readSample() async {
    guard let loaded = sample?.loaded, let reader = sample?.reader else { return }
    let reading = await reader.read(loaded)
    guard isSample else { return }
    display(reading)
    teacher = Teacher(loaded: loaded)
    updated = .now
    problem = nil
  }
}

extension Reading {
  /// What the feed shows now, to put back after the sample.
  @MainActor init(feed: Feed) {
    self = .empty
    pushes = feed.pushes
    captured = feed.captured
    subscriptions = feed.subscriptions
    rules = feed.rules
    banks = feed.banks
    categories = feed.categoryList
    uses = feed.uses
    report = feed.report
    deleted = feed.deleted
    base = feed.base
    unconverted = feed.unconverted
  }
}

/// Settings → Sample Data.
struct SampleSection: View {
  let feed: Feed

  var body: some View {
    Section {
      if feed.isSample {
        Button("End Sample Data") { feed.endSample() }
      } else {
        Button("Try Sample Data") { Task { await feed.startSample() } }
      }
    } footer: {
      Text("Two months of made-up bank notifications, read as real ones. Try anything: nothing is saved, and your own payments come back when it ends.")
    }
  }
}

/// On top of the payments while the sample shows.
struct SampleBanner: View {
  let feed: Feed

  var body: some View {
    HStack {
      Label("Sample data: made up, nothing is saved", systemImage: "theatermasks")
        .font(.callout)
      Spacer()
      Button("End") { feed.endSample() }
    }
    .padding(10)
    .background(RoundedRectangle(cornerRadius: 10).fill(.purple.opacity(0.15)))
  }
}
