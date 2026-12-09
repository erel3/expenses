import Charts
import ExpensesCore
import SwiftUI

/// The Spending tab, its own view with its own state: typing in its search or an alert redraws
/// this tab only, not the others (design review 2026-12-08). A month: its ring, its categories as
/// chips (one picked filters the list and links to its twelve months and shops), its payments by
/// day. It took in the Categories tab, which showed the same month the other way round (owner
/// 2026-12-09: "99% same work"); managing categories went to Settings.
struct PaymentsTab: View {
  let feed: Feed
  let now: Date
  let calendar: Calendar
  /// Add Expense, also opened from outside (the widget's or Siri's Add: `Feed.wantsAdd`).
  @Binding var adding: Bool
  /// The empty state's Open Settings.
  let openSettings: () -> Void
  @State private var month: Month
  @State private var category: String?
  @State private var showHidden = false
  /// Search over every month: shops and payments (the tab's search field).
  @State private var query = ""
  /// Search shows the 20 shops that spent most until asked for all.
  @State private var allShops = false
  /// The payment a new category is being typed for (a row's long press).
  @State private var naming: Push?
  /// The payment whose amount is being corrected.
  @State private var fixing: Push?
  @State private var deleting: Push?
  /// A payment's subscription about to be dropped from its long press, waiting for confirmation.
  @State private var droppingFromPayment: Subscription?

  init(feed: Feed, now: Date, calendar: Calendar, adding: Binding<Bool>, openSettings: @escaping () -> Void) {
    self.feed = feed
    self.now = now
    self.calendar = calendar
    _adding = adding
    self.openSettings = openSettings
    _month = State(initialValue: Month(now, calendar: calendar))
  }

  var body: some View {
    NavigationStack {
      Group {
        if query.trimmingCharacters(in: .whitespaces).isEmpty { payments } else { searchResults }
      }
        .searchable(text: $query, prompt: "Shops, categories, amounts")
        .onChange(of: query) { allShops = false }
        .navigationTitle("Spending")
        .routes(feed: feed, now: now, calendar: calendar)
        // Midnight into a new month: the month shown moves with it when it was the current one.
        .onChange(of: Month(now, calendar: calendar)) { old, new in if month == old { month = new } }
        .toolbar {
          if feed.add != nil {
            ToolbarItem(placement: .primaryAction) {
              Button { adding = true } label: { Label("Add Expense", systemImage: "plus") }
            }
          }
        }
    }
    // On the stack, not its root's toolbar: asked for (⌘N, a shortcut) while a page is open, it
    // opened only after going back.
    .sheet(isPresented: $adding) {
      if let add = feed.add { AddExpenseView(categories: feed.categories, save: add) }
    }
  }

