import ExpensesCore
import Observation
import SwiftUI

/// What the window shows; the app replaces `pushes` whenever the phone's file changes.
@MainActor @Observable
public final class Feed {
  public var pushes: [Push] {
    didSet {
      index = nil
      searchIndex = nil
    }
  }
  /// The search over every month, made on the first query after a read.
  @ObservationIgnored private var searchIndex: SearchIndex?
  /// Pushes by month in one calendar's time zone, made once per read: a redraw then touches one
  /// month, not every push (12 000 dates).
  @ObservationIgnored private var index: (calendar: Calendar, months: [Month: [Push]])?
  /// Why the last read failed, shown in the window's footer; nil when it worked.
  public var problem: String?
  public var updated: Date?
  /// Every category in the owner's order, with its look and merchant rules (the parser
  /// `categories`), "other" last.
  public var categoryList: [ExpenseCategory]
  /// The names a correction can pick, in that order.
  public var categories: [String] { categoryList.map(\.name) }
  /// Each category's look, by name: the environment's `categoryLooks`.
  public var looks: [String: ExpenseCategory] { Dictionary(categoryList.map { ($0.name, $0) }) { $1 } }
  /// Merchants charged on a regular interval (the parser's `subscriptions`), coming next first.
  public var subscriptions: [Subscription] = []
  /// Every push as captured, newest first (the parser's `captured`): the Notifications tab.
  public var captured: [Push] = []
  /// What became of each captured notification, by id: worked out once per read.
  public var uses: [String: Ledger.Use] = [:]
  /// A read is running (the first one at launch shows a loader while nothing is cached).
  public var isReading = false
  /// Saves corrections (the app appends them to its edits file and reads again, once); nil: read only.
  @ObservationIgnored public var applyAll: (([Correction]) -> Void)?
  public var canCorrect: Bool { applyAll != nil }
  /// Saves a payment typed in (appended to the app's data file); nil: no Add button.
  @ObservationIgnored public var add: ((ManualEntry) -> Void)?
  /// Every rule (`Rules.list`): own ones first, each with its switch.
  public var rules: [Rule] = []
  /// The banks with built-in rules, each with its switch.
  public var banks: [Bank] = []
  /// What the statement merge did on the last read.
  public var report: [MergeNote] = []
  /// Deleted, restorable until the purge (Settings → Recently Deleted).
  public var deleted: [Push] = []
  /// What every amount is shown in (Settings → Currency).
  public var base = Currency.tenge
  /// Payments still waiting for an exchange rate: out of the totals until one comes.
  public var unconverted = 0
  /// Set by the app to open the Add Expense form (the Control Center control).
  public var wantsAdd = false
  /// Saves a rule change (appended to the app's rules file, then read again); nil: read only.
  @ObservationIgnored public var changeRule: ((RuleChange) -> Void)?
  /// Makes and previews rules from a notification over the last read; nil: no "What is this?".
  @ObservationIgnored public var teacher: Teacher?
  /// Showing made-up payments (Settings → Try Sample Data): the apps neither read nor hand anything
  /// to the widget meanwhile, and every change stays in memory (`SampleData.swift`).
  public internal(set) var isSample = false
  @ObservationIgnored var sample: SampleSession?

  public init(pushes: [Push] = [], problem: String? = nil, updated: Date? = nil,
              categories: [ExpenseCategory] = ExpenseCategory.starters) {
    self.pushes = pushes
    self.problem = problem
    self.updated = updated
    self.categoryList = categories
    uses = Ledger.uses(pushes)
  }

  /// Every push of a month (payments, hidden ones, greyed ones: the caller filters).
  public func pushes(in month: Month, calendar: Calendar) -> [Push] {
    months(calendar)[month] ?? []
  }

  /// What was spent each month, for the month picker.
  public func totals(calendar: Calendar) -> [Month: Double] {
    months(calendar).compactMapValues { pushes in
      let payments = Ledger.payments(pushes)
      return payments.isEmpty ? nil : Ledger.total(payments)
    }
  }

  private func months(_ calendar: Calendar) -> [Month: [Push]] {
    if let index, index.calendar == calendar { return index.months }
    let months = Dictionary(grouping: pushes.filter { $0.date != nil }) { Month($0.date!, calendar: calendar) }
    index = (calendar, months)
    return months
  }

  /// Shops and payments of every month holding `query` (the search field).
  public func search(_ query: String) -> (shops: [Ledger.Shop], payments: [Push]) {
    if searchIndex == nil { searchIndex = SearchIndex(pushes) }
    return searchIndex!.search(query)
  }

  public func apply(_ correction: Correction) { apply([correction]) }

  /// Seen / not seen show at once; the read that follows confirms them.
  public func apply(_ corrections: [Correction]) {
    var deleting = Set<String>()
    for correction in corrections {
      switch correction {
      case .seen(let id) where uses[id] == .unused: uses[id] = .seen
      case .unseen(let id) where uses[id] == .seen: uses[id] = .unused
      case .delete(let id): deleting.insert(id)
      default: break
      }
    }
    if !deleting.isEmpty {
      pushes.removeAll { $0.id.map(deleting.contains) ?? false }
      captured.removeAll { $0.id.map(deleting.contains) ?? false }
    }
    applyAll?(corrections)
  }

  /// The payments that go with these notifications (a payment keeps its notification's id, or
  /// lists it among its aliases when a statement row took it in).
  func payments(madeFrom ids: Set<String>) -> [Push] {
    pushes.filter { push in
      push.amount != nil && ([push.id].compactMap { $0 } + (push.aliases ?? [])).contains(where: ids.contains)
    }
  }

  /// What a read worked out (or the cache of the last one).
  public func show(_ reading: Reading) {
    guard !isSample else { return }
    display(reading)
  }

  func display(_ reading: Reading) {
    pushes = reading.pushes
    captured = reading.captured
    subscriptions = reading.subscriptions
    rules = reading.rules
    banks = reading.banks
    report = reading.report
    deleted = reading.deleted
    base = reading.base
    unconverted = reading.unconverted
    Money.code = reading.base
    categoryList = reading.categories
    uses = reading.uses
    // The search index off the main thread, ready before the first keystroke as a rule (a query
    // typed sooner makes it there).
    let pushes = reading.pushes
    Task {
      let index = await Task.detached(priority: .utility) { SearchIndex(pushes) }.value
      if self.pushes == pushes, searchIndex == nil { searchIndex = index }
    }
  }
}
