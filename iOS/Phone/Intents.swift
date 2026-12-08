import AppIntents
import ExpensesCore
import ExpensesUI
import Foundation

/// What the notification automation runs: Notification trigger (the bank apps, Run Immediately) →
/// Dictionary {app, title, subtitle, body} from the trigger's input → this. The notification is
/// saved as it came, in this install's data file, then the app reads again so the widget and the
/// subscription reminders follow. Works while the phone is locked (checked 2026-12-07).
struct LogPaymentIntent: AppIntent {
  static let title: LocalizedStringResource = "Log Payment"
  static let description = IntentDescription(
    "Saves a bank notification in Expenses. Give it a Dictionary with the notification's app, title, subtitle and body.")
  static let openAppWhenRun = false

  /// The Dictionary arrives as its JSON text. The notification itself, turned into text, loses the
  /// app's name: it is still saved, whole, as the body.
  @Parameter(title: "Notification", inputConnectionBehavior: .connectToPreviousIntentResult)
  var notification: String

  static var parameterSummary: some ParameterSummary {
    Summary("Log \(\.$notification)")
  }

  func perform() async throws -> some IntentResult {
    guard let folder = ICloud.documents else { throw LibraryError("Turn on iCloud Drive for Expenses") }
    let line = Capture.notificationLine(notification)
    // A security code (a Don't save rule, built-in or own) leaves no trace: not written, not read.
    let rules = (try? Library.read(ICloud.files(in: folder).rules)) ?? ""
    if let parser = try? Parser(), !parser.shouldSave(line, rules: rules) { return .result() }
    try ICloud.append(line, to: ICloud.dataFile(in: folder))
    await PhoneModel.shared.refresh()
    return .result()
  }
}

/// A payment typed by voice or from a shortcut (Siri: "Log expense in Expenses").
struct LogExpenseIntent: AppIntent {
  static let title: LocalizedStringResource = "Log Expense"
  static let description = IntentDescription("Adds a payment the banks sent no notification for.")
  static let openAppWhenRun = false

  @Parameter(title: "Amount", description: "In tenge")
  var amount: Double

  @Parameter(title: "What")
  var what: String

  @Parameter(title: "Category")
  var category: String?

  static var parameterSummary: some ParameterSummary {
    Summary("Log \(\.$amount) ₸ for \(\.$what)") {
      \.$category
    }
  }

  func perform() async throws -> some IntentResult {
    guard let folder = ICloud.documents else { throw LibraryError("Turn on iCloud Drive for Expenses") }
    let entry = ManualEntry(what: what, category: category?.lowercased(), amount: amount)
    try ICloud.append(entry.line, to: ICloud.dataFile(in: folder))
    await PhoneModel.shared.refresh()
    return .result()
  }
}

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