  /// One list for the whole tab, the month header and category chips included: on the iPhone a
  /// pull anywhere is the one refresh, and nothing scrolls on its own (the chips once sat in their
  /// own scroll view, which iOS gave a second pull-to-refresh and let drag every way).
  private var payments: some View {
    let monthPushes = feed.pushes(in: month, calendar: calendar)
    let inMonth = Ledger.payments(monthPushes)
    let totals = Ledger.byCategory(inMonth)
    // Greyed rows too (salary, own moves): hidden, they had no way back.
    let hiddenInMonth = monthPushes.filter { $0.amount != nil && $0.isHidden }
    // Salary, own moves: in the list, greyed, out of every total (owner: "shown in whole list").
    let greyed = Ledger.notSpending(monthPushes)
    // A category the month no longer has (its last payment moved to another) is no filter: the
    // chip is gone, so the list would stand empty with nothing to undo it.
    let category = category.flatMap { picked in totals.contains { $0.category == picked } ? picked : nil }
    let listed = (showHidden ? (inMonth + hiddenInMonth) : inMonth) + (category == nil ? greyed : [])
    let shown = category.map { picked in listed.filter { $0.shownCategory == picked } } ?? listed
    return List {
      Section {
        VStack(alignment: .leading, spacing: 12) {
          let total = Ledger.total(shown)
          let parts = totals.filter { $0.value > 0 }
          HStack(alignment: .firstTextBaseline) {
            MonthPicker(month: $month, totals: feed.totals(calendar: calendar), now: now, calendar: calendar)
            Spacer()
            if parts.isEmpty {
              Text(Money.text(total)).font(.title.bold().monospacedDigit())
            }
          }
          if !parts.isEmpty { ring(parts, picked: category, total: total) }
          if let pace = pace(Ledger.total(category.map { picked in inMonth.filter { $0.shownCategory == picked } } ?? inMonth),
                             category: category) {
            Text(pace).font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity)
          }
          FlowLayout(spacing: 8) {
            ForEach(totals, id: \.category) { total in chip(total, picked: category) }
          }
          if !hiddenInMonth.isEmpty {
            Toggle("Show hidden (\(hiddenInMonth.count))", isOn: $showHidden)
              .font(.caption)
              .foregroundStyle(.secondary)
          }
          status
          if feed.isSample { SampleBanner(feed: feed) }
          // What waits for the owner: new shops to sort, the own-card question. The month going on only.
          if month == Month(now, calendar: calendar) { ToReview(feed: feed, now: now, calendar: calendar) }
        }
        .listRowSeparator(.hidden)
        // Its own row: inside the header's, a tap on a chip would open it.
        if let category {
          NavigationLink(value: Route.category(category, month)) {
            Label("\(category.capitalized): 12 months and shops", systemImage: "chart.bar")
          }
        }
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
          Button("Open Settings", action: openSettings)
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
            NavigationLink(value: Route.payment(push)) {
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
    .onChange(of: month) { self.category = nil }
    .onChange(of: totals.map(\.category)) { _, names in
      if let picked = self.category, !names.contains(picked) { self.category = nil }
    }
    .sensoryFeedback(.selection, trigger: month)
    .sensoryFeedback(.selection, trigger: category)
    .newCategoryAlert($naming, feed: feed)
    .fixAmountAlert($fixing, feed: feed)
    .deleteConfirmation($deleting, feed: feed)
    .notSubscriptionConfirmation($droppingFromPayment, feed: feed)
  }

  /// "12% less than by this day last month" for the month going on; a past month against the
  /// whole month before it. The category picked counts on both sides; nothing when either is 0.
  private func pace(_ spent: Double, category: String?) -> String? {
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
            NavigationLink(value: Route.shop(shop.key)) {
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
            NavigationLink(value: Route.payment(push)) {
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

  private func chip(_ total: CategoryTotal, picked category: String?) -> some View {
    let picked = category == total.category
    return Button {
      withAnimation(.snappy) { self.category = picked ? nil : total.category }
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

  /// The month as a ring, one arc per category in its colour (the picked one stands out), what
  /// the list shows in the middle.
  private func ring(_ parts: [CategoryTotal], picked: String?, total: Double) -> some View {
    Chart(parts, id: \.category) { part in
      SectorMark(angle: .value("Spent", part.value), innerRadius: .ratio(0.68), angularInset: 1.5)
        .cornerRadius(3)
        .foregroundStyle(CategoryStyle(part.category, look: feed.looks[part.category]).color)
        .opacity(picked == nil || picked == part.category ? 1 : 0.25)
        .accessibilityLabel(part.category.capitalized)
        .accessibilityValue(Money.text(part.value))
    }
    .chartLegend(.hidden)
    .chartBackground { _ in
      VStack(spacing: 0) {
        Text(Money.text(total)).font(.title2.bold().monospacedDigit())
          .contentTransition(.numericText(value: total))
        Text(picked?.capitalized ?? "spent").font(.caption).foregroundStyle(.secondary)
      }
    }
    .animation(.snappy, value: total)
    .frame(height: 170)
    .padding(.vertical, 4)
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
