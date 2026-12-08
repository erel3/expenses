import ExpensesCore
import SwiftUI

/// The automation, step by step: each page says what to do and shows a drawing of that Shortcuts
/// screen with the thing to tap outlined (owner 2026-12-08: instructions with a visual of
/// Shortcuts). Drawn, not screenshots: light and dark follow the phone, nothing personal is in
/// them, and a changed Shortcuts screen is a few lines here. Drawn from the owner's iOS 27
/// screenshots (2026-12-08: Library → Automation → +, a trigger with Automation and Notify
/// switches, Select Variable). Pages on the iPhone; one column elsewhere (render tests).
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

  enum Picture { case library, notificationTrigger, banks, dictionary, logPayment, finished }

  var steps: [Step] {
    let apps = banks.isEmpty ? "your bank apps" : ListFormatter.localizedString(byJoining: banks)
    return [
      Step(title: "Open Automation", text: "In Shortcuts, tap Library, then Automation, then +.", picture: .library),
      Step(title: "When a notification comes",
           text: "If Shortcuts asks what the shortcut should do, tap Edit. Search Notification and pick the one "
             + "under Automation.",
           picture: .notificationTrigger),
      Step(title: "From your banks",
           text: "Tap App and pick \(apps) (and any other bank app you use). Tap the arrow next to them: "
             + "Automation on, Notify off.",
           picture: .banks),
      Step(title: "Add a Dictionary",
           text: "Search Dictionary and add it. Add four Text items named app, title, subtitle and body. For each "
             + "value tap Select Variable, then Notification; tap it again and choose App, Title, Subtitle or Body.",
           picture: .dictionary),
      Step(title: "Add Log Payment",
           text: "Search Expenses and add Log Payment under the Dictionary: it shows as Log Dictionary. Tap back "
             + "and it is saved.",
           picture: .logPayment),
      Step(title: "Finished",
           text: "It looks like this. In Library → Automation it reads When I get a notification from any of "
             + "your apps, switched on.",
           picture: .finished),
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
      ShortcutsDrawing(picture: step.picture, banks: banks)
    }
    .frame(maxWidth: 520, alignment: .leading)
    .frame(maxWidth: .infinity)
  }
}

/// A drawing of one Shortcuts screen, the thing to tap outlined in orange; `.finished` is the whole
/// automation as it should end up (also on the capture setup's By Hand tab).
struct ShortcutsDrawing: View {
  let picture: CaptureGuide.Picture
  /// The bank apps the trigger names: the banks switched on.
  let banks: [String]

  var body: some View {
    drawing
      .padding(14)
      .frame(maxWidth: .infinity)
      .background(RoundedRectangle(cornerRadius: 20).fill(Color.black.opacity(0.88)))
      .environment(\.colorScheme, .dark) // Shortcuts' editor is dark-looking in both modes here
      .accessibilityElement(children: .combine)
      .accessibilityLabel(picture == .finished ? "Drawing of the finished automation in Shortcuts"
                                               : "Drawing of the Shortcuts screen for this step")
  }

