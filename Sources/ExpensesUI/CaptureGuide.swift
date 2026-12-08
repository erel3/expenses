import ExpensesCore
import SwiftUI

/// The automation, step by step: each page says what to do and shows a drawing of that Shortcuts
/// screen with the thing to tap outlined (owner 2026-12-08: instructions with a visual of
/// Shortcuts). Drawn, not screenshots: light and dark follow the phone, nothing personal is in
/// them, and a changed Shortcuts screen is a few lines here. Pages on the iPhone; one column
/// elsewhere (render tests).
struct CaptureGuide: View {
  /// The bank apps the trigger names: the banks switched on.
  let banks: [String]
  @Environment(\.dismiss) private var dismiss
  @State private var page = 0

  struct Step {
    let title: String
    let text: String
    let picture: Picture
  }

  enum Picture { case automationTab, notificationTrigger, banks, dictionary, logPayment }

  var steps: [Step] {
    let apps = banks.isEmpty ? "your bank apps" : ListFormatter.localizedString(byJoining: banks)
    return [
      Step(title: "Open Shortcuts", text: "Go to the Automation tab and tap +.", picture: .automationTab),
      Step(title: "When a notification comes", text: "Choose Notification.", picture: .notificationTrigger),
      Step(title: "From your banks",
           text: "Tap Choose, pick \(apps) (and any other bank app you use), select Run Immediately, "
             + "then Next and New Blank Automation.",
           picture: .banks),
      Step(title: "Add a Dictionary",
           text: "Search Dictionary and add it. Add four Text items named app, title, subtitle and body. "
             + "For each value tap it, choose Shortcut Input, then App Name, Title, Subtitle or Body.",
           picture: .dictionary),
      Step(title: "Add Log Payment",
           text: "Search Log Payment (Expenses) and add it under the Dictionary. It shows as Log Dictionary; "
             + "if it shows anything else, tap it and choose Dictionary. Tap Done.",
           picture: .logPayment),
    ]
  }

  var body: some View {
    NavigationStack {
      content
        .navigationTitle("Set Up Capture")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
          ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
          ToolbarItem(placement: .primaryAction) {
            Link(destination: URL(string: "shortcuts://")!) { Label("Open Shortcuts", systemImage: "arrow.up.forward.app") }
          }
        }
    }
  }

  @ViewBuilder
  private var content: some View {
    #if os(iOS)
    VStack(spacing: 0) {
      TabView(selection: $page) {
        ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
          ScrollView { stepView(index, step).padding() }.tag(index)
        }
      }
      .tabViewStyle(.page(indexDisplayMode: .always))
      .indexViewStyle(.page(backgroundDisplayMode: .always))
      HStack {
        Button("Back") { withAnimation { page -= 1 } }.disabled(page == 0)
        Spacer()
        if page < steps.count - 1 {
          Button("Next") { withAnimation { page += 1 } }.buttonStyle(.borderedProminent)
        } else {
          Button("Done") { dismiss() }.buttonStyle(.borderedProminent)
        }
      }
      .padding()
    }
    .sensoryFeedback(.selection, trigger: page)
    #else
    ScrollView {
      VStack(alignment: .leading, spacing: 32) {
        ForEach(Array(steps.enumerated()), id: \.offset) { index, step in stepView(index, step) }
      }
      .padding()
    }
    #endif
  }

  private func stepView(_ index: Int, _ step: Step) -> some View {
    VStack(alignment: .leading, spacing: 14) {
      Text("Step \(index + 1) of \(steps.count)").font(.caption.bold()).foregroundStyle(.secondary)
      Text(step.title).font(.title2.bold())
      Text(step.text).fixedSize(horizontal: false, vertical: true)
      picture(step.picture)
        .padding(14)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 20).fill(Color.black.opacity(0.88)))
        .environment(\.colorScheme, .dark) // Shortcuts' editor is dark-looking in both modes here
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Drawing of the Shortcuts screen for this step")
    }
    .frame(maxWidth: 520, alignment: .leading)
    .frame(maxWidth: .infinity)
  }

  // MARK: The drawings

  @ViewBuilder
  private func picture(_ picture: Picture) -> some View {
    switch picture {
    case .automationTab: automationTab
    case .notificationTrigger: notificationTrigger
    case .banks: banksTrigger
    case .dictionary: dictionary
    case .logPayment: logPayment
    }
  }

  private var automationTab: some View {
    VStack(alignment: .leading, spacing: 18) {
      HStack {
        Text("Automation").font(.title.bold())
        Spacer()
        Image(systemName: "plus").font(.title3.bold()).foregroundStyle(.blue)
          .frame(width: 40, height: 40).background(Circle().fill(.white.opacity(0.12)))
          .outlined()
      }
      Card { Text("Personal automations show here").foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
      HStack {
        ForEach(["Shortcuts", "Automation", "Gallery"], id: \.self) { tab in
          Text(tab).font(.caption.bold())
            .foregroundStyle(tab == "Automation" ? .blue : .secondary)
            .padding(.vertical, 8).frame(maxWidth: .infinity)
            .background(Capsule().fill(tab == "Automation" ? .white.opacity(0.12) : .clear))
            .modifier(OutlinedIf(on: tab == "Automation"))
        }
      }
      .padding(4)
      .background(Capsule().fill(.white.opacity(0.06)))
    }
  }

  private var notificationTrigger: some View {
    VStack(spacing: 10) {
      ForEach([("clock.fill", "Time of Day", Color.blue), ("bell.badge.fill", "Notification", .red),
               ("envelope.fill", "Email", .blue), ("message.fill", "Message", .green)], id: \.1) { symbol, name, color in
        Card {
          HStack(spacing: 12) {
            Image(systemName: symbol).foregroundStyle(color).frame(width: 24)
            Text(name)
            Spacer()
            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
          }
        }
        .modifier(OutlinedIf(on: name == "Notification"))
      }
    }
  }

  private var banksTrigger: some View {
    VStack(alignment: .leading, spacing: 12) {
      Card {
        VStack(alignment: .leading, spacing: 10) {
          HStack(spacing: 8) {
            Image(systemName: "bell.badge.fill").foregroundStyle(.red)
            Text("When I receive a notification from")
          }
          FlowLayout(spacing: 6) {
            ForEach(shownBanks, id: \.self) { bank in AppToken(name: bank) }
          }
          .outlined()
        }
      }
      Card {
        VStack(alignment: .leading, spacing: 10) {
          HStack { Text("Run After Confirmation"); Spacer() }
          Divider()
          HStack { Text("Run Immediately"); Spacer(); Image(systemName: "checkmark").foregroundStyle(.blue) }
            .outlined()
        }
      }
    }
  }

  private var dictionary: some View {
    VStack(spacing: 0) {
      Card {
        VStack(alignment: .leading, spacing: 12) {
          HStack(spacing: 10) {
            ActionIcon(symbol: "book.closed.fill", color: .orange)
            Text("Dictionary").font(.headline)
          }
          ForEach([("app", "App Name"), ("title", "Title"), ("subtitle", "Subtitle"), ("body", "Body")], id: \.0) { key, value in
            Divider()
            HStack {
              Text(key).frame(width: 80, alignment: .leading)
              Variable(name: value, symbol: "bell.badge")
              Spacer()
            }
          }
        }
      }
      .outlined()
      connector
      Card {
        HStack(spacing: 10) {
          ActionIcon(symbol: "creditcard.fill", color: .indigo)
          Text("Log")
          Variable(name: "Dictionary", symbol: "book.closed.fill", color: .orange)
          Spacer()
        }
      }
      .opacity(0.4)
    }
  }

  private var logPayment: some View {
    VStack(spacing: 0) {
      Card {
        HStack(spacing: 10) {
          ActionIcon(symbol: "book.closed.fill", color: .orange)
          Text("Dictionary").font(.headline)
          Spacer()
          Text("4 items").foregroundStyle(.secondary)
        }
      }
      .opacity(0.4)
      connector
      Card {
        HStack(spacing: 10) {
          ActionIcon(symbol: "creditcard.fill", color: .indigo)
          Text("Log")
          Variable(name: "Dictionary", symbol: "book.closed.fill", color: .orange)
          Spacer()
        }
      }
      .outlined()
    }
  }

  private var connector: some View {
    Rectangle().fill(.white.opacity(0.25)).frame(width: 2, height: 14)
  }

  /// Up to three of the banks the trigger names; "Your bank" when none is on.
  private var shownBanks: [String] { banks.isEmpty ? ["Your bank"] : Array(banks.prefix(3)) }
}

