import ExpensesCore
import Observation
import SwiftUI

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
  /// A subscription about to be marked "not a subscription", waiting for its confirmation.
  @State private var droppingSubscription: Subscription?
  /// Search shows the 20 shops that spent most until asked for all.
  @State private var allShops = false
  /// The payment a new category is being typed for (a row's long press).
  @State private var naming: Push?
  /// The payment whose amount is being corrected.
  @State private var fixing: Push?
  @State private var deleting: Push?
  /// A payment's subscription about to be dropped from its long press, waiting for confirmation.
  @State private var droppingFromPayment: Subscription?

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
            .onChange(of: query) { allShops = false }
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
        NavigationStack { CategoriesView(feed: feed, now: now, calendar: calendar).problemBanner(feed) }
      }
      Tab("Subscriptions", systemImage: "repeat", value: Page.subscriptions) {
        NavigationStack { subscriptionsList.navigationTitle("Subscriptions").problemBanner(feed) }
      }
      // Every captured notification, by app, and what became of it; the count is what no rule took.
      Tab("Notifications", systemImage: "bell", value: Page.notifications) {
        NavigationStack { NotificationsView(feed: feed, now: now, calendar: calendar).problemBanner(feed) }
      }
      .badge(feed.notHandled.count)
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
    #if canImport(UserNotifications)
    .onAppear {
      SubscriptionNotifier.open = { key in
        tab = .subscriptions
        history = feed.subscriptions.first { $0.key == key }
      }
    }
    #endif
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
            let total = Ledger.total(shown)
            Text(Money.text(total)).font(.title.bold().monospacedDigit())
              .contentTransition(.numericText(value: total))
              .animation(.snappy, value: total)
          }
          if let pace = pace(Ledger.total(category.map { picked in inMonth.filter { $0.shownCategory == picked } } ?? inMonth)) {
            Text(pace).font(.caption).foregroundStyle(.secondary)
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
          if feed.canCorrect, let question = feed.ownQuestions.first {
            ownQuestion(question)
          }
        }
        .listRowSeparator(.hidden)
      }
      if shown.isEmpty, feed.isReading, feed.pushes.isEmpty {
        // The first read, nothing cached yet: seconds on an iPhone.
        ProgressView("Reading payments…").frame(maxWidth: .infinity).padding(.vertical, 40).listRowSeparator(.hidden)
      } else if feed.pushes.isEmpty, !feed.isSample {
        // A new install: what to do, not a month with nothing in it.
        ContentUnavailableView {
          Label("No payments yet", systemImage: "creditcard")
        } description: {
          Text("Payments show up here once your bank's notifications are captured or a statement is imported (Settings).")
        } actions: {
          if feed.add != nil { Button("Add Expense") { adding = true } }
          Button("Open Settings") { tab = .settings }
        }
        .listRowSeparator(.hidden)
      } else if shown.isEmpty {
        ContentUnavailableView("No payments", systemImage: "creditcard",
                               description: Text("Nothing was spent in \(Dates.monthName(month, calendar: calendar)) yet."))
          .listRowSeparator(.hidden)
      }
      ForEach(Ledger.byDay(shown, calendar: calendar), id: \.start) { day in
        Section {
          // Identified by the payment's id: offsets repeat from one day section to the next, and List
          // then reused another day's row (seen in the render test); the whole value changes with a
          // correction, which took the row out and closed the payment open from it.
          // A tap opens the payment (category, its shop, corrections); the long press stays a shortcut.
          ForEach(day.payments, id: \.rowKey) { push in
            NavigationLink {
              PaymentView(feed: feed, original: push, now: now, calendar: calendar)
            } label: {
              row(push)
            }
            .contextMenu {
              PaymentActions(feed: feed, push: push, categories: true, naming: $naming, fixing: $fixing,
                             deleting: $deleting, dropping: $droppingFromPayment)
            }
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
    .sensoryFeedback(.selection, trigger: month)
    .sensoryFeedback(.selection, trigger: category)
    .newCategoryAlert($naming, feed: feed)
    .fixAmountAlert($fixing, feed: feed)
    .deleteConfirmation($deleting, feed: feed)
    .notSubscriptionConfirmation($droppingFromPayment, feed: feed)
  }

  /// "12% less than by this day last month" for the month going on; a past month against the
  /// whole month before it. The category picked counts on both sides; nothing when either is 0.
  private func pace(_ spent: Double) -> String? {
    let current = Month(now, calendar: calendar)
    guard month <= current else { return nil }
    var before = Ledger.payments(feed.pushes(in: month.previous, calendar: calendar))
    if let category { before = before.filter { $0.shownCategory == category } }
    let ongoing = month == current
    if ongoing {
      let day = calendar.component(.day, from: now)
      before = before.filter { $0.date.map { calendar.component(.day, from: $0) <= day } ?? false }
    }
    let then = Ledger.total(before)
    guard then > 0, spent > 0 else { return nil }
    let change = spent / then - 1
    let than = ongoing ? "by this day last month" : "in \(Dates.shortMonth(month.previous, calendar: calendar))"
    guard abs(change) >= 0.01 else { return "About the same as \(than)" }
    let percent = abs(change).formatted(.percent.precision(.fractionLength(0)))
    return "\(percent) \(change < 0 ? "less" : "more") than \(than)"
  }

  /// What the search field found in every month: shops first (each opens its payments), then
  /// payments newest first with their day.
  private var searchResults: some View {
    let found = feed.search(query)
    return List {
      if found.shops.isEmpty, found.payments.isEmpty {
        ContentUnavailableView.search(text: query).listRowSeparator(.hidden)
      }
      if !found.shops.isEmpty {
        Section {
          ForEach(allShops ? found.shops : Array(found.shops.prefix(20))) { shop in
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
          if !allShops, found.shops.count > 20 {
            Button("Show All \(found.shops.count) Shops") { allShops = true }
          }
        } header: {
          Text("Shops")
        }
      }
      if !found.payments.isEmpty {
        Section {
          ForEach(found.payments, id: \.rowKey) { push in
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
        } header: {
          Text("Payments")
        } footer: {
          if found.payments.count >= 200 { Text("The newest 200: type more to narrow it down.") }
        }
      }
    }
    .listStyle(.inset)
  }

  /// "Is this your own card?" for transfers to a card or another bank: counted as spending until
  /// answered (owner, 2026-12-03), so nothing is lost while it waits.
  private func ownQuestion(_ question: OwnQuestion) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      let left = feed.ownQuestions.count
      Text("Is this your own card or account?" + (left > 1 ? " (1 of \(left))" : "")).font(.headline)
      let transfers = question.count == 1 ? "1 transfer" : "\(question.count) transfers"
      // The transfers themselves, before answering for them.
      NavigationLink {
        OwnCardTransfers(feed: feed, question: question, now: now, calendar: calendar)
      } label: {
        Text("\(question.details): \(transfers), \(Money.text(question.value)). Counted as spending until you answer.")
          .font(.caption)
          .foregroundStyle(.secondary)
          .multilineTextAlignment(.leading)
      }
      .buttonStyle(.borderless)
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

  private func chip(_ total: CategoryTotal) -> some View {
    let picked = category == total.category
    return Button {
      withAnimation(.snappy) { category = picked ? nil : total.category }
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
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(picked ? .isSelected : [])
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
              .accessibilityLabel("Corrected")
          }
          Text(push.isMoneyIn ? "+" + Money.text(push.value ?? 0) : Money.text(push.value ?? 0)).monospacedDigit()
            .strikethrough(push.isHidden)
            .foregroundStyle((push.value ?? 0) < 0 || push.kind == "income" ? .green : .primary)
            // Green is not read aloud: a refund says so.
            .accessibilityLabel((push.value ?? 0) < 0 ? "Refund \(Money.text(-(push.value ?? 0)))" : Money.text(push.value ?? 0))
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
        Section {
          ForEach(stopped, id: \.key) { subscriptionRow($0) }
        } header: {
          Text("Stopped? No charge when expected")
        } footer: {
          if feed.canCorrect { Text("Cancelled one? Swipe it, or open it: Not a Subscription.") }
        }
      }
    }
    .listStyle(.inset)
    .sheet(item: $history) { sub in
      SubscriptionHistory(feed: feed, sub: sub, payments: feed.history(of: sub.key), now: now, calendar: calendar)
    }
    .notSubscriptionConfirmation($droppingSubscription, feed: feed)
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
        Button("Not a Subscription…") { droppingSubscription = sub }
      }
    }
    .swipeActions {
      if feed.canCorrect {
        Button("Not a Subscription…", role: .destructive) { droppingSubscription = sub }
      }
    }
  }

  private var status: some View {
    Group {
      if let problem = feed.problem {
        Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
      } else if feed.isReading {
        Label("Reading…", systemImage: "arrow.triangle.2.circlepath").foregroundStyle(.secondary)
          .symbolEffect(.rotate, isActive: feed.isReading)
      } else if let updated = feed.updated {
        Text("Read \(updated.formatted(date: .omitted, time: .shortened)) · \(feed.paymentCount) payments")
          .foregroundStyle(.secondary)
      }
    }
    .font(.caption)
  }
}

