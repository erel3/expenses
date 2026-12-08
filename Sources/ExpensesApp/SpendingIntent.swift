import AppIntents
import ExpensesCore
import ExpensesUI
import Foundation

// One file for both apps: the Mac target builds it, iOS/project.yml lists it for the iPhone.

/// "How much did I spend in Expenses": this month in all and its biggest categories, or one
/// category. Read from the widget's snapshot (this and last month's payments, written after every
/// read), so it answers at once without opening the app.
struct SpendingIntent: AppIntent {
  static let title: LocalizedStringResource = "Spending This Month"
  static let description = IntentDescription("Says what was spent this month, in all and by category.")
  static let openAppWhenRun = false

  @Parameter(title: "Category", description: "Leave empty for the whole month")
  var category: String?

  func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<Double> {
    let snapshot = Snapshot.load(from: Store.snapshotURL)
    let month = Ledger.inMonth(Ledger.payments(snapshot.payments), Month(.now))
    let text = Money.spending(month, category: category, base: snapshot.base)
    let picked = category.map { name in month.filter { $0.shownCategory == name.lowercased() } } ?? month
    return .result(value: Ledger.total(picked), dialog: "\(text)")
  }
}

/// Siri and Spotlight know these without any setup.
struct ExpensesShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(intent: SpendingIntent(), phrases: [
      "How much did I spend in \(.applicationName)",
      "\(.applicationName) spending",
      "My spending in \(.applicationName)",
    ], shortTitle: "Spending This Month", systemImageName: "creditcard")
  }
}
