import ExpensesCore
import SwiftUI

/// Where a link inside a tab goes: a payment, a shop, a category's month. Links carry the value
/// and the stack's root makes the page (`routes`), so an open page never hangs on the row that
/// opened it: a payment moved out of a filtered list, or a list redrawn by a read, once left the
/// page open but empty (owner, 2026-12-09).
enum Route: Hashable {
  case payment(Push, fromShop: Bool = false)
  case shop(String)
  case category(String, Month)
  /// The transfers one own-card question is about: that card's, whatever the questions' order
  /// becomes (a link made from "the first question" swapped cards under the open page).
  case ownCard(OwnQuestion)
}

extension View {
  /// Declared once per NavigationStack, on its root.
  func routes(feed: Feed, now: Date, calendar: Calendar) -> some View {
    navigationDestination(for: Route.self) { route in
      switch route {
      case let .payment(push, fromShop):
        PaymentView(feed: feed, original: push, now: now, calendar: calendar, fromShop: fromShop)
      case let .shop(key):
        ShopView(feed: feed, key: key, now: now, calendar: calendar)
      case let .category(name, month):
        CategoryView(feed: feed, name: name, month: month, now: now, calendar: calendar)
      case let .ownCard(question):
        OwnCardTransfers(feed: feed, question: question, now: now, calendar: calendar)
      }
    }
  }
}
