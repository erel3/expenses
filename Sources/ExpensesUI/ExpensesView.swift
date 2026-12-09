import ExpensesCore
import Observation
import SwiftUI

/// The app: Spending, Subscriptions, Notifications and Settings as tabs. One TabView for both
/// devices: a sidebar on the Mac, the floating tab bar at the bottom on the iPhone.
public struct ExpensesView<Settings: View>: View {
  let feed: Feed
  /// A moment and calendar to show (render tests); nil: the clock's, kept current below.
  let fixedNow: Date?
  let fixedCalendar: Calendar?
  /// The Mac makes the window once and keeps it: what was "now" then must move on at midnight,
  /// and the calendar with a new time zone (a window opened Nov 30 showed November on Dec 1).
  @State private var clock = Date.now
  @State private var zone = Calendar.current
  var now: Date { fixedNow ?? clock }
  var calendar: Calendar { fixedCalendar ?? zone }
  /// A tapped notification's subscription, until the list has it (a launch: before the first read).
  @State private var opening: String?
  /// The app's own settings rows (import statements, open at login, updates), as Form sections.
  let settings: Settings
  @State private var adding = false
  @State private var tab: Page
  /// The subscription whose payments are open.
  @State private var history: Subscription?
  /// A subscription about to be marked "not a subscription", waiting for its confirmation.
  @State private var droppingSubscription: Subscription?

  enum Page { case payments, subscriptions, notifications, settings }

  public init(feed: Feed, now: Date? = nil, calendar: Calendar? = nil, @ViewBuilder settings: () -> Settings) {
    self.init(feed: feed, now: now, calendar: calendar, tab: .payments, settings: settings)
  }

  init(feed: Feed, now: Date?, calendar: Calendar?, tab: Page, @ViewBuilder settings: () -> Settings) {
    self.feed = feed
    _tab = State(initialValue: tab)
    fixedNow = now
    fixedCalendar = calendar
    self.settings = settings()
  }

  public var body: some View {
    TabView(selection: $tab) {
      Tab("Spending", systemImage: "chart.pie", value: Page.payments) {
        PaymentsTab(feed: feed, now: now, calendar: calendar, adding: $adding) { tab = .settings }
      }
      // Only once a renewal was found (owner 2026-12-09: most people have none; "subscriptions" the
      // category is another thing, on Spending).
      if !feed.subscriptions.isEmpty {
        Tab("Subscriptions", systemImage: "repeat", value: Page.subscriptions) {
          NavigationStack {
            subscriptionsList.navigationTitle("Subscriptions").problemBanner(feed).routes(feed: feed, now: now, calendar: calendar)
          }
        }
      }
      // Every captured notification, by app, and what became of it; the count is what no rule took.
      Tab("Notifications", systemImage: "bell", value: Page.notifications) {
        NavigationStack {
          NotificationsView(feed: feed, now: now, calendar: calendar).problemBanner(feed).routes(feed: feed, now: now, calendar: calendar)
        }
      }
      .badge(feed.notHandled.count)
      Tab("Settings", systemImage: "gearshape", value: Page.settings) {
        NavigationStack {
          Form {
            BanksSection(feed: feed)
            Section {
              NavigationLink("Categories") { CategoriesSettings(feed: feed) }
            }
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
            .routes(feed: feed, now: now, calendar: calendar)
        }
      }
    }
    // Every page and sheet closes when the sample starts or ends: one left open on a sample
    // payment wrote its corrections into the real files after the end.
    .id(feed.isSample)
    .environment(\.categoryLooks, feed.looks)
    #if canImport(UserNotifications)
    .onAppear {
      SubscriptionNotifier.open = { key in
        opening = key
        openTapped()
      }
    }
    .onChange(of: feed.subscriptions.map(\.key)) { openTapped() }
    #endif
    .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in clock = .now }
    .onReceive(NotificationCenter.default.publisher(for: .NSSystemClockDidChange)) { _ in clock = .now }
    .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in
      zone = .current
      clock = .now
    }
    .onChange(of: scenePhase) { _, phase in if phase == .active { clock = .now } }
    // The last one marked "not a subscription": its tab goes, so does the page.
    .onChange(of: feed.subscriptions.isEmpty) { _, none in if none, tab == .subscriptions { tab = .payments } }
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

  @Environment(\.scenePhase) private var scenePhase

  /// The tapped subscription's payments, once the list has it; its tab only then (it may not be
  /// there: none found yet, or the last one marked "not a subscription").
  private func openTapped() {
    guard let key = opening, let subscription = feed.subscriptions.first(where: { $0.key == key }) else { return }
    opening = nil
    tab = .subscriptions
    history = subscription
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
    NavigationStack { content.routes(feed: feed, now: now, calendar: calendar) }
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
        NavigationLink(value: Route.payment(push)) {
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
