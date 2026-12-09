import ExpensesCore
import SwiftUI

/// Onboarding: which banks, then how to have every bank notification saved: one automation in the
/// Shortcuts app. iOS 27 shares an automation as a shortcut with its trigger, so the ready one is
/// one tap away (`automationLink`: the trigger on Kaspi.kz, Freedom and Halyk, a Dictionary of
/// the notification's four fields, Log Payment; nothing personal, checked 2026-12-08); the drawn
/// step-by-step guide stays for doing it by hand. Shows whether one has arrived yet, so the owner
/// knows it works.
public struct CaptureSetupView: View {
  let feed: Feed
  let now: Date
  @Environment(\.dismiss) private var dismiss
  @State private var trying = false
  @State private var guiding = false
  @State private var way = Way.ready

  /// Two ways to the same automation, each with its own steps; the rest of the screen stays (owner
  /// 2026-12-08: tabs, as in some Apple windows).
  enum Way: String, CaseIterable { case ready = "Ready-Made", byHand = "By Hand" }

  /// The ready automation, shared from the owner's iPhone ("Handle Payment"), through the site:
  /// expenses.erel3.me/automation opens in Safari and hands Shortcuts `workflow://shortcuts/<id>`,
  /// as iCloud's own Get Shortcut does. The https iCloud link handed to Shortcuts fails ("can't
  /// connect to the gallery"); a file shared to Shortcuts worked but the owner prefers the link
  /// (2026-12-08).
  static let automationLink = URL(string: "https://expenses.erel3.me/automation")!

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

  private func steps(_ texts: [String]) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      ForEach(Array(texts.enumerated()), id: \.offset) { index, text in
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          Text("\(index + 1).").monospacedDigit().foregroundStyle(.secondary)
          Text(text)
        }
      }
    }
    .font(.subheadline)
  }

  private var banksOn: [String] { feed.banks.filter(\.on).map(\.name) }

  /// The newest notification Log Payment saved (not a typed entry, not a statement row).
  var last: Date? {
    // Newest first: the first bank notification, not a scan of every one.
    captured.first { $0.app != "Manual" && !$0.isStatement }?.date
  }

  public var body: some View {
    NavigationStack {
      List {
        Section {
          Picker("Way", selection: $way.animation()) {
            ForEach(Way.allCases, id: \.self) { Text($0.rawValue) }
          }
          .pickerStyle(.segmented)
          .labelsHidden()
          switch way {
          case .ready:
            Link(destination: Self.automationLink) {
              Label("Add the Automation", systemImage: "bolt.badge.automatic.fill").font(.headline)
            }
            steps([
              "Tap Add the Automation, open it in Shortcuts, then Add Shortcut.",
              "In Shortcuts → Library → Automation, check Handle Payment is switched on.",
              "It listens to Kaspi.kz, Freedom and Halyk: add or remove bank apps to match yours.",
              "Keep only one such automation on, or every notification is saved twice.",
            ])
          case .byHand:
            Button { guiding = true } label: {
              Label("Show Me Step by Step", systemImage: "list.number").font(.headline)
            }
            steps(CaptureGuide(banks: banksOn).steps.dropLast().map(\.title))
            VStack(alignment: .leading, spacing: 8) {
              Text("When it is finished").font(.subheadline.bold())
              ShortcutsDrawing(picture: .finished, banks: banksOn)
              Text("Check it is switched on in Library → Automation.").font(.caption).foregroundStyle(.secondary)
            }
          }
        } header: {
          Text("Save every bank notification")
        } footer: {
          Text("Expenses keeps each notification as it came and reads the payments out of it. Nothing leaves your iCloud.")
        }
        BanksSection(feed: feed)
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
      .sheet(isPresented: $guiding) { CaptureGuide(banks: banksOn) }
      .toolbar {
        ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
      }
    }
  }
}