  @ViewBuilder
  private var drawing: some View {
    switch picture {
    case .library: library
    case .notificationTrigger: notificationTrigger
    case .banks: trigger(outlined: true)
    case .dictionary:
      VStack(spacing: 0) {
        dictionary.outlined()
        connector
        log.opacity(0.4)
      }
    case .logPayment:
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
        log.outlined()
      }
    case .finished:
      VStack(spacing: 0) {
        trigger(outlined: false)
        connector
        dictionary
        connector
        log
      }
    }
  }

  private var library: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text("Library").font(.title.bold())
      Card {
        VStack(spacing: 0) {
          ForEach([("rectangle.stack", "All Shortcuts"), ("square.and.arrow.up", "Share Sheet"),
                   ("square.grid.2x2", "Gallery"), ("clock.badge.checkmark", "Automation")], id: \.1) { symbol, name in
            HStack(spacing: 12) {
              Image(systemName: symbol).foregroundStyle(.blue).frame(width: 24)
              Text(name)
              Spacer()
              Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
            }
            .padding(.vertical, 8)
            .modifier(OutlinedIf(on: name == "Automation"))
          }
        }
      }
      Image(systemName: "arrow.down").foregroundStyle(.secondary).frame(maxWidth: .infinity)
      HStack {
        Text("Automation").font(.title2.bold())
        Spacer()
        Image(systemName: "plus").font(.title3.bold())
          .frame(width: 44, height: 44).background(Circle().fill(.white.opacity(0.12)))
          .outlined()
      }
    }
  }

  private var notificationTrigger: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 8) {
        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
        Text("Notification")
        Spacer()
      }
      .padding(10)
      .background(Capsule().fill(.white.opacity(0.09)))
      Card {
        HStack(spacing: 12) {
          ActionIcon(symbol: "bell.badge.fill", color: .red)
          Text("Show Notification")
          Spacer()
        }
      }
      .opacity(0.4)
      Text("Automation").font(.headline).padding(.top, 4)
      Card {
        HStack(spacing: 12) {
          Image(systemName: "bell.badge.fill").foregroundStyle(.red).frame(width: 28)
          VStack(alignment: .leading, spacing: 2) {
            Text("Notification").font(.headline)
            Text("When I receive a notification from …").font(.caption).foregroundStyle(.secondary)
          }
          Spacer()
        }
      }
      .outlined()
    }
  }

  private func trigger(outlined: Bool) -> some View {
    Card {
      VStack(alignment: .leading, spacing: 10) {
        HStack(spacing: 8) {
          Image(systemName: "bell.badge.fill").foregroundStyle(.red)
          Text("When I receive a notification from")
        }
        FlowLayout(spacing: 6) {
          ForEach(shownBanks, id: \.self) { bank in AppToken(name: bank) }
          Image(systemName: "plus").foregroundStyle(.blue)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Capsule().fill(.blue.opacity(0.15)))
        }
        .modifier(OutlinedIf(on: outlined))
        Divider()
        HStack { Text("Automation"); Spacer(); SwitchDrawing(on: true) }
          .modifier(OutlinedIf(on: outlined))
        Divider()
        HStack { Text("Notify"); Spacer(); SwitchDrawing(on: false) }
      }
    }
  }

  private var dictionary: some View {
    Card {
      VStack(alignment: .leading, spacing: 12) {
        HStack(spacing: 10) {
          ActionIcon(symbol: "book.closed.fill", color: .orange)
          Text("Dictionary").font(.headline)
        }
        ForEach([("app", "App"), ("title", "Title"), ("subtitle", "Subtitle"), ("body", "Body")], id: \.0) { key, value in
          Divider()
          HStack {
            Text(key).frame(width: 80, alignment: .leading)
            Variable(name: value, symbol: "bell.badge")
            Spacer()
          }
        }
      }
    }
  }

  private var log: some View {
    Card {
      HStack(spacing: 10) {
        ActionIcon(symbol: "creditcard.fill", color: .indigo)
        Text("Log")
        Variable(name: "Dictionary", symbol: "book.closed.fill", color: .orange)
        Spacer()
      }
    }
  }

  private var connector: some View {
    Rectangle().fill(.white.opacity(0.25)).frame(width: 2, height: 14)
  }

  /// Up to three of the banks the trigger names; "Your bank" when none is on.
  private var shownBanks: [String] { banks.isEmpty ? ["Your bank"] : Array(banks.prefix(3)) }
}

/// A switch as Shortcuts draws one (not a control: nothing to toggle in a drawing).
private struct SwitchDrawing: View {
  let on: Bool
  var body: some View {
    Capsule().fill(on ? Color.green : Color.white.opacity(0.25))
      .frame(width: 51, height: 31)
      .overlay(alignment: on ? .trailing : .leading) { Circle().fill(.white).padding(2) }
  }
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
