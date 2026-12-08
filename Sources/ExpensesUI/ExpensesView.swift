import ExpensesCore
import Observation
import SwiftUI

/// What the window shows; the app replaces `pushes` whenever the phone's file changes.
@MainActor @Observable
public final class Feed {
  public var pushes: [Push] {
    didSet { index = nil }
  }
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
      index = nil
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
  }
}

/// The app: Payments, Subscriptions, Notifications and Settings as tabs. One TabView for both
/// devices: a sidebar on the Mac, the floating tab bar at the bottom on the iPhone.
public struct ExpensesView<Settings: View>: View {
  let feed: Feed
  let now: Date
  let calendar: Calendar
  /// The app's own settings rows (import statements, open at login, updates), as Form sections.
  let settings: Settings
  @State private var month: Month
  @State private var category: String?
  @State private var adding = false
  @State private var tab: Page
  @State private var showHidden = false
  /// Search over every month: shops and payments (the Payments tab's search field).
  @State private var query = ""
  /// The subscription whose payments are open.
  @State private var history: Subscription?
  /// The payment (and scope) a new category is being typed for.
  @State private var naming: Naming?
  @State private var newCategory = ""
  /// The payment whose tenge is being corrected.
  @State private var fixing: Push?
  @State private var deleting: Push?
  @State private var amountText = ""

  struct Naming {
    let push: Push
    let everyPayment: Bool
  }

  enum Page { case payments, categories, subscriptions, notifications, settings }

  public init(feed: Feed, now: Date = .now, calendar: Calendar = .current, @ViewBuilder settings: () -> Settings) {
    self.init(feed: feed, now: now, calendar: calendar, tab: .payments, settings: settings)
  }

  init(feed: Feed, now: Date, calendar: Calendar, tab: Page, @ViewBuilder settings: () -> Settings) {
    self.feed = feed
    _tab = State(initialValue: tab)
    self.now = now
    self.calendar = calendar
    self.settings = settings()
    _month = State(initialValue: Month(now, calendar: calendar))
  }

  public var body: some View {
    TabView(selection: $tab) {
      Tab("Payments", systemImage: "creditcard", value: Page.payments) {
        NavigationStack {
          Group {
            if query.trimmingCharacters(in: .whitespaces).isEmpty { payments } else { searchResults }
          }
            .searchable(text: $query, prompt: "Shops, categories, amounts")
            .navigationTitle("Payments")
            .toolbar {
              if let add = feed.add {
                ToolbarItem(placement: .primaryAction) {
                  Button { adding = true } label: { Label("Add Expense", systemImage: "plus") }
                    .keyboardShortcut("n")
                    .sheet(isPresented: $adding) { AddExpenseView(categories: feed.categories, save: add) }
                }
              }
            }
        }
      }
      Tab("Categories", systemImage: "chart.pie", value: Page.categories) {
        NavigationStack { CategoriesView(feed: feed, now: now, calendar: calendar) }
      }
      Tab("Subscriptions", systemImage: "repeat", value: Page.subscriptions) {
        NavigationStack { subscriptionsList.navigationTitle("Subscriptions") }
      }
      // Every captured notification, by app, and what became of it; the count is what no rule took.
      Tab("Notifications", systemImage: "bell", value: Page.notifications) {
        NavigationStack { NotificationsView(feed: feed, now: now, calendar: calendar) }
      }
      .badge(NotificationsView.notHandled(feed).count)
      Tab("Settings", systemImage: "gearshape", value: Page.settings) {
        NavigationStack {
          Form {
            BanksSection(feed: feed)
            settings
            CurrencySection(feed: feed)
            SampleSection(feed: feed)
            StatementSupportSection()
            if !feed.deleted.isEmpty {
              Section {
                NavigationLink {
                  RecentlyDeletedView(feed: feed, now: now, calendar: calendar)
                } label: {
                  LabeledContent("Recently Deleted", value: "\(feed.deleted.count)")
                }
              } footer: {
                Text("A deleted payment can be restored for 7 days; then it is erased from the files.")
              }
            }
            if !feed.report.isEmpty {
              Section {
                NavigationLink {
                  MergeReportView(notes: feed.report, now: now, calendar: calendar)
                } label: {
                  VStack(alignment: .leading, spacing: 2) {
                    Text("Statement Merge")
                    Text(MergeNote.summary(feed.report)).font(.caption).foregroundStyle(.secondary)
                  }
                }
              } footer: {
                Text("Statements win on the days they cover: notifications are matched to their rows.")
              }
            }
          }
            .formStyle(.grouped)
            .navigationTitle("Settings")
        }
      }
    }
    .environment(\.categoryLooks, feed.looks)
    .onChange(of: feed.wantsAdd, initial: true) { _, wanted in
      guard wanted, feed.add != nil else { return }
      feed.wantsAdd = false
      tab = .payments
      adding = true
    }
    .tabViewStyle(.sidebarAdaptable)
    #if os(iOS)
    .tabBarMinimizeBehavior(.onScrollDown)
    #endif
  }

