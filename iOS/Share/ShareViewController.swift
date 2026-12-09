import ExpensesCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// "Expenses" in the share sheet for a statement PDF (Kaspi, Freedom: their apps share the file,
/// not always as a document "Open in" takes). Each one is read here first, so a wrong file is said
/// at once; a good one waits in the App Group and is imported when Expenses next opens.
final class ShareViewController: UIViewController {
  override func viewDidLoad() {
    super.viewDidLoad()
    let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? [])
      .flatMap { $0.attachments ?? [] }
      .filter { $0.hasItemConformingToTypeIdentifier(UTType.pdf.identifier) }
    let model = ShareModel()
    let host = UIHostingController(rootView: ShareView(model: model) { [weak self] in
      self?.extensionContext?.completeRequest(returningItems: nil)
    })
    addChild(host)
    host.view.frame = view.bounds
    host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    view.addSubview(host.view)
    host.didMove(toParent: self)
    Task { await model.take(providers) }
  }
}

@MainActor @Observable
final class ShareModel {
  var lines: [String] = []
  var done = false
  var saved = 0

  func take(_ providers: [NSItemProvider]) async {
    for provider in providers {
      lines.append(await Self.check(provider) { self.saved += 1 })
    }
    if providers.isEmpty { lines.append("No PDF was shared.") }
    done = true
  }

  /// Reads the statement off the main thread; a good one goes to the inbox.
  private static func check(_ provider: NSItemProvider, saved: @MainActor () -> Void) async -> String {
    let name = provider.suggestedName ?? "Statement"
    do {
      let summary: String = try await withCheckedThrowingContinuation { done in
        // The file lives only inside the handler: read and copy it there.
        _ = provider.loadFileRepresentation(for: .pdf) { url, _, error in
          guard let url else { return done.resume(throwing: error ?? CocoaError(.fileReadUnknown)) }
          do {
            let lines = try Parser.parseStatement(StatementImport.text(of: url))
            let header = lines.first.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
            try StatementInbox.put(url)
            let period = [header?["from"] as? String, header?["to"] as? String].compactMap { $0 }.joined(separator: " to ")
            done.resume(returning: "\(lines.count - 1) rows, \(period)")
          } catch {
            done.resume(throwing: error)
          }
        }
      }
      saved()
      return "\(name): \(summary)"
    } catch {
      return "\(name): \(error.localizedDescription)"
    }
  }
}

struct ShareView: View {
  let model: ShareModel
  let close: () -> Void

  var body: some View {
    NavigationStack {
      List {
        Section {
          if model.lines.isEmpty { ProgressView("Reading…") }
          ForEach(model.lines, id: \.self) { Text($0) }
        } footer: {
          if model.done, model.saved > 0 {
            Text("Open Expenses to add \(model.saved == 1 ? "it" : "them"): statements win on the days they cover.")
          }
        }
      }
      .navigationTitle("Import Statement")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) { Button("Done", action: close).disabled(!model.done) }
      }
    }
  }
}
