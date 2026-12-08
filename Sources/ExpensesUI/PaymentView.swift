import ExpensesCore
import SwiftUI

extension Feed {
  /// What "every <shop> payment" names: the merchant as it recurs ("SPOTIFY", not "Spotify
  /// P4940B0AF8"), so it covers the next invoice too; nil for a payment with no merchant.
  static func shopKey(_ push: Push) -> String? {
    if let key = push.recurring, !key.isEmpty { return key }
    guard let merchant = push.merchant, !merchant.isEmpty else { return nil }
    return merchant.uppercased()
  }

  /// A category for this payment only, or for every payment of its shop.
  func setCategory(_ value: String, of push: Push, everyPayment: Bool) {
    if everyPayment, let key = Self.shopKey(push) {
      apply(.merchantCategory(merchant: key, value: value))
    } else if let id = push.id {
      apply(.category(id: id, value: value))
    }
  }

  /// The payment as the latest read has it (a correction reads everything again).
  func current(_ push: Push) -> Push {
    guard let id = push.id else { return push }
    return pushes.first { $0.id == id } ?? push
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
  @Environment(\.dismiss) private var dismiss
  /// A new category being typed; true when for every payment of the shop.
  @State private var naming: Bool?
  @State private var newCategory = ""
  @State private var fixing: Push?
  @State private var amountText = ""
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
          Menu { actions(push, key: key, subscription: subscription) } label: { Label("Change", systemImage: "ellipsis.circle") }
        }
      }
    }
    .alert("New category", isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
      TextField("Name, e.g. health", text: $newCategory)
      Button("Cancel", role: .cancel) { naming = nil }
      Button("This Payment") { saveNew(everyPayment: false) }
      if naming == true { Button("Every Payment of This Shop") { saveNew(everyPayment: true) } }
    }
    .alert("Fix amount", isPresented: Binding(get: { fixing != nil }, set: { if !$0 { fixing = nil } })) {
      TextField("Tenge", text: $amountText)
      Button("Cancel", role: .cancel) { fixing = nil }
      Button("Save") {
        let value = Double(amountText.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: ",", with: "."))
        if let fixing, let id = fixing.id, let value { feed.apply(.amount(id: id, value: value)) }
        fixing = nil
      }
    } message: {
      Text("\(name): \(Money.text(push.value ?? 0)) now")
    }
    .deleteConfirmation($deleting, feed: feed)
    .notSubscriptionConfirmation($dropping, feed: feed)
    // Deleted: nothing left to show.
    .onChange(of: feed.deleted.contains { $0.id == original.id }) { _, gone in if gone { dismiss() } }
  }

  /// The icon, the shop, the amount, the day.
  private func header(_ push: Push) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .center, spacing: 12) {
        CategoryIcon(category: push.shownCategory, size: 44)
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
          .strikethrough(push.isHidden)
        if let original = Money.original(push) {
          Text(original).font(.title3.monospacedDigit()).foregroundStyle(.secondary)
        }
      }
      if let note = status(push) { Text(note).font(.caption).foregroundStyle(.secondary) }
    }
    .padding(.vertical, 4)
  }

  /// The category as one row: a menu to change it for this payment or for the whole shop.
  @ViewBuilder
  private func category(_ push: Push, key: String?) -> some View {
    let current = push.shownCategory
    let shown = Label(current.capitalized, systemImage: CategoryStyle(current, look: feed.looks[current]).symbol)
    if canChange, push.amount != nil {
      Menu {
        Menu("This Payment") { categoryChoices(current) { feed.setCategory($0, of: push, everyPayment: false) } }
        if key != nil {
          Menu("Every Payment of This Shop") { categoryChoices(current) { feed.setCategory($0, of: push, everyPayment: true) } }
        }
        Button("New Category…") {
          newCategory = ""
          naming = key != nil
        }
      } label: {
        LabeledContent("Category") { shown }
      }
    } else {
      LabeledContent("Category") { shown }
    }
  }

  private func categoryChoices(_ current: String, pick: @escaping (String) -> Void) -> some View {
    ForEach(feed.categories, id: \.self) { name in
      Button { pick(name) } label: {
        Label(name.capitalized, systemImage: name == current ? "checkmark" : CategoryStyle(name, look: feed.looks[name]).symbol)
      }
    }
  }

  /// What this payment says about its shop: how often, how much, the one before it.
  private func shopSection(_ push: Push, key: String, shop: [Push]) -> some View {
    let total = Ledger.total(shop)
    let date = push.date ?? now
    // `shop` is newest first: the first one older than this payment.
    let before = shop.first { ($0.date ?? .distantFuture) < date && $0.id != push.id }
    let month = Month(date, calendar: calendar)
    let inMonth = shop.filter { $0.date.map { Month($0, calendar: calendar) == month } ?? false }
    return Section {
      NavigationLink {
        ShopView(feed: feed, key: key, now: now, calendar: calendar)
      } label: {
        LabeledContent(shop.count == 1 ? "1 payment" : "\(shop.count) payments", value: Money.text(total))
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

  /// The ⋯ menu: everything that changes the payment besides its category.
  @ViewBuilder
  private func actions(_ push: Push, key: String?, subscription: Subscription?) -> some View {
    if push.amount != nil {
      Button("Fix Amount…", systemImage: "pencil") {
        amountText = String(Int((push.value ?? 0).rounded()))
        fixing = push
      }
    }
    if let id = push.id {
      if push.isHidden {
        Button("Unhide", systemImage: "eye") { feed.apply(.unhide(id: id)) }
      } else {
        Button("Hide (Not Counted)", systemImage: "eye.slash") { feed.apply(.hide(id: id)) }
      }
    }
    if let key, push.amount != nil, push.kind == nil {
      if let subscription {
        Button("Not a Subscription…", systemImage: "repeat") { dropping = subscription }
      } else {
        Button("Mark as Subscription", systemImage: "repeat") { feed.apply(.subscription(merchant: key, yes: true)) }
      }
    }
    if push.transfer == true, let card = push.ownKey {
      if push.kind == "own" {
        Button("Not My Own Account (Spending)", systemImage: "person") { feed.apply(.notOwn(value: card)) }
      } else {
        Button("My Own Account (Not Spending)", systemImage: "person.crop.circle.badge.checkmark") { feed.apply(.own(value: card)) }
      }
    }
    Divider()
    Button("Delete…", systemImage: "trash", role: .destructive) { deleting = push }
  }

  private func saveNew(everyPayment: Bool) {
    let value = newCategory.trimmingCharacters(in: .whitespaces).lowercased()
    if !value.isEmpty { feed.setCategory(value, of: push, everyPayment: everyPayment) }
    naming = nil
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

  var body: some View {
    let payments = feed.history(of: key)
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
            feed.apply(.merchantCategory(merchant: key, value: $0))
          }
        }
      } footer: {
        if feed.canCorrect { Text("For every payment of this shop, past and future.") }
      }
      Section("Payments") {
        ForEach(payments, id: \.self) { push in
          NavigationLink {
            PaymentView(feed: feed, original: push, now: now, calendar: calendar)
          } label: {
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
