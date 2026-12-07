import ExpensesCore
import SwiftUI

/// "Share Rules" for one app's own rules: a file in the temporary folder, handed to the share
/// sheet (Mail, Messages, Files, AirDrop).
struct ShareRulesButton: View {
  let app: String
  let rules: [Rule]

  var body: some View {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("Expenses rules - \(NotificationsView.name(app)).json")
    // Written as the button is drawn: a few rules, a few hundred bytes.
    let written = (try? RuleFile.data(rules).write(to: url, options: .atomic)) != nil
    if written, !rules.isEmpty {
      ShareLink(item: url) { Label("Share Your Rules", systemImage: "square.and.arrow.up") }
    }
  }
}

/// "Import Rules…": a shared rules file, confirmed with what it holds, then saved as own rules
/// (a rule with the same id replaces the one there). An imported Ignore or Don't save never takes
/// a payment a built-in rule reads, as for any own rule.
struct ImportRulesButton: View {
  let feed: Feed
  @State private var picking = false
  @State private var found: [Rule] = []
  @State private var problem: String?

  var body: some View {
    Button("Import Rules…") { picking = true }
      .disabled(feed.changeRule == nil)
      .fileImporter(isPresented: $picking, allowedContentTypes: [.json]) { result in
        guard case .success(let url) = result else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
          found = try RuleFile.rules(in: Data(contentsOf: url))
          problem = found.isEmpty ? "The file holds no rules." : nil
        } catch {
          problem = "Not an Expenses rules file."
        }
      }
      .confirmationDialog("Import \(found.count) rule\(found.count == 1 ? "" : "s")?",
                          isPresented: Binding(get: { !found.isEmpty }, set: { if !$0 { found = [] } }),
                          titleVisibility: .visible) {
        Button("Import") {
          found.forEach { feed.changeRule?(.save($0)) }
          found = []
        }
      } message: {
        Text(found.map { "\(NotificationsView.name($0.app)): \(RuleText.summary($0))" }.joined(separator: "\n"))
      }
      .alert("Import Rules", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
        Button("OK") { problem = nil }
      } message: {
        Text(problem ?? "")
      }
  }
}
