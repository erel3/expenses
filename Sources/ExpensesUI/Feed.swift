import ExpensesCore
import Observation
import SwiftUI

/// What the window shows; the app replaces `pushes` whenever the phone's file changes.
@MainActor @Observable
public final class Feed {
  public var pushes: [Push] {
    didSet {
      overviewCache = nil
      notHandledCache = nil
      appGroupsCache = nil
      searchIndex = nil
    }
  }
  /// The search over every month, made on the first query after a read.
  @ObservationIgnored private var searchIndex: SearchIndex?
  /// What the screens look up (months, totals, shops…), made once per read: by the app off the
  /// main thread (`show(_:overview:)`), else here on first use.
  @ObservationIgnored private var overviewCache: Overview?
  /// Why the last read failed, shown in the window's footer; nil when it worked.
  public var problem: String?
  public var updated: Date?
  /// Every category in the owner's order, with its look and merchant rules (the parser
  /// `categories`), "other" last.
  public var categoryList: [ExpenseCategory]
  /// The names a correction can pick, in that order.
  /// The pickers' names: the owner's, then the ones a bank gives ("transfers", "fees", "cash",
  /// always, and any other one seen), then "other": any payment moves between all of them (owner
  /// 2026-12-09; one moved out of a bank's could not go back).
  public var categories: [String] {
    let made = categoryList.map(\.name).filter { $0 != "other" }
    let seen = Set(overview().categoryMonths.keys).union(["transfers", "fees", "cash"])
    let given = seen.filter { $0 != "other" && !made.contains($0) }.sorted()
    return made + given + ["other"]
  }
  /// Each category's look, by name: the environment's `categoryLooks`.
  public var looks: [String: ExpenseCategory] { Dictionary(categoryList.map { ($0.name, $0) }) { $1 } }
  /// Merchants charged on a regular interval (the parser's `subscriptions`), coming next first.
  public var subscriptions: [Subscription] = []
  /// Every push as captured, newest first (the parser's `captured`): the Notifications tab.
  public var captured: [Push] = [] {
    didSet {
      overviewCache = nil
      notHandledCache = nil
      appGroupsCache = nil
    }
  }
  /// What became of each captured notification, by id: worked out once per read.
  public var uses: [String: Ledger.Use] = [:] {
    didSet {
      notHandledCache = nil
      appGroupsCache = nil
    }
  }
  @ObservationIgnored private var notHandledCache: [Push]?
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
  /// Deleted within the undo time, restorable (Settings → Recently Deleted).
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
    overview(calendar).months[month] ?? []
  }

  /// What was spent each month, for the month picker.
  public func totals(calendar: Calendar) -> [Month: Double] { overview(calendar).totals }

  /// What was spent in a category each month.
  public func categoryMonths(_ name: String, calendar: Calendar) -> [Month: Double] {
    overview(calendar).categoryMonths[name] ?? [:]
  }

  /// Payments that count, every month.
  public var paymentCount: Int { overview().paymentCount }
  /// A shop's counted payments, newest first (`Ledger.history`).
  public func history(of key: String) -> [Push] { overview().shops[key] ?? [] }
  /// A shop's payments, or every shop's a merchant rule covers ("GLOVO" covers "GLOVO GLOVO AL…",
  /// "Arbuz.kz" its upper-case key, up to a word's end as the parser matches): a rule's page was
  /// empty when no shop had exactly its name.
  public func payments(of key: String) -> [Push] {
    let exact = history(of: key)
    return exact.isEmpty ? covered(by: key) : exact
  }
  /// Every payment a merchant rule of `key` moves: the shops whose name starts with it up to a
  /// word's end (what "every payment of the shop" says it moves, and counts).
  public func covered(by key: String) -> [Push] {
    let rule = key.uppercased()
    let isWord = { (character: Character?) in character.map { $0.isLetter || $0.isNumber } ?? false }
    let shops = overview().shops.filter { shop, _ in
      shop.hasPrefix(rule) && !(isWord(rule.last) && isWord(shop.dropFirst(rule.count).first))
    }
    return shops.count == 1 ? shops.first!.value : Ledger.newestFirst(shops.values.flatMap { $0 })
  }
  public var ownQuestions: [OwnQuestion] { overview().ownQuestions }
  /// What no rule took and nobody looked at, newest first: the Notifications badge and the
  /// tab's first section. Kept until the notifications or what became of them change.
  public var notHandled: [Push] {
    if let notHandledCache { return notHandledCache }
    let open = notifications.filter { push in push.id.flatMap { uses[$0] } == .unused }
    notHandledCache = open
    return open
  }
  /// The Notifications tab's banks, most notifications first, each with its counts: made once per
  /// read, not on every redraw (seven passes over every notification each time).
  @ObservationIgnored private var appGroupsCache: [AppGroup]?
  public struct AppGroup {
    public let app: String
    public let pushes: [Push]
    public let counts: String
  }
  public var appGroups: [AppGroup] {
    if let appGroupsCache { return appGroupsCache }
    let byApp = Dictionary(grouping: notifications, by: \.app)
    let made = byApp.sorted { ($0.value.count, $1.key) > ($1.value.count, $0.key) }
      .map { AppGroup(app: $0.key, pushes: $0.value, counts: NotificationsView.counts($0.value, uses)) }
    appGroupsCache = made
    return made
  }
  /// The payment a notification made, if any.
  public func payment(madeFrom id: String) -> Push? { overview().madeFrom[id] }
  public var uncategorized: [Ledger.Shop] { overview().uncategorized }
  /// The captured bank notifications, newest first (typed payments left out).
  public var notifications: [Push] { overview().notifications }

  /// The overview as it is, if made.
  var currentOverview: Overview? { overviewCache }
  /// Counts lookups made off the main thread; read with them, so the screens redraw when they come.
  private var lookupsMade = 0

  /// The overview in `calendar`; nil: whichever one is made (the screens share one calendar).
  func overview(_ calendar: Calendar? = nil) -> Overview {
    _ = lookupsMade
    if let overviewCache, calendar == nil || overviewCache.calendar == calendar { return overviewCache }
    let made = Overview(pushes: pushes, captured: captured, calendar: calendar ?? .current)
    overviewCache = made
    return made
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
      let shown = overviewCache
      pushes.removeAll { $0.id.map(deleting.contains) ?? false }
      captured.removeAll { $0.id.map(deleting.contains) ?? false }
      // The lookups are made again off the main thread (seconds at 20 years); the ones before
      // stay meanwhile.
      overviewCache = shown
      let (pushes, captured, calendar) = (pushes, captured, shown?.calendar ?? .current)
      Task {
        let (overview, index) = await Task.detached(priority: .userInitiated) {
          (Overview(pushes: pushes, captured: captured, calendar: calendar), SearchIndex(pushes))
        }.value
        guard self.pushes == pushes else { return }
        overviewCache = overview
        searchIndex = index
        lookupsMade += 1
      }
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

  /// What a read worked out (or what the store kept of the last one). `overview`: made from this
  /// reading off the main thread (`Overview(reading)`); nil: made here on first use.
  public func show(_ reading: Reading, overview: Overview? = nil) {
    guard !isSample else { return }
    display(reading, overview: overview)
  }

  func display(_ reading: Reading, overview: Overview? = nil) {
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
    overviewCache = overview
    notHandledCache = nil
    appGroupsCache = nil
    // The search index off the main thread, ready before the first keystroke as a rule (a query
    // typed sooner makes it there).
    let pushes = reading.pushes
    Task {
      let index = await Task.detached(priority: .utility) { SearchIndex(pushes) }.value
      if self.pushes == pushes, searchIndex == nil { searchIndex = index }
    }
  }
}
