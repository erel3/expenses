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

/// One payment, opened from the Payments list: what, when, from where; its category (this
/// payment, or every payment of its shop); its shop's payments; every correction the long press
/// offers. Each choice is a correction line, as everywhere.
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

  private var push: Push { feed.current(original) }
  private var name: String { push.merchant.flatMap { $0.isEmpty ? nil : $0 } ?? push.title }

  var body: some View {
    let push = push
    let key = Feed.shopKey(push)
    let shop = key.map { Ledger.history(feed.pushes, of: $0) } ?? []
    Form {
      Section {
        VStack(alignment: .leading, spacing: 6) {
          Text(name).font(.title3.bold()).fixedSize(horizontal: false, vertical: true)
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
        if let date = push.date {
          LabeledContent("When", value: push.isDateOnly
            ? date.formatted(Date.FormatStyle(timeZone: calendar.timeZone).day().month(.wide).year())
            : date.formatted(Date.FormatStyle(timeZone: calendar.timeZone).day().month(.wide).year().hour().minute()))
        }
        LabeledContent("From", value: PaymentView.source(push, calendar: calendar))
      }
      if feed.canCorrect, push.id != nil, push.amount != nil {
        Section {
          CategoryPicker(title: "This payment", selection: push.shownCategory, feed: feed) {
            feed.setCategory($0, of: push, everyPayment: false)
          }
          if key != nil {
            CategoryPicker(title: "Every payment of this shop", selection: Feed.shopCategory(shop), feed: feed) {
              feed.setCategory($0, of: push, everyPayment: true)
            }
          }
          Button("New Category…") {
            newCategory = ""
            naming = key != nil
          }
        } header: {
          Text("Category")
        } footer: {
          Text("A category for this payment wins over its shop's.")
        }
      }
      if let key, !shop.isEmpty {
        Section("Shop") {
          NavigationLink {
            ShopView(feed: feed, key: key, now: now, calendar: calendar)
          } label: {
            LabeledContent("\(shop.count) payment\(shop.count == 1 ? "" : "s")", value: Money.text(Ledger.total(shop)))
          }
        }
      }
      if feed.canCorrect, push.id != nil { actions(push, key: key) }
    }
    .formStyle(.grouped)
    .navigationTitle(name)
    #if os(iOS)
    .navigationBarTitleDisplayMode(.inline)
    #endif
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
    // Deleted: nothing left to show.
    .onChange(of: feed.deleted.contains { $0.id == original.id }) { _, gone in if gone { dismiss() } }
  }

  @ViewBuilder
  private func actions(_ push: Push, key: String?) -> some View {
    Section {
      if push.transfer == true, let card = push.ownKey {
        if push.kind == "own" {
          Button("Not My Own Account (Spending)") { feed.apply(.notOwn(value: card)) }
        } else {
          Button("My Own Account (Not Spending)") { feed.apply(.own(value: card)) }
        }
      }
      if let key, push.amount != nil, push.kind == nil {
        if feed.subscriptions.contains(where: { $0.key == key }) {
          Button("Not a Subscription") { feed.apply(.subscription(merchant: key, yes: false)) }
        } else {
          Button("Mark as Subscription") { feed.apply(.subscription(merchant: key, yes: true)) }
        }
      }
      if push.amount != nil {
        Button("Fix Amount…") {
          amountText = String(Int((push.value ?? 0).rounded()))
          fixing = push
        }
      }
      if let id = push.id {
        if push.isHidden {
          Button("Unhide") { feed.apply(.unhide(id: id)) }
        } else {
          Button("Hide (Not Counted)") { feed.apply(.hide(id: id)) }
        }
      }
      Button("Delete…", role: .destructive) { deleting = push }
    }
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
    let payments = Ledger.history(feed.pushes, of: key)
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
