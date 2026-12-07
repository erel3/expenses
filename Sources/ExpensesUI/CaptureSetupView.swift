import ExpensesCore
import SwiftUI

/// Onboarding: which banks, then how to have every bank notification saved: one automation in the
/// Shortcuts app, which iOS lets only the owner create. Shows whether one has arrived yet, so the
/// owner knows it works.
public struct CaptureSetupView: View {
  let feed: Feed
  let now: Date
  @Environment(\.dismiss) private var dismiss
  @State private var trying = false

  /// A built-in payment rule of a bank that is on, with its example and what it reads: what a
  /// notification becomes, shown without a bank account or the automation (App Review too).
  var sample: Rule? {
    let on = Set(feed.banks.filter(\.on).map(\.app))
    return feed.rules.first { $0.builtIn == true && $0.kind == "payment" && on.contains($0.app) && $0.example != nil && $0.reads?.amount != nil }
  }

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
        if let sample, let example = sample.example, let reads = sample.reads {
          Section {
            if trying {
              VStack(alignment: .leading, spacing: 4) {
                Text(NotificationsView.name(sample.app)).font(.caption.bold()).foregroundStyle(.secondary)
                if let title = example.title { Text(title).font(.subheadline.bold()) }
                if let body = example.body { Text(body).font(.subheadline) }
              }
              .padding(10)
              .frame(maxWidth: .infinity, alignment: .leading)
              .background(RoundedRectangle(cornerRadius: 12).fill(.quaternary))
              Label("A payment of \(Money.text(reads.value ?? reads.amount ?? 0, code: Currency.tenge))\(reads.merchant.map { " at \($0)" } ?? "")",
                    systemImage: "arrow.down.circle.fill")
                .foregroundStyle(.green)
              Text("Read by the rule: \(RuleText.summary(sample))").font(.caption).foregroundStyle(.secondary)
            } else {
              Button("Show an Example") { trying = true }
            }
          } header: {
            Text("How it works")
          } footer: {
            Text("A made-up bank notification and the payment Expenses reads from it. Only an example: nothing is saved.")
          }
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
