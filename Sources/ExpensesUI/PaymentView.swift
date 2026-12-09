import ExpensesCore
import SwiftUI

extension Feed {
  /// What "every <shop> payment" names: the merchant as it recurs ("SPOTIFY", not "Spotify
  /// P4940B0AF8"), so it covers the next invoice too; nil for a payment that has no shop (no
  /// merchant, a transfer, money in: their page showed Other and "(0)" payments).
  static func shopKey(_ push: Push) -> String? {
    guard let key = push.recurring, !key.isEmpty else { return nil }
    return key
  }

  /// A category for this payment only, or for every payment of its shop.
  /// `everyPayment`: the shop's, but for the payments set one by one unless `handSetToo`; the
  /// payment it was asked on moves either way (it is the one the owner is looking at).
  func setCategory(_ value: String, of push: Push, everyPayment: Bool, handSetToo: Bool = false) {
    if everyPayment, let key = Self.shopKey(push) {
      var changes: [Correction] = [.merchantCategory(merchant: key, value: value, handSetToo: handSetToo)]
      if !handSetToo, push.handCategory == true, let id = push.id { changes.append(.category(id: id, value: value)) }
      apply(changes)
    } else if let id = push.id {
      apply(.category(id: id, value: value))
    }
  }

  /// A shop's payments whose category was set one by one: a shop's category passes them by.
  func handSet(at key: String, except push: Push? = nil) -> Int {
    history(of: key).count { $0.handCategory == true && ($0.id == nil || $0.id != push?.id) }
  }

  /// The payment as the latest read has it (a correction reads everything again), also when a
  /// statement row took its place (its id among the row's aliases): looked up, not searched.
  func current(_ push: Push) -> Push {
    guard let id = push.id else { return push }
    return payment(madeFrom: id) ?? push
  }

  /// The category most of a shop's payments show: its rule's, as a payment's own may differ.
  static func shopCategory(_ payments: [Push]) -> String {
    Dictionary(grouping: payments, by: \.shownCategory).max { ($0.value.count, $1.key) < ($1.value.count, $0.key) }?.key ?? "other"
  }
}

/// The owner's categories as a picker with their icons: a pushed list on the iPhone, a menu on
/// the Mac.
struct CategoryPicker: View {
  let title: String
  let selection: String
  let feed: Feed
  let pick: (String) -> Void

  var body: some View {
    Picker(title, selection: Binding(get: { selection }, set: pick)) {
      // The current one even when the list does not have it yet (a read in flight): never blank.
      ForEach(feed.categories.contains(selection) ? feed.categories : feed.categories + [selection], id: \.self) { name in
        Label(name.capitalized, systemImage: CategoryStyle(name, look: feed.looks[name]).symbol).tag(name)
      }
    }
    #if os(iOS)
    .pickerStyle(.navigationLink)
    #endif
  }
}

/// One payment, opened from a list. What the screen is about is the payment: what, how much,
/// when, its category; then what it says about the shop (how often, how much, the one before),
/// the subscription it belongs to, and the notification the bank sent. Changing things is out of
/// the way (owner, 2026-12-08: "it tries me to manage it"): the category is one menu row, the
/// rest (fix the amount, hide, subscription, own account, delete) sits in the ⋯ menu. Each
/// choice is a correction line, as everywhere.
struct PaymentView: View {
  let feed: Feed
  let original: Push
  let now: Date
  let calendar: Calendar
  /// Opened from its shop's page: no link back to it.
  var fromShop = false
  @Environment(\.dismiss) private var dismiss
  /// The grid open: for this payment, or every payment of its shop.
  @State private var picking: Bool?
  @State private var fixing: Push?
  @State private var deleting: Push?
  @State private var dropping: Subscription?

  private var push: Push { feed.current(original) }
  private var name: String { push.merchant.flatMap { $0.isEmpty ? nil : $0 } ?? push.title }
  private var canChange: Bool { feed.canCorrect && push.id != nil }

