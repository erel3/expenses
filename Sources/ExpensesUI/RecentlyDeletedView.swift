import ExpensesCore
import SwiftUI

/// The ids a delete takes out: the payment, and the notifications folded into it (a statement row
/// lends its own id to nothing; its pushes would come back on their own otherwise).
private func ids(_ push: Push) -> [String] {
  [push.id].compactMap { $0 } + (push.aliases ?? [])
}

extension View {
  /// "Delete…" asks first: gone from every list and total on every device, restorable for a week.
  func deleteConfirmation(_ item: Binding<Push?>, feed: Feed) -> some View {
    confirmationDialog(
      "Delete \(item.wrappedValue?.merchant ?? item.wrappedValue?.title ?? "this")?",
      isPresented: Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } }),
      titleVisibility: .visible
    ) {
      Button("Delete", role: .destructive) {
        if let push = item.wrappedValue { feed.apply(ids(push).map { .delete(id: $0) }) }
        item.wrappedValue = nil
      }
    } message: {
      Text("Gone from every list and total on every device. Settings → Recently Deleted restores it for 7 days, then it is erased.")
    }
  }
}

/// Deleted payments and notifications, until the purge erases them.
struct RecentlyDeletedView: View {
  let feed: Feed
  let now: Date
  let calendar: Calendar

  var body: some View {
    List(feed.deleted, id: \.rowKey) { push in
      HStack(alignment: .firstTextBaseline) {
        VStack(alignment: .leading, spacing: 2) {
          Text(push.merchant ?? push.title ?? push.app ?? "").lineLimit(2)
          Text([push.date.map { Dates.day($0, now: now, calendar: calendar) }, push.app].compactMap { $0 }.joined(separator: " · "))
            .font(.caption).foregroundStyle(.secondary)
        }
        Spacer()
        if let value = push.value { Text(Money.text(value)).monospacedDigit() }
        Button("Restore") { feed.apply(ids(push).map { .undelete(id: $0) }) }
          .buttonStyle(.borderless)
      }
    }
    .navigationTitle("Recently Deleted")
    .toolbar {
      ToolbarItem(placement: .primaryAction) {
        Button("Restore All") { feed.apply(feed.deleted.flatMap(ids).map { .undelete(id: $0) }) }
      }
    }
  }
}
