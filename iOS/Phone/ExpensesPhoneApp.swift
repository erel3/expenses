import AppIntents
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
  @State private var importing = false
  @State private var imported: String?
  @State private var settingUp = false
  @State private var notifies = SubscriptionNotifier.enabled
  @AppStorage(RawPushes.key) private var showRaw = false
  /// The setup opens by itself once per launch while no notification was saved yet.
  @State private var offeredSetup = false

  var body: some View {
    NavigationStack {
      PaymentsWindow(feed: model.feed) {
        Menu {
          Button("Set up automatic capture…") { settingUp = true }
          Button("Import Kaspi statements…") { importing = true }
          Toggle("Notify about subscriptions", isOn: Binding(get: { notifies }, set: {
            SubscriptionNotifier.enabled = $0
            notifies = $0
          }))
          Toggle("Show raw pushes", isOn: $showRaw)
        } label: {
          Image(systemName: "ellipsis.circle")
        }
      }
      .navigationTitle("Expenses")
      .navigationBarTitleDisplayMode(.inline)
    }
    .sheet(isPresented: $settingUp) { CaptureSetupView(captured: model.feed.captured) }
    .onChange(of: model.needsSetup) { _, needed in
      if needed, !offeredSetup {
        offeredSetup = true
        settingUp = true
      }
    }
    .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf], allowsMultipleSelection: true) { result in
      if case .success(let pdfs) = result, !pdfs.isEmpty { imported = model.importStatements(pdfs) }
    }
    // "Open in Expenses" from the share sheet (a statement PDF saved from Kaspi).
    .onOpenURL { url in
      if url.isFileURL, url.pathExtension.lowercased() == "pdf" { imported = model.importStatements([url]) }
    }
    .alert("Imported", isPresented: Binding(get: { imported != nil }, set: { if !$0 { imported = nil } })) {
      Button("OK") { imported = nil }
    } message: {
      Text(imported ?? "")
    }
    .refreshable { model.read() }
  }
}

/// What the old Log Payment shortcut runs after writing a line. Goes once the owner's automation
/// calls Log Payment (Expenses) instead.
struct RefreshExpensesIntent: AppIntent {
  static let title: LocalizedStringResource = "Refresh Expenses"
  static let description = IntentDescription("Reads the payments again and updates the Expenses widget.")
  static let openAppWhenRun = false

  @MainActor
  func perform() async throws -> some IntentResult {
    await PhoneModel.shared.refresh()
    return .result()
  }
}