  var body: some View {
    let push = push
    let key = Feed.shopKey(push)
    let shop = key.map { feed.history(of: $0) } ?? []
    let subscription = key.flatMap { key in feed.subscriptions.first { $0.key == key } }
    Form {
      Section {
        header(push)
        category(push, key: key)
      }
      if let key, !shop.isEmpty { shopSection(push, key: key, shop: shop) }
      if let subscription {
        Section("Subscription") {
          LabeledContent("Charged", value: subscription.cadence)
          if !subscription.isStopped, let next = subscription.nextDate(calendar: calendar) {
            LabeledContent("Next", value: Dates.day(next, now: now, calendar: calendar))
          } else if subscription.isStopped {
            LabeledContent("Next", value: "No charge when expected")
          }
        }
      }
      Section("From the bank") {
        LabeledContent("Source", value: PaymentView.source(push, calendar: calendar))
        if !push.app.isEmpty, push.app != "Manual" {
          VStack(alignment: .leading, spacing: 4) {
            Text(push.title).font(.callout.bold())
            Text(push.body).font(.callout).foregroundStyle(.secondary)
          }
          .textSelection(.enabled)
          .padding(.vertical, 2)
        }
      }
    }
    .formStyle(.grouped)
    .navigationTitle(name)
    #if os(iOS)
    .navigationBarTitleDisplayMode(.inline)
    #endif
    .toolbar {
      if canChange {
        ToolbarItem(placement: .primaryAction) {
          Menu {
            PaymentActions(feed: feed, push: push, naming: .constant(nil), fixing: $fixing, deleting: $deleting, dropping: $dropping)
          } label: {
            Label("Change", systemImage: "ellipsis")
          }
        }
      }
    }
    .sensoryFeedback(.success, trigger: push.shownCategory)
    .sheet(isPresented: Binding(get: { picking != nil }, set: { if !$0 { picking = nil } })) {
      CategoryGrid(feed: feed, push: push, every: picking ?? false)
    }
    .fixAmountAlert($fixing, feed: feed)
    .deleteConfirmation($deleting, feed: feed)
    .notSubscriptionConfirmation($dropping, feed: feed)
    // Deleted: nothing left to show.
    .onChange(of: feed.deleted.contains { $0.id == original.id }) { _, gone in if gone { dismiss() } }
  }