extension View {
  /// "Not a Subscription", confirmed: a swipe or a stray tap must not end the tracking of a real
  /// one, and the way back is not on this screen.
  func notSubscriptionConfirmation(_ sub: Binding<Subscription?>, feed: Feed, done: @escaping () -> Void = {}) -> some View {
    let name = sub.wrappedValue.map { $0.merchant ?? $0.key } ?? ""
    return confirmationDialog(
      "Is \(name) not a subscription?",
      isPresented: Binding(get: { sub.wrappedValue != nil }, set: { if !$0 { sub.wrappedValue = nil } }),
      titleVisibility: .visible
    ) {
      Button("Not a Subscription", role: .destructive) {
        if let key = sub.wrappedValue?.key { feed.apply(.subscription(merchant: key, yes: false)) }
        sub.wrappedValue = nil
        done()
      }
    } message: {
      Text("It leaves Subscriptions and its reminders stop; its payments stay. To bring it back, open one of its payments: Mark as Subscription.")
    }
  }
}

extension View {
  /// Why the last read or save failed, on top of a tab other than Payments (whose header says it
  /// already): a correction that could not be saved never fails silently.
  func problemBanner(_ feed: Feed) -> some View {
    safeAreaInset(edge: .top) {
      if let problem = feed.problem {
        HStack {
          Label(problem, systemImage: "exclamationmark.triangle.fill")
            .font(.caption)
            .foregroundStyle(.orange)
          Spacer(minLength: 0)
          #if os(iOS)
          if problem.contains("iCloud") {
            Link("Settings", destination: URL(string: UIApplication.openSettingsURLString)!).font(.caption.bold())
          }
          #endif
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
      }
    }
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
      Button { month = month.previous } label: { Label("Previous Month", systemImage: "chevron.left").labelStyle(.iconOnly) }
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
      Button { month = month.next } label: { Label("Next Month", systemImage: "chevron.right").labelStyle(.iconOnly) }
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
  let feed: Feed
  let sub: Subscription
  let payments: [Push]
  let now: Date
  let calendar: Calendar
  @Environment(\.dismiss) private var dismiss
  @State private var dropping: Subscription?

  var body: some View {
    // A stack of its own: each payment opens like everywhere else.
    NavigationStack { content }
    .notSubscriptionConfirmation($dropping, feed: feed) { dismiss() }
    #if os(macOS)
    .frame(minWidth: 420, idealWidth: 420, minHeight: 480, idealHeight: 480)
    #endif
  }

  private var content: some View {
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
        NavigationLink {
          PaymentView(feed: feed, original: push, now: now, calendar: calendar)
        } label: {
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
      }
      .listStyle(.inset)
      Divider()
      HStack {
        if feed.canCorrect {
          Button("Not a Subscription…", role: .destructive) { dropping = sub }
        }
        Spacer()
        Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
      }
      .padding(12)
    }
  }
}
