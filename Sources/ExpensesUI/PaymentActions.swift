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
        Text(push.map { "\(PaymentActions.name($0)): \(Money.text($0.value ?? 0)) now" } ?? "")
      }
      .onChange(of: push?.id) { text = push.map { String(Int(($0.value ?? 0).rounded())) } ?? "" }
  }
}
