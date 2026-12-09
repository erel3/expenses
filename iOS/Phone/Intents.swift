import AppIntents
import ExpensesCore
import Foundation

/// What the notification automation runs: Notification trigger (the bank apps, Run Immediately) →
/// Dictionary {app, title, subtitle, body} from the trigger's input → this. The notification is
/// saved as it came, in this install's data file, straight into the widget (`show(saved:)`), then
/// the app reads again so the subscription reminders follow. Works while the phone is locked
/// (checked 2026-12-07).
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
    let line = Capture.notificationLine(notification)
    // No iCloud (signed out, Expenses off in it, not ready yet): kept on the phone, moved in by the
    // next read that has the folder (`PendingLines`). Built-in Don't save rules still apply.
    guard let folder = ICloud.documents else {
      if Parser.shouldSave(line) { try PendingLines.keep(line) }
      return .result()
    }
    // A security code (a Don't save rule, built-in or own) leaves no trace: not written, not read.
    // The rules are read even when that waits on iCloud: a code must never slip past an own rule;
    // unreadable, the copies this phone has.
    let files = ICloud.files(in: folder)
    let rules = (try? Library.read(files.rules)) ?? Library.present(files.rules)
    if !Parser.shouldSave(line, rules: rules) { return .result() }
    do {
      try ICloud.append(line, to: ICloud.dataFile(in: folder))
    } catch {
      try PendingLines.keep(line)
      return .result()
    }
    await PhoneModel.shared.show(saved: line, rules: rules, folder: folder)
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
    let rules = Library.present(ICloud.files(in: folder).rules)
    await PhoneModel.shared.show(saved: entry.line, rules: rules, folder: folder)
    await PhoneModel.shared.refresh()
    return .result()
  }
}
