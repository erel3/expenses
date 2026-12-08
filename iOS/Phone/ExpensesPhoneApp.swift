import ExpensesCore
import ExpensesUI
import SwiftUI
import UniformTypeIdentifiers

@main
struct ExpensesPhoneApp: App {
  @Environment(\.scenePhase) private var phase
  private let model = PhoneModel.shared

  var body: some Scene {
    WindowGroup {
      RootView(model: model)
        .onChange(of: phase) { _, now in
          if now == .active { model.read() }
        }
    }
  }
}

struct RootView: View {
  let model: PhoneModel
  @Environment(\.scenePhase) private var phase
  @State private var importing = false
  @State private var imported: ImportReport?
  @State private var settingUp = false
  @State private var notifies = SubscriptionNotifier.enabled
  /// The setup opens by itself once per launch while no notification was saved yet.
  @State private var offeredSetup = false

  var body: some View {
    ExpensesView(feed: model.feed) {
      Section {
        Button("Set Up Automatic Capture…") { settingUp = true }
      } footer: {
        Text("One automation in the Shortcuts app saves every bank notification.")
      }
      Section {
        Button("Import Statements…") { importing = true }
      } header: {
        Text("Statements")
      } footer: {
        Text("Kaspi Gold or Freedom Deposit Card statements, PDF in any language.")
      }
      Section {
        Toggle("Notify About Subscriptions", isOn: Binding(get: { notifies }, set: {
          SubscriptionNotifier.enabled = $0
          notifies = $0
        }))
      }
    }
    .sheet(isPresented: $settingUp) { CaptureSetupView(feed: model.feed) }
    .onChange(of: model.needsSetup) { _, needed in
      if needed, !offeredSetup {
        offeredSetup = true
        settingUp = true
      }
    }
    .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf], allowsMultipleSelection: true) { result in
      if case .success(let pdfs) = result, !pdfs.isEmpty { Task { imported = await model.importStatements(pdfs) } }
    }
    // "Open in Expenses" from the share sheet (a statement PDF saved from Kaspi).
    .onOpenURL { url in
      if url.isFileURL, url.pathExtension.lowercased() == "pdf" { Task { imported = await model.importStatements([url]) } }
    }
    .alert(imported?.title ?? "Imported", isPresented: Binding(get: { imported != nil }, set: { if !$0 { imported = nil } })) {
      Button("OK") { imported = nil }
    } message: {
      Text(imported?.text ?? "")
    }
    .refreshable { await model.refresh() }
    // The Add Expense control asked (Control Center, Lock Screen, Action button).
    .onAppear { if AddRequest.take() { model.feed.wantsAdd = true } }
    .onChange(of: phase) { _, now in if now == .active, AddRequest.take() { model.feed.wantsAdd = true } }
  }
}
