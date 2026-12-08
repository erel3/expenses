import ExpensesCore
import SwiftUI
#if os(iOS)
import SafariServices
#endif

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
  @State private var browsing = false

  /// The ready automation, shared from the owner's iPhone ("Handle Payment").
  static let automationLink = URL(string: "https://www.icloud.com/shortcuts/aaa734be04174b86968c3f984456bf7a")!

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

  private var addLabel: some View {
    Label("Add the Automation", systemImage: "bolt.badge.automatic.fill").font(.headline)
  }

  private func step(_ number: Int, _ text: String) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      Text("\(number).").monospacedDigit().foregroundStyle(.secondary)
      Text(text)
    }
  }

  /// The newest notification Log Payment saved (not a typed entry, not a statement row).
  var last: Date? {
    captured.lazy.filter { $0.app != "Manual" && !$0.isStatement }.compactMap(\.date).max()
  }

  public var body: some View {
    NavigationStack {
      List {
        Section {
          // The iCloud page in Safari's view, as Safari opens it: handed straight to Shortcuts
          // from the app, the link opened Shortcuts without the import, and
          // `OpenURLAction.systemAction(prefersInApp:)` did nothing at all (owner's iPhone,
          // 2026-12-08); from Safari, Get Shortcut imported it.
          #if os(iOS)
          Button { browsing = true } label: { addLabel }
          #else
          Link(destination: Self.automationLink) { addLabel }
          #endif
          VStack(alignment: .leading, spacing: 6) {
            step(1, "Tap Add the Automation, then Add Shortcut in Shortcuts.")
            step(2, "Open it there and check it is on (Run Immediately).")
            step(3, "It listens to Kaspi.kz, Freedom and Halyk: add or remove bank apps to match yours.")
          }
          .font(.subheadline)
          Button("Set It Up by Hand…") { guiding = true }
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
      .sheet(isPresented: $guiding) { CaptureGuide(banks: feed.banks.filter(\.on).map(\.name)) }
      #if os(iOS)
      .sheet(isPresented: $browsing) { SafariView(url: Self.automationLink).ignoresSafeArea() }
      #endif
      .toolbar {
        ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
      }
    }
  }
}

#if os(iOS)
/// A web page in Safari's view inside the app.
struct SafariView: UIViewControllerRepresentable {
  let url: URL

  func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }

  func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
#endif
