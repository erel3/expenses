import ExpensesCore
import SwiftUI

/// A payment the banks sent no notification for (cash, a transfer, anything): typed in, saved as
/// a Manual line in this install's data file. A negative amount corrects an earlier one.
public struct AddExpenseView: View {
  let categories: [String]
  let save: (ManualEntry) -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var amount = ""
  @State private var what = ""
  @State private var category = "other"
  @State private var date = Date.now

  public init(categories: [String], save: @escaping (ManualEntry) -> Void) {
    self.categories = categories
    self.save = save
  }

  /// "1 500,5" or "1500.5": spaces dropped, a comma as the decimal point.
  var value: Double? {
    Double(amount.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "\u{00A0}", with: "")
      .replacingOccurrences(of: ",", with: "."))
  }

  public var body: some View {
    NavigationStack {
      Form {
        TextField("Amount, ₸", text: $amount)
          #if os(iOS)
          .keyboardType(.numbersAndPunctuation)
          #endif
        TextField("What was it", text: $what)
        Picker("Category", selection: $category) {
          ForEach(categories.contains("other") ? categories : categories + ["other"], id: \.self) { Text($0.capitalized).tag($0) }
        }
        DatePicker("When", selection: $date, in: ...Date.now)
      }
      .formStyle(.grouped)
      .navigationTitle("Add Expense")
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save") {
            guard let value else { return }
            let name = what.trimmingCharacters(in: .whitespaces)
            save(ManualEntry(what: name.isEmpty ? "Expense" : name, category: category, amount: value, date: date))
            dismiss()
          }
          .disabled(value == nil || value == 0)
        }
      }
    }
    #if os(macOS)
    .frame(minWidth: 380, idealWidth: 420, minHeight: 260)
    #endif
  }
}
