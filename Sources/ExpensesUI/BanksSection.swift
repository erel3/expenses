import ExpensesCore
import SwiftUI

/// Settings → Banks and the onboarding's first step: a switch per bank with built-in rules, and
/// what to do for a bank that is not listed.
struct BanksSection: View {
  let feed: Feed

  var body: some View {
    Section {
      ForEach(feed.banks) { bank in
        Toggle(isOn: Binding(get: { bank.on }, set: { feed.changeRule?(.bank(app: bank.app, on: $0)) })) {
          VStack(alignment: .leading, spacing: 2) {
            Text(bank.name)
            Text("\(bank.rules) rule\(bank.rules == 1 ? "" : "s")\(bank.builtIn == false ? ", all yours" : "")")
              .font(.caption).foregroundStyle(.secondary)
          }
        }
        .disabled(feed.changeRule == nil)
      }
      ImportRulesButton(feed: feed)
    } header: {
      Text("Your banks")
    } footer: {
      Text("""
        A switch turns all of a bank's rules on or off, yours included. Your bank isn't here? Add its \
        app to the automation anyway: its notifications are saved, and you teach Expenses to read \
        them in Notifications → What Is This?; it then shows here too.
        """)
    }
  }
}