/// One block of the Shortcuts editor.
private struct Card<Content: View>: View {
  @ViewBuilder let content: Content
  var body: some View {
    content
      .padding(12)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(RoundedRectangle(cornerRadius: 16).fill(.white.opacity(0.09)))
  }
}

/// An app in the trigger: a letter on a coloured square (no bank's logo), then its name.
private struct AppToken: View {
  let name: String
  var body: some View {
    HStack(spacing: 5) {
      Text(String(name.prefix(1))).font(.caption.bold()).foregroundStyle(.white)
        .frame(width: 20, height: 20)
        .background(RoundedRectangle(cornerRadius: 5).fill(Color(hue: Double(abs(name.hashValue % 360)) / 360, saturation: 0.6, brightness: 0.75)))
      Text(name).foregroundStyle(.blue)
    }
    .padding(.horizontal, 8).padding(.vertical, 5)
    .background(Capsule().fill(.blue.opacity(0.15)))
  }
}

/// A variable as Shortcuts shows one: its icon and name in a blue capsule.
private struct Variable: View {
  let name: String
  let symbol: String
  var color: Color = .blue
  var body: some View {
    Label(name, systemImage: symbol).font(.subheadline.bold())
      .foregroundStyle(.blue)
      .labelStyle(VariableLabel(color: color))
      .padding(.horizontal, 8).padding(.vertical, 4)
      .background(RoundedRectangle(cornerRadius: 8).fill(.blue.opacity(0.15)))
  }

  struct VariableLabel: LabelStyle {
    let color: Color
    func makeBody(configuration: Configuration) -> some View {
      HStack(spacing: 4) {
        configuration.icon.foregroundStyle(color)
        configuration.title
      }
    }
  }
}

private struct ActionIcon: View {
  let symbol: String
  let color: Color
  var body: some View {
    Image(systemName: symbol).font(.footnote.bold()).foregroundStyle(.white)
      .frame(width: 28, height: 28)
      .background(RoundedRectangle(cornerRadius: 7).fill(color.gradient))
  }
}

/// The thing to tap: an orange outline.
private struct OutlinedIf: ViewModifier {
  let on: Bool
  func body(content: Content) -> some View {
    content.overlay {
      if on { RoundedRectangle(cornerRadius: 18).strokeBorder(.orange, lineWidth: 2.5).padding(-4) }
    }
  }
}

private extension View {
  func outlined() -> some View { modifier(OutlinedIf(on: true)) }
}