  /// The icon, the shop, the amount, the day.
  private func header(_ push: Push) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .center, spacing: 12) {
        // The icon is the first thing tapped to change the category: it opens the grid too.
        CategoryIcon(category: push.shownCategory, size: 44)
          .onTapGesture { if canPick(push) { picking = false } }
          .accessibilityAddTraits(canPick(push) ? .isButton : [])
        VStack(alignment: .leading, spacing: 2) {
          Text(name).font(.headline).fixedSize(horizontal: false, vertical: true)
          if let date = push.date {
            Text(push.isDateOnly
              ? date.formatted(Date.FormatStyle(timeZone: calendar.timeZone).weekday(.wide).day().month(.wide).year())
              : date.formatted(Date.FormatStyle(timeZone: calendar.timeZone).weekday(.wide).day().month(.wide).year().hour().minute()))
              .font(.subheadline).foregroundStyle(.secondary)
          }
        }
      }
      HStack(alignment: .firstTextBaseline) {
        Text(push.isMoneyIn ? "+" + Money.text(push.value ?? 0) : Money.text(push.value ?? 0))
          .font(.largeTitle.bold().monospacedDigit())
          .contentTransition(.numericText(value: push.value ?? 0))
          .animation(.snappy, value: push.value)
          .strikethrough(push.isHidden)
        if let original = Money.original(push) {
          Text(original).font(.title3.monospacedDigit()).foregroundStyle(.secondary)
        }
      }
      if let note = status(push) { Text(note).font(.caption).foregroundStyle(.secondary) }
    }
    .padding(.vertical, 4)
  }

  /// The category, said before the grid opens what a pick moves (owner 2026-12-09): this payment
  /// (the default, the icon too), and below it every payment of its shop.
  @ViewBuilder
  private func category(_ push: Push, key: String?) -> some View {
    let current = push.shownCategory
    let shown = Label(current.capitalized, systemImage: CategoryStyle(current, look: feed.looks[current]).symbol)
    if canPick(push) {
      pickRow("This Payment", value: shown, every: false)
      if let key {
        let shop = Feed.shopCategory(feed.history(of: key))
        pickRow("Every Payment of the Shop",
                value: Label(shop.capitalized, systemImage: CategoryStyle(shop, look: feed.looks[shop]).symbol), every: true)
      }
    } else {
      LabeledContent("Category") { shown }
    }
  }

  private func pickRow(_ title: String, value: some View, every: Bool) -> some View {
    Button { picking = every } label: {
      LabeledContent(title) {
        HStack(spacing: 6) {
          value
          Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
        }
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }

  private func canPick(_ push: Push) -> Bool { canChange && push.amount != nil }

  /// What this payment says about its shop: how often, how much, the one before it.
  private func shopSection(_ push: Push, key: String, shop: [Push]) -> some View {
    let total = Ledger.total(shop)
    let date = push.date ?? now
    // `shop` is newest first: the first one older than this payment.
    let before = shop.first { ($0.date ?? .distantFuture) < date && $0.id != push.id }
    let month = Month(date, calendar: calendar)
    let inMonth = shop.filter { $0.date.map { Month($0, calendar: calendar) == month } ?? false }
    return Section {
      let count = LabeledContent(shop.count == 1 ? "1 payment" : "\(shop.count) payments", value: Money.text(total))
      if fromShop {
        count
      } else {
        NavigationLink(value: Route.shop(key)) { count }
      }
      if shop.count > 1 {
        LabeledContent("Usually", value: Money.text(total / Double(shop.count)))
      }
      if let before, let day = before.date {
        LabeledContent("The one before", value: "\(Dates.day(day, now: now, calendar: calendar)) · \(Money.text(before.value ?? 0))")
      }
      if inMonth.count > 1 {
        LabeledContent("\(Dates.monthName(month, calendar: calendar))", value: "\(inMonth.count) times · \(Money.text(Ledger.total(inMonth)))")
      }
    } header: {
      Text("At this shop")
    }
  }

  private func status(_ push: Push) -> String? {
    var notes: [String] = []
    if push.isHidden { notes.append("Hidden: not counted") }
    if push.isNotSpending { notes.append("Not spending: not counted") }
    if push.isEdited { notes.append("Corrected in the app") }
    return notes.isEmpty ? nil : notes.joined(separator: " · ")
  }

  /// "Kaspi.kz · 13:05"; a statement row "Kaspi statement" with no time (the bank gives the day),
  /// or "Kaspi" with its push's time when one was merged into it.
  static func source(_ push: Push, calendar: Calendar) -> String {
    let app = push.isStatement && !push.isDateOnly ? String(push.app.dropLast(" statement".count)) : push.app
    let time = push.isDateOnly ? nil : push.date.map { Dates.time($0, calendar: calendar) }
    // A typed entry the statement absorbed is said so, never silent.
    let merged = (push.merged ?? []).contains("Manual") ? "merged with your entry" : nil
    return [app, time, merged].compactMap { $0 }.joined(separator: " · ")
  }
}

/// Every counted payment to one shop (by `recurring`), newest first: what it cost in all, when,
/// its category for every payment; tap one to open it.
struct ShopView: View {
  let feed: Feed
  let key: String
  let now: Date
  let calendar: Calendar
  @State private var handSetToo = false

  private var handSet: Int { feed.handSet(at: key) }

  var body: some View {
    let payments = feed.payments(of: key)
    let name = payments.first?.merchant ?? key
    let dates = payments.compactMap(\.date)
    let day = Date.FormatStyle(timeZone: calendar.timeZone).day().month(.abbreviated).year()
    Form {
      Section {
        VStack(alignment: .leading, spacing: 6) {
          Text(name).font(.title3.bold()).fixedSize(horizontal: false, vertical: true)
          Text(Money.text(Ledger.total(payments))).font(.largeTitle.bold().monospacedDigit())
          if let first = dates.min(), let last = dates.max() {
            Text("\(payments.count) payment\(payments.count == 1 ? "" : "s") · \(first.formatted(day)) – \(last.formatted(day))")
              .font(.caption).foregroundStyle(.secondary)
          }
        }
        .padding(.vertical, 4)
        if feed.canCorrect, !payments.isEmpty {
          CategoryPicker(title: "Category", selection: Feed.shopCategory(payments), feed: feed) {
            feed.apply(.merchantCategory(merchant: key, value: $0, handSetToo: handSetToo))
          }
          if handSet > 0 { Toggle("Also the \(handSet) set one by one", isOn: $handSetToo) }
        }
      } footer: {
        if feed.canCorrect {
          Text(handSet > 0 && !handSetToo
            ? "For every payment of this shop, past and future, but the \(handSet) given a category one by one."
            : "For every payment of this shop, past and future.")
        }
      }
      Section("Payments") {
        ForEach(payments, id: \.rowKey) { push in
          NavigationLink(value: Route.payment(push, fromShop: true)) {
            HStack {
              Text(push.date.map { $0.formatted(day) } ?? push.time).monospacedDigit()
              Spacer()
              Text(Money.text(push.value ?? 0)).monospacedDigit()
              if let original = Money.original(push) {
                Text(original).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
              }
            }
          }
        }
      }
    }
    .formStyle(.grouped)
    .navigationTitle(name)
    #if os(iOS)
    .navigationBarTitleDisplayMode(.inline)
    #endif
  }
}
