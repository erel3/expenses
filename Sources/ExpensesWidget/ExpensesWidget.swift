import ExpensesCore
import ExpensesUI
import SwiftUI
import WidgetKit

// The widget never reads iCloud itself: the sandbox would not let it. It draws the payments the app
// copies into the App Group container, and works out today and this month on its own, so a new
// day or month needs no app.

struct Entry: TimelineEntry {
  let date: Date
  let snapshot: Snapshot
}

struct Provider: TimelineProvider {
  func placeholder(in context: Context) -> Entry {
    let now = Date.now
    func push(_ minutesAgo: Double, _ merchant: String, _ category: String, _ value: Double) -> Push {
      let time = now.addingTimeInterval(-minutesAgo * 60).formatted(.iso8601.timeZone(separator: .colon))
      return Push(time: time, app: "Kaspi.kz", title: "Kaspi Gold", body: "", amount: value, currency: "₸",
                  value: value, merchant: merchant, category: category)
    }
    return Entry(date: now, snapshot: Snapshot(payments: [
      push(30, "YANDEX.GO", "transport", 2480), push(90, "WOLT.COM", "food", 6567),
      push(600, "ARBUZ", "food", 18078), push(2000, "APPLE.COM/BILL", "subscriptions", 1490)
    ], updated: now, categories: ExpenseCategory.starters))
  }

  func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
    completion(context.isPreview ? placeholder(in: context) : current())
  }

  /// New entries come from the app when a payment arrives; on its own the widget re-reads at
  /// midnight (today resets) or within 30 minutes, whichever is first, which is also how it notices
  /// that the app stopped writing.
  func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
    let entry = current()
    let midnight = Calendar.current.startOfDay(for: entry.date).addingTimeInterval(86_400 + 5)
    completion(Timeline(entries: [entry], policy: .after(min(midnight, entry.date.addingTimeInterval(30 * 60)))))
  }

  private func current() -> Entry {
    let snapshot = Snapshot.load(from: Store.snapshotURL)
    Money.code = snapshot.base
    return Entry(date: .now, snapshot: snapshot)
  }
}

struct EntryView: View {
  @Environment(\.widgetFamily) private var family
  let entry: Entry

  var body: some View {
    ExpensesWidgetView(payments: entry.snapshot.payments, family: family, now: entry.date, updated: entry.snapshot.updated,
                       subscriptions: entry.snapshot.subscriptions)
      .environment(\.categoryLooks, Dictionary(entry.snapshot.categories.map { ($0.name, $0) }) { $1 })
      #if os(iOS)
      .containerBackground(.background, for: .widget)
      #else
      // Other apps' widgets cannot get macOS 27's Liquid Glass; materials and translucent colours
      // come out the same grey (Batteries, 2026-11-21). The system's own background it is.
      .containerBackground(for: .widget) { Color.clear }
      #endif
  }
}

@main
struct ExpensesWidgets: WidgetBundle {
  var body: some Widget {
    SpendingWidget()
    #if os(iOS)
    AddExpenseControl()
    #endif
  }
}

struct SpendingWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "com.akim.expenses.widget", provider: Provider()) { entry in
      EntryView(entry: entry)
    }
    .configurationDisplayName("Expenses")
    .description("What was spent today and this month, by category.")
    .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
  }
}