  // MARK: Payments

  /// One list for the whole tab, the month header and category chips included: on the iPhone a
  /// pull anywhere is the one refresh, and nothing scrolls on its own (the chips once sat in their
  /// own scroll view, which iOS gave a second pull-to-refresh and let drag every way).
  private var payments: some View {
    let monthPushes = feed.pushes(in: month, calendar: calendar)
    let inMonth = Ledger.payments(monthPushes)
    let totals = Ledger.byCategory(inMonth)
    let hiddenInMonth = Ledger.payments(monthPushes, includingHidden: true)
      .filter(\.isHidden)
    // Salary, own moves: in the list, greyed, out of every total (owner: "shown in whole list").
    let greyed = Ledger.notSpending(monthPushes)
    let listed = (showHidden ? (inMonth + hiddenInMonth) : inMonth) + (category == nil ? greyed : [])
    let shown = category.map { picked in listed.filter { $0.shownCategory == picked } } ?? listed
    return List {
      Section {
        VStack(alignment: .leading, spacing: 12) {
          HStack(alignment: .firstTextBaseline) {
            MonthPicker(month: $month, totals: feed.totals(calendar: calendar), now: now, calendar: calendar)
            Spacer()
            Text(Money.text(Ledger.total(shown))).font(.title.bold().monospacedDigit())
          }
          FlowLayout(spacing: 8) {
            ForEach(totals, id: \.category) { total in chip(total) }
          }
          if !hiddenInMonth.isEmpty {
            Toggle("Show hidden (\(hiddenInMonth.count))", isOn: $showHidden)
              .font(.caption)
              .foregroundStyle(.secondary)
          }
          status
          if feed.isSample { SampleBanner(feed: feed) }
          // One card at a time, the most money first; every answer is a correction like any other.
          if feed.canCorrect, let question = Ledger.ownQuestions(feed.pushes).first {
            ownQuestion(question)
          }
        }
        .listRowSeparator(.hidden)
      }
      if shown.isEmpty, feed.isReading, feed.pushes.isEmpty {
        // The first read, nothing cached yet: seconds on an iPhone.
        ProgressView("Reading payments…").frame(maxWidth: .infinity).padding(.vertical, 40).listRowSeparator(.hidden)
      } else if shown.isEmpty {
        ContentUnavailableView("No payments", systemImage: "creditcard",
                               description: Text("Nothing was spent in \(Dates.monthName(month, calendar: calendar)) yet."))
          .listRowSeparator(.hidden)
      }
      ForEach(Ledger.byDay(shown, calendar: calendar), id: \.start) { day in
        Section {
          // Identified by the push itself: offsets repeat from one day section to the next, and List
          // then reused another day's row (seen in the render test).
          // A tap opens the payment (category, its shop, corrections); the long press stays a shortcut.
          ForEach(day.payments, id: \.self) { push in
            NavigationLink {
              PaymentView(feed: feed, original: push, now: now, calendar: calendar)
            } label: {
              row(push)
            }
            .contextMenu { corrections(push) }
          }
        } header: {
          HStack {
            Text(Dates.day(day.start, now: now, calendar: calendar))
            Spacer()
            Text(Money.text(day.value)).monospacedDigit()
          }
        }
      }
    }
    .listStyle(.inset)
    .onChange(of: month) { category = nil }
    .alert("New category", isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
      TextField("Name, e.g. health", text: $newCategory)
      Button("Cancel", role: .cancel) { naming = nil }
      Button("Save") {
        let name = newCategory.trimmingCharacters(in: .whitespaces).lowercased()
        if let naming, !name.isEmpty { setCategory(name, of: naming.push, everyPayment: naming.everyPayment) }
        naming = nil
      }
    } message: {
      Text(naming.map { $0.everyPayment ? "For every \(merchantName($0.push)) payment" : "For this payment only" } ?? "")
    }
    .deleteConfirmation($deleting, feed: feed)
    .alert("Fix amount", isPresented: Binding(get: { fixing != nil }, set: { if !$0 { fixing = nil } })) {
      TextField("Tenge", text: $amountText)
      Button("Cancel", role: .cancel) { fixing = nil }
      Button("Save") {
        let value = Double(amountText.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: ",", with: "."))
        if let fixing, let id = fixing.id, let value { feed.apply(.amount(id: id, value: value)) }
        fixing = nil
      }
    } message: {
      Text(fixing.map { "\(merchantName($0)): \(Money.text($0.value ?? 0)) now" } ?? "")
    }
  }

  /// What the search field found in every month: shops first (each opens its payments), then
  /// payments newest first with their day.
  private var searchResults: some View {
    let found = Ledger.search(feed.pushes, query)
    return List {
      if found.shops.isEmpty, found.payments.isEmpty {
        ContentUnavailableView.search(text: query).listRowSeparator(.hidden)
      }
      if !found.shops.isEmpty {
        Section("Shops") {
          ForEach(found.shops.prefix(20)) { shop in
            NavigationLink {
              ShopView(feed: feed, key: shop.key, now: now, calendar: calendar)
            } label: {
              VStack(alignment: .leading, spacing: 2) {
                Text(shop.name)
                Text("\(shop.count) payment\(shop.count == 1 ? "" : "s") · \(Money.text(shop.total))")
                  .font(.caption).foregroundStyle(.secondary)
              }
            }
          }
        }
      }
      if !found.payments.isEmpty {
        Section("Payments") {
          ForEach(found.payments, id: \.self) { push in
            NavigationLink {
              PaymentView(feed: feed, original: push, now: now, calendar: calendar)
            } label: {
              VStack(alignment: .leading, spacing: 2) {
                row(push)
                if let date = push.date {
                  // Any year: the day with its year.
                  Text(date.formatted(Date.FormatStyle(timeZone: calendar.timeZone).day().month(.abbreviated).year()))
                    .font(.caption2).foregroundStyle(.secondary)
                }
              }
            }
          }
        }
      }
    }
    .listStyle(.inset)
  }

  /// "Is this your own card?" for transfers to a card or another bank: counted as spending until
  /// answered (owner, 2026-12-03), so nothing is lost while it waits.
  private func ownQuestion(_ question: OwnQuestion) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("Is this your own card or account?").font(.headline)
      let transfers = question.count == 1 ? "1 transfer" : "\(question.count) transfers"
      Text("\(question.details): \(transfers), \(Money.text(question.value)). Counted as spending until you answer.")
        .font(.caption)
        .foregroundStyle(.secondary)
      HStack {
        Button("Mine, not spending") { feed.apply(.own(value: question.key)) }
        Button("Not mine") { feed.apply(.notOwn(value: question.key)) }
      }
      .buttonStyle(.bordered) // two buttons in one list row: each its own tap on the iPhone
    }
    .padding(10)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Color.yellow.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
  }

  // MARK: Corrections

  private func merchantName(_ push: Push) -> String {
    push.merchant.flatMap { $0.isEmpty ? nil : $0 } ?? push.title
  }

  private func setCategory(_ value: String, of push: Push, everyPayment: Bool) {
    feed.setCategory(value, of: push, everyPayment: everyPayment)
  }

  /// Right click on the Mac, a long press on the iPhone. Nothing captured is ever changed: each
  /// choice is a correction line, hiding included (undone by Unhide).
  @ViewBuilder
  private func corrections(_ push: Push) -> some View {
    if feed.canCorrect, push.id != nil {
      ForEach([false, true], id: \.self) { every in
        if !every || !(push.merchant ?? "").isEmpty {
          Menu(every ? "Category for every \(merchantName(push))" : "Category for this payment") {
            ForEach(feed.categories, id: \.self) { name in
              Button {
                setCategory(name, of: push, everyPayment: every)
              } label: {
                if name == push.shownCategory { Label(name.capitalized, systemImage: "checkmark") } else { Text(name.capitalized) }
              }
            }
            Divider()
            Button("New category…") {
              newCategory = ""
              naming = Naming(push: push, everyPayment: every)
            }
          }
        }
      }
      if push.transfer == true, let key = push.ownKey {
        if push.kind == "own" {
          Button("Not my own account (spending)") { feed.apply(.notOwn(value: key)) }
        } else {
          Button("My own account (not spending)") { feed.apply(.own(value: key)) }
        }
      }
      if let key = push.recurring, !key.isEmpty {
        if feed.subscriptions.contains(where: { $0.key == key }) {
          Button("Not a subscription") { feed.apply(.subscription(merchant: key, yes: false)) }
        } else {
          Button("A subscription") { feed.apply(.subscription(merchant: key, yes: true)) }
        }
      }
      Button("Fix amount…") {
        amountText = String(Int((push.value ?? 0).rounded()))
        fixing = push
      }
      Divider()
      if push.isHidden {
        Button("Unhide") { if let id = push.id { feed.apply(.unhide(id: id)) } }
      } else {
        Button("Hide") { if let id = push.id { feed.apply(.hide(id: id)) } }
      }
      Button("Delete…", role: .destructive) { deleting = push }
    }
  }

  private func chip(_ total: CategoryTotal) -> some View {
    let picked = category == total.category
    return Button {
      category = picked ? nil : total.category
    } label: {
      HStack(spacing: 6) {
        CategoryIcon(category: total.category, size: 18)
        Text(total.category.capitalized)
        Text(Money.text(total.value)).monospacedDigit().foregroundStyle(.secondary)
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 5)
      .background(Capsule().fill(picked ? CategoryStyle(total.category, look: feed.looks[total.category]).color.opacity(0.25) : Color.secondary.opacity(0.1)))
      .overlay(Capsule().strokeBorder(picked ? CategoryStyle(total.category, look: feed.looks[total.category]).color : .clear))
    }
    .buttonStyle(.plain)
  }

  private func row(_ push: Push) -> some View {
    HStack(spacing: 10) {
      CategoryIcon(category: push.shownCategory)
      VStack(alignment: .leading, spacing: 2) {
        Text(push.merchant.flatMap { $0.isEmpty ? nil : $0 } ?? push.title).lineLimit(1)
        Text(PaymentView.source(push, calendar: calendar)).font(.caption).foregroundStyle(.secondary)
      }
      Spacer()
      VStack(alignment: .trailing, spacing: 2) {
        HStack(spacing: 4) {
          if push.isEdited {
            Image(systemName: "pencil").font(.caption2).foregroundStyle(.secondary).help("Corrected in the app")
          }
          Text(push.isMoneyIn ? "+" + Money.text(push.value ?? 0) : Money.text(push.value ?? 0)).monospacedDigit()
            .strikethrough(push.isHidden)
            .foregroundStyle((push.value ?? 0) < 0 || push.kind == "income" ? .green : .primary)
        }
        if let original = Money.original(push) {
          Text(original).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
      }
    }
    .padding(.vertical, 2)
    .opacity(push.isHidden || push.isNotSpending ? 0.45 : 1)
    .contentShape(Rectangle())
  }

  // MARK: Subscriptions

  /// What is charged on a regular interval: what it costs a month, what comes next, what changed
  /// price, what seems to have stopped. Right click / long press: "Not a subscription".
  private var subscriptionsList: some View {
    let active = feed.subscriptions.filter { !$0.isStopped }
    let stopped = feed.subscriptions.filter(\.isStopped)
    return List {
      Section {
        HStack(alignment: .firstTextBaseline) {
          Text("\(active.count) active").font(.title3.bold())
          Spacer()
          VStack(alignment: .trailing, spacing: 0) {
            Text(Money.text(active.reduce(0) { $0 + $1.monthly })).font(.title.bold().monospacedDigit())
            Text("a month").font(.caption).foregroundStyle(.secondary)
          }
        }
        .listRowSeparator(.hidden)
      }
      if feed.subscriptions.isEmpty {
        ContentUnavailableView("No subscriptions", systemImage: "repeat",
                               description: Text("Merchants charged on a regular interval show here."))
          .listRowSeparator(.hidden)
      }
      if !active.isEmpty {
        Section("Coming next") { ForEach(active, id: \.key) { subscriptionRow($0) } }
      }
      if !stopped.isEmpty {
        Section("Stopped? No charge when expected") { ForEach(stopped, id: \.key) { subscriptionRow($0) } }
      }
    }
    .listStyle(.inset)
    .sheet(item: $history) { sub in
      SubscriptionHistory(sub: sub, payments: Ledger.history(feed.pushes, of: sub.key), now: now, calendar: calendar)
    }
  }

  private func subscriptionRow(_ sub: Subscription) -> some View {
    let next = sub.nextDate(calendar: calendar).map { Dates.day($0, now: now, calendar: calendar) } ?? sub.next
    let last = Push.parseTime(sub.last).map { Dates.day($0, now: now, calendar: calendar) } ?? ""
    // One plain button, the whole row: a tap anywhere opens its payments, with the press highlight.
    return Button { history = sub } label: {
      HStack(spacing: 10) {
        CategoryIcon(category: (sub.category ?? "").isEmpty ? "other" : sub.category!)
        VStack(alignment: .leading, spacing: 2) {
          Text(sub.merchant ?? sub.key).lineLimit(1)
          Text(sub.isStopped ? "last \(last) · expected \(next)" : "next \(next) · \(sub.cadence)")
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        Spacer()
        VStack(alignment: .trailing, spacing: 2) {
          Text(Money.text(sub.value ?? 0)).monospacedDigit()
          if let previous = sub.previous {
            Text("was \(Money.text(previous))").font(.caption.monospacedDigit()).foregroundStyle(.orange)
          } else if sub.varies == true {
            Text("varies").font(.caption).foregroundStyle(.secondary)
          }
        }
      }
      .padding(.vertical, 2)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .opacity(sub.isStopped ? 0.55 : 1)
    .contextMenu {
      if feed.canCorrect {
        Button("Not a subscription") { feed.apply(.subscription(merchant: sub.key, yes: false)) }
      }
    }
  }

  private var status: some View {
    Group {
      if let problem = feed.problem {
        Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
      } else if feed.isReading {
        Label("Reading…", systemImage: "arrow.triangle.2.circlepath").foregroundStyle(.secondary)
      } else if let updated = feed.updated {
        Text("Read \(updated.formatted(date: .omitted, time: .shortened)) · \(Ledger.payments(feed.pushes).count) payments")
          .foregroundStyle(.secondary)
      }
    }
    .font(.caption)
  }
}

/// Lays its children out in rows, wrapping to the next row when one is full: the category chips,
/// which must not scroll on their own.
struct FlowLayout: Layout {
  var spacing: CGFloat = 8

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let rows = rows(for: subviews, width: proposal.width ?? .infinity)
    let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
    let width = rows.map(\.width).max() ?? 0
    return CGSize(width: proposal.width ?? width, height: height)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    var y = bounds.minY
    for row in rows(for: subviews, width: bounds.width) {
      var x = bounds.minX
      for index in row.indices {
        let size = subviews[index].sizeThatFits(.unspecified)
        subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
        x += size.width + spacing
      }
      y += row.height + spacing
    }
  }

  private struct Row {
    var indices: [Int] = []
    var width: CGFloat = 0
    var height: CGFloat = 0
  }

  private func rows(for subviews: Subviews, width: CGFloat) -> [Row] {
    var rows: [Row] = [Row()]
    for index in subviews.indices {
      let size = subviews[index].sizeThatFits(.unspecified)
      let needed = rows[rows.count - 1].indices.isEmpty ? size.width : rows[rows.count - 1].width + spacing + size.width
      if needed > width && !rows[rows.count - 1].indices.isEmpty {
        rows.append(Row())
      }
      var row = rows[rows.count - 1]
      row.width = row.indices.isEmpty ? size.width : row.width + spacing + size.width
      row.height = max(row.height, size.height)
      row.indices.append(index)
      rows[rows.count - 1] = row
    }
    return rows.filter { !$0.indices.isEmpty }
  }
}

/// ‹ November 2026 › — a month back or forward (from the first month with payments to this one);
/// the title opens a grid: years, then their twelve months, each with what was spent.
struct MonthPicker: View {
  @Binding var month: Month
  /// What was spent each month that has payments (`Feed.totals`).
  let totals: [Month: Double]
  let now: Date
  let calendar: Calendar
  @State private var open = false
  @State private var year = 0

  private var current: Month { Month(now, calendar: calendar) }
  private var first: Month { min(totals.keys.min() ?? current, current) }

  var body: some View {
    HStack(spacing: 4) {
      Button { month = month.previous } label: { Image(systemName: "chevron.left") }
        .disabled(month <= first)
      Button {
        year = month.year
        open = true
      } label: {
        Text(Dates.monthName(month, calendar: calendar)).font(.headline).frame(minWidth: 130)
      }
      .popover(isPresented: $open) {
        grid.padding(14).presentationCompactAdaptation(.popover)
      }
      Button { month = month.next } label: { Image(systemName: "chevron.right") }
        .disabled(month >= current)
    }
    .buttonStyle(.borderless)
    .fixedSize()
  }

  /// The grid's year: the one picked in it, else the selected month's.
  private var shownYear: Int { year == 0 ? month.year : year }

  var grid: some View {
    VStack(alignment: .leading, spacing: 12) {
      FlowLayout(spacing: 6) {
        ForEach(Array(first.year...current.year), id: \.self) { candidate in
          Button(String(candidate)) { year = candidate }
            .buttonStyle(.bordered)
            .tint(candidate == shownYear ? .accentColor : .secondary)
            .controlSize(.small)
        }
      }
      LazyVGrid(columns: Array(repeating: GridItem(.fixed(78), spacing: 6), count: 4), spacing: 6) {
        ForEach(1...12, id: \.self) { number in
          let candidate = Month(year: shownYear, month: number)
          let usable = candidate >= first && candidate <= current
          Button {
            month = candidate
            open = false
          } label: {
            VStack(spacing: 2) {
              Text(candidate.start(calendar: calendar).formatted(Date.FormatStyle(timeZone: calendar.timeZone).month(.abbreviated)))
                .font(.subheadline.weight(candidate == month ? .bold : .regular))
              Text(usable ? Money.compact(totals[candidate] ?? 0) : "—")
                .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 40)
            .background(RoundedRectangle(cornerRadius: 8).fill(candidate == month ? Color.accentColor.opacity(0.2) : Color.secondary.opacity(0.08)))
          }
          .buttonStyle(.plain)
          .disabled(!usable)
        }
      }
    }
    .frame(width: 4 * 78 + 3 * 6)
  }
}

/// Every payment of one subscription, newest first, with what it cost in all. An orange arrow
/// marks a price up or down from the payment before.
struct SubscriptionHistory: View {
  let sub: Subscription
  let payments: [Push]
  let now: Date
  let calendar: Calendar
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    VStack(spacing: 0) {
      HStack(alignment: .firstTextBaseline) {
        VStack(alignment: .leading, spacing: 2) {
          Text(sub.merchant ?? sub.key).font(.title3.bold()).lineLimit(1)
          Text("\(payments.count) payments · \(sub.cadence)").font(.caption).foregroundStyle(.secondary)
        }
        Spacer()
        VStack(alignment: .trailing, spacing: 0) {
          Text(Money.text(Ledger.total(payments))).font(.title2.bold().monospacedDigit())
          Text("in all").font(.caption).foregroundStyle(.secondary)
        }
      }
      .padding(16)
      Divider()
      List(Array(payments.enumerated()), id: \.element) { index, push in
        // Compared in the currency charged: a dollar price moves in tenge every month.
        let older = index + 1 < payments.count ? payments[index + 1].amount : nil
        HStack {
          Text(push.date.map { $0.formatted(Date.FormatStyle(timeZone: calendar.timeZone).day().month(.abbreviated).year()) } ?? push.time)
            .monospacedDigit()
          Spacer()
          if let older, let amount = push.amount, abs(amount - older) > abs(older) * 0.01 {
            Image(systemName: amount > older ? "arrow.up" : "arrow.down").font(.caption).foregroundStyle(.orange)
          }
          Text(Money.text(push.value ?? 0)).monospacedDigit()
          if let original = Money.original(push) {
            Text(original).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
          }
        }
      }
      .listStyle(.inset)
      Divider()
      HStack {
        Spacer()
        Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
      }
      .padding(12)
    }
    #if os(macOS)
    .frame(minWidth: 420, idealWidth: 420, minHeight: 480, idealHeight: 480)
    #endif
  }
}
