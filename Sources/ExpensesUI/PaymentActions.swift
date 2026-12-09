import ExpensesCore
import SwiftUI

/// What changes a payment: one list for the payment screen's ⋯ menu and a row's long press, so
/// both say the same things with the same icons and ask the same confirmations (owner
/// 2026-12-08: a gesture must not drop a subscription without asking). Each choice is a
/// correction line, as everywhere; the alerts and dialogs it opens are attached by the screen
/// (`newCategoryAlert`, `fixAmountAlert`, `deleteConfirmation`, `notSubscriptionConfirmation`).
struct PaymentActions: View {
  let feed: Feed
  let push: Push
  /// The category menus: the long press has them; the payment screen has its own category row.
  var categories = false
  @Binding var naming: Push?
  @Binding var fixing: Push?
  @Binding var deleting: Push?
  @Binding var dropping: Subscription?

  var body: some View {
    if feed.canCorrect, let id = push.id {
      let key = Feed.shopKey(push)
      let subscription = key.flatMap { key in feed.subscriptions.first { $0.key == key } }
      if categories {
        // This payment first: the default (owner 2026-12-09).
        categoryMenu("Category for This Payment", every: false)
        if key != nil { categoryMenu("Category for Every \(PaymentActions.name(push))", every: true) }
        Divider()
      }
      if push.amount != nil {
        Button("Fix Amount…", systemImage: "pencil") { fixing = push }
      }
      if push.isHidden {
        Button("Unhide", systemImage: "eye") { feed.apply(.unhide(id: id)) }
      } else {
        Button("Hide (Not Counted)", systemImage: "eye.slash") { feed.apply(.hide(id: id)) }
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
  }

  private func categoryMenu(_ title: String, every: Bool) -> some View {
    Menu(title, systemImage: every ? "square.stack" : "tag") {
      ForEach(feed.categories, id: \.self) { name in
        Button {
          feed.setCategory(name, of: push, everyPayment: every)
        } label: {
          Label(name.capitalized, systemImage: name == push.shownCategory ? "checkmark" : CategoryStyle(name, look: feed.looks[name]).symbol)
        }
      }
      Divider()
      Button("New Category…", systemImage: "plus") { naming = push }
    }
  }

  /// The shop as the row prints it, else the notification's title.
  static func name(_ push: Push) -> String {
    push.merchant.flatMap { $0.isEmpty ? nil : $0 } ?? push.title
  }
}

extension View {
  /// A new category typed for a payment: for it alone, or for every payment of its shop.
  func newCategoryAlert(_ push: Binding<Push?>, feed: Feed) -> some View {
    modifier(NewCategoryAlert(push: push, feed: feed))
  }

  /// A payment's amount typed again (the bank's notification had it wrong).
  func fixAmountAlert(_ push: Binding<Push?>, feed: Feed) -> some View {
    modifier(FixAmountAlert(push: push, feed: feed))
  }
}

private struct NewCategoryAlert: ViewModifier {
  @Binding var push: Push?
  let feed: Feed
  @State private var name = ""

  func body(content: Content) -> some View {
    content
      .alert("New Category", isPresented: Binding(get: { push != nil }, set: { if !$0 { push = nil } })) {
        TextField("Name, e.g. health", text: $name)
        Button("Cancel", role: .cancel) { push = nil }
        Button("This Payment") { save(everyPayment: false) }
        if let push, Feed.shopKey(push) != nil {
          Button("Every \(PaymentActions.name(push)) Payment") { save(everyPayment: true) }
        }
      }
      .onChange(of: push?.id) { name = "" }
  }

  private func save(everyPayment: Bool) {
    let value = name.trimmingCharacters(in: .whitespaces).lowercased()
    if let push, !value.isEmpty { feed.setCategory(value, of: push, everyPayment: everyPayment) }
    push = nil
  }
}

private struct FixAmountAlert: ViewModifier {
  @Binding var push: Push?
  let feed: Feed
  @State private var text = ""

  func body(content: Content) -> some View {
    content
      .alert("Fix Amount", isPresented: Binding(get: { push != nil }, set: { if !$0 { push = nil } })) {
        TextField("Tenge", text: $text)
          #if os(iOS)
          .keyboardType(.numbersAndPunctuation) // a refund is negative: the decimal pad has no minus
          #endif
        Button("Cancel", role: .cancel) { push = nil }
        Button("Save") {
          if let id = push?.id, let value = Money.amount(text) { feed.apply(.amount(id: id, value: value)) }
          push = nil
        }
      } message: {
        // In tenge, whatever the base: a correction is the tenge the bank meant.
        Text(push.map { "\(PaymentActions.name($0)): \(Money.text($0.tenge ?? $0.value ?? 0, code: Currency.tenge)) now" } ?? "")
      }
      .onChange(of: push?.id) { text = push.map { Money.typed($0.tenge ?? $0.value ?? 0) } ?? "" }
  }
}

/// A payment's category as a grid of the owner's categories, for this payment or for every
/// payment of its shop, chosen before it opens and said at its top (owner 2026-11-25: Wolt
/// delivers different things; 2026-12-09: this payment by default). Every payment leaves the
/// ones set one by one as they are, unless asked. One tap sets it and closes; a new one is typed
/// below the grid.
struct CategoryGrid: View {
  let feed: Feed
  let push: Push
  let every: Bool
  @Environment(\.dismiss) private var dismiss
  @State private var handSetToo = false
  @State private var newName = ""

  var body: some View {
    let current = push.shownCategory
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 18) {
          if every, let key = Feed.shopKey(push) {
            let count = feed.history(of: key).count
            let handSet = feed.handSet(at: key, except: push)
            Label("Moves every payment of this shop (\(count)), and the ones to come", systemImage: "square.stack")
              .font(.subheadline).foregroundStyle(.secondary)
            if handSet > 0 {
              Toggle("Also the \(handSet) set one by one", isOn: $handSetToo)
            }
          } else {
            Label("Moves this payment only", systemImage: "tag").font(.subheadline).foregroundStyle(.secondary)
          }
          LazyVGrid(columns: [GridItem(.adaptive(minimum: 80), spacing: 12)], spacing: 16) {
            ForEach(feed.categories, id: \.self) { name in
              Button { pick(name) } label: {
                VStack(spacing: 6) {
                  CategoryIcon(category: name, size: 46)
                    .overlay(alignment: .bottomTrailing) {
                      if name == current {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.white, .tint).font(.body)
                          .offset(x: 4, y: 4)
                      }
                    }
                  Text(name.capitalized).font(.caption).lineLimit(1)
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
              }
              .buttonStyle(.plain)
              .accessibilityElement(children: .combine)
              .accessibilityAddTraits(name == current ? .isSelected : [])
            }
          }
          HStack {
            TextField("New category, e.g. health", text: $newName)
              .textFieldStyle(.roundedBorder)
              .onSubmit(addNew)
            Button("Add", action: addNew).disabled(cleaned.isEmpty)
          }
        }
        .padding()
      }
      .navigationTitle(PaymentActions.name(push))
      #if os(iOS)
      .navigationBarTitleDisplayMode(.inline)
      #endif
      .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
    }
    .environment(\.categoryLooks, feed.looks)
    .presentationDetents([.medium, .large])
    #if os(macOS)
    .frame(minWidth: 420, minHeight: 360)
    #endif
  }

  private var cleaned: String { newName.trimmingCharacters(in: .whitespaces).lowercased() }

  private func addNew() {
    guard !cleaned.isEmpty else { return }
    pick(cleaned)
  }

  private func pick(_ name: String) {
    feed.setCategory(name, of: push, everyPayment: every, handSetToo: handSetToo)
    dismiss()
  }
}
