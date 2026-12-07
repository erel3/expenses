import AppIntents
import ExpensesCore

/// The screen the control opens (OpenIntent needs a target).
enum ExpensesScreen: String, AppEnum {
  case addExpense
  static let typeDisplayRepresentation: TypeDisplayRepresentation = "Screen"
  static let caseDisplayRepresentations: [ExpensesScreen: DisplayRepresentation] = [.addExpense: "Add Expense"]
}

/// Opens Expenses on the Add Expense form: the Control Center, Lock Screen and Action button
/// control. Compiled into the app and the widget extension (a control may run its intent in
/// either), so the request goes through the app group, which the app reads when it comes up.
struct OpenAddExpenseIntent: OpenIntent {
  static let title: LocalizedStringResource = "Add Expense"
  static let description = IntentDescription("Opens Expenses on the Add Expense form.")

  @Parameter(title: "Screen", default: .addExpense)
  var target: ExpensesScreen

  init() {}

  func perform() async throws -> some IntentResult {
    AddRequest.post()
    return .result()
  }
}
