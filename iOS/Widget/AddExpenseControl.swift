import AppIntents
import SwiftUI
import WidgetKit

/// Add Expense in Control Center, on the Lock Screen or the Action button.
struct AddExpenseControl: ControlWidget {
  var body: some ControlWidgetConfiguration {
    StaticControlConfiguration(kind: "com.akim.expenses.add") {
      ControlWidgetButton(action: OpenAddExpenseIntent()) {
        Label("Add Expense", systemImage: "tengesign.circle")
      }
    }
    .displayName("Add Expense")
    .description("Opens Expenses on the Add Expense form.")
  }
}
