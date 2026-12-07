import ExpensesCore
import SwiftUI
import UniformTypeIdentifiers

/// "Request support" for a bank whose statements nobody reads yet: the statement (PDF) is made
/// anonymous on the device (layout and bank words kept, digits 0, names and merchants masked), shown
/// whole, and only then shared by the user. The real statement never leaves the device.
struct StatementSupportSection: View {
  @State private var picking = false
  @State private var sample: Sample?
  @State private var problem: String?

  struct Sample: Identifiable {
    let id = UUID()
    let name: String
    let text: String
  }

  var body: some View {
    Section {
      Button("Request Support for Another Bank…") { picking = true }
      if let problem { Text(problem).font(.caption).foregroundStyle(.orange) }
    } header: {
      Text("Other banks' statements")
    } footer: {
      Text("Pick a statement PDF: you see an anonymous copy (no names, merchants or numbers) and decide whether to send it.")
    }
    .fileImporter(isPresented: $picking, allowedContentTypes: [.pdf]) { result in
      guard case .success(let pdf) = result else { return }
      let scoped = pdf.startAccessingSecurityScopedResource()
      defer { if scoped { pdf.stopAccessingSecurityScopedResource() } }
      do {
        let text = try Parser().anonymizeStatement(try StatementImport.text(of: pdf))
        sample = Sample(name: pdf.deletingPathExtension().lastPathComponent, text: text)
        problem = nil
      } catch {
        problem = error.localizedDescription
      }
    }
    .sheet(item: $sample) { StatementSampleView(sample: $0) }
  }
}

/// The anonymous copy, whole, before anything is sent.
struct StatementSampleView: View {
  let sample: StatementSupportSection.Sample
  @Environment(\.dismiss) private var dismiss

  /// Issues of the public app repository: where a new statement layout is asked for.
  static let issues = URL(string: "https://github.com/Erel3/expenses/issues/new?title=Statement%20support")!

  var body: some View {
    NavigationStack {
      ScrollView([.vertical, .horizontal]) {
        Text(sample.text).font(.caption.monospaced()).textSelection(.enabled).padding()
      }
      .safeAreaInset(edge: .bottom) {
        VStack(spacing: 6) {
          Text("Check it: nothing personal should be left. Send it by mail, or paste it into a GitHub issue.")
            .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
          HStack {
            ShareLink("Share", item: sample.text, subject: Text("Statement support"))
            Link("Open GitHub Issue", destination: Self.issues)
          }
        }
        .padding()
        .background(.bar)
      }
      .navigationTitle("Anonymous Statement")
      .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
    }
    #if os(macOS)
    .frame(minWidth: 560, idealWidth: 640, minHeight: 520, idealHeight: 640)
    #endif
  }
}
