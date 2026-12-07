import ExpensesCore
import SwiftUI

/// Onboarding: which banks, then how to have every bank notification saved: one automation in the
/// Shortcuts app, which iOS lets only the owner create. Shows whether one has arrived yet, so the
/// owner knows it works.
public struct CaptureSetupView: View {
  let feed: Feed
  let now: Date
  @Environment(\.dismiss) private var dismiss

  public init(feed: Feed, now: Date = .now) {
    self.feed = feed
    self.now = now
  }

  private var captured: [Push] { feed.captured }

  /// The steps, the trigger's apps named: the banks switched on.
  static func steps(banks: [String]) -> [String] {
    let apps = banks.isEmpty ? "your bank apps" : banks.joined(separator: ", ") + " (and any other bank app you use)"
    return [
    "Open Shortcuts, tap Automation, then +.",
    "Choose Notification, pick \(apps), and select Run Immediately.",
    "Tap Next, then New Blank Automation.",
    "Add Dictionary with four Text keys: app, title, subtitle, body. Set each value to the matching field of Shortcut Input (App Name, Title, Subtitle, Body).",
    "Add Log Payment (Expenses) and set Notification to the Dictionary.",
    ]
  }

  /// The newest notification Log Payment saved (not a typed entry, not a statement row).
  var last: Date? {
    captured.lazy.filter { $0.app != "Manual" && !$0.isStatement }.compactMap(\.date).max()
  }

  public var body: some View {
    NavigationStack {
      List {
        BanksSection(feed: feed)
        Section {
          ForEach(Array(Self.steps(banks: feed.banks.filter(\.on).map(\.name)).enumerated()), id: \.offset) { index, step in
            HStack(alignment: .firstTextBaseline, spacing: 10) {
              Text("\(index + 1).").monospacedDigit().foregroundStyle(.secondary)
              Text(step)
            }
          }
          Link("Open Shortcuts", destination: URL(string: "shortcuts://")!)
        } header: {
          Text("Save every bank notification")
        } footer: {
          Text("Expenses keeps each notification as it came and reads the payments out of it. Nothing leaves your iCloud.")
        }
        Section("Status") {
          if let last {
            Label("Last notification saved \(Dates.day(last, now: now)), \(Dates.time(last))",
                  systemImage: "checkmark.circle.fill")
              .foregroundStyle(.green)
          } else {
            Label("Waiting for the first notification…", systemImage: "clock")
              .foregroundStyle(.secondary)
          }
        }
      }
      .navigationTitle("Automatic Capture")
      .toolbar {
        ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
      }
    }
  }
}
