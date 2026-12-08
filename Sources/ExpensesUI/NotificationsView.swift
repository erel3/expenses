import ExpensesCore
import SwiftUI

/// Every notification Log Payment saved, by app, each marked by what became of it: read (a payment,
/// a greyed row, folded into a statement row), ignored (a rule knows it is no money), not handled
/// (no rule knows it), seen (no rule, nothing to do), hidden, repeat (a repeat, or a push the
/// statement replaced: nothing to do either).
struct NotificationsView: View {
  let feed: Feed
  let now: Date
  let calendar: Calendar
  @State private var deletingApp: String?
  @State private var teaching: Push?
  @State private var deleting: Push?

  /// The notifications, not the payments typed in by hand.
  static func notifications(_ feed: Feed) -> [Push] { feed.notifications }

  static func use(of push: Push, in uses: [String: Ledger.Use]) -> Ledger.Use {
    push.id.flatMap { uses[$0] } ?? .repeated
  }

  var body: some View {
    let uses = feed.uses
    let byApp = Dictionary(grouping: Self.notifications(feed), by: \.app)
    let apps = byApp.keys.sorted { (byApp[$0]?.count ?? 0) > (byApp[$1]?.count ?? 0) }
    let open = feed.notHandled
    return Group {
      if apps.isEmpty, feed.isReading {
        ProgressView("Reading notifications…")
      } else if apps.isEmpty {
        ContentUnavailableView("No notifications yet", systemImage: "bell",
                               description: Text("Every bank notification Log Payment saves shows here."))
      } else {
        List {
          // What the tab's badge counts, from every bank, right here: no hunting app by app.
          if !open.isEmpty {
            Section {
              ForEach(open, id: \.self) { push in
                NotificationRow(push: push, use: .unused, feed: feed, now: now, calendar: calendar, showsApp: true,
                                teaching: $teaching, deleting: $deleting)
              }
            } header: {
              NotHandledHeader(open: open, feed: feed)
            } footer: {
              Text("No rule reads these. Tap one to say what it is, or mark them seen when there is nothing to do.")
            }
          }
          Section {
            ForEach(apps, id: \.self) { app in
              let pushes = byApp[app] ?? []
              NavigationLink {
                AppNotifications(app: app, pushes: pushes, feed: feed, now: now, calendar: calendar)
              } label: {
                VStack(alignment: .leading, spacing: 3) {
                  Text(Self.name(app)).font(.headline)
                  Text(Self.counts(pushes, uses)).font(.caption).foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
              }
              .contextMenu { if feed.canCorrect { Button("Delete All…", role: .destructive) { deletingApp = app } } }
              .swipeActions { if feed.canCorrect { Button("Delete All…", role: .destructive) { deletingApp = app } } }
            }
          } header: {
            if !open.isEmpty { Text("Banks") }
          }
        }
      }
    }
    .navigationTitle("Notifications")
    .teachingSheet($teaching, feed: feed)
    .deleteConfirmation($deleting, feed: feed)
    .deleteApp($deletingApp, pushes: deletingApp.map { byApp[$0] ?? [] } ?? [], feed: feed)
  }

  /// A notification passed in without its app (the raw Shortcut Input, not the Dictionary).
  static func name(_ app: String) -> String { app.isEmpty ? "No app name" : app }

  /// "98 read · 40 ignored · 5 not handled"
  static func counts(_ pushes: [Push], _ uses: [String: Ledger.Use]) -> String {
    let marks = pushes.map { use(of: $0, in: uses) }
    return [Ledger.Use.unused, .used, .ignored, .seen, .hidden, .repeated].compactMap { use in
      let count = marks.filter { $0 == use }.count
      return count == 0 ? nil : "\(count) \(use == .repeated ? "repeats" : label(use))"
    }.joined(separator: " · ")
  }

  /// What a mark says: "read", "not handled"…
  static func label(_ use: Ledger.Use) -> String {
    switch use {
    case .used: "read"
    case .ignored: "ignored"
    case .unused: "not handled"
    case .seen: "seen"
    case .hidden: "hidden"
    case .repeated: "repeat"
    }
  }

  @ViewBuilder static func mark(_ use: Ledger.Use) -> some View {
    switch use {
    case .used: Label("read", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
    case .ignored: Label("ignored", systemImage: "minus.circle").foregroundStyle(.secondary)
    case .unused: Label("not handled", systemImage: "circle.dashed").foregroundStyle(.orange)
    case .seen: Label("seen", systemImage: "eye").foregroundStyle(.secondary)
    case .hidden: Label("hidden", systemImage: "eye.slash").foregroundStyle(.secondary)
    case .repeated: Label("repeat", systemImage: "arrow.triangle.2.circlepath").foregroundStyle(.secondary)
    }
  }
}

/// One app's notifications: its rules, what no rule took, then everything, newest first.
struct AppNotifications: View {
  let app: String
  let pushes: [Push]
  let feed: Feed
  let now: Date
  let calendar: Calendar
  @State private var teaching: Push?
  @State private var deleting: Push?
  @State private var deletingApp: String?
  @State private var query = ""
  /// Only the notifications that became this (read, ignored…); nil: all.
  @State private var only: Ledger.Use?
  @Environment(\.dismiss) private var dismiss
  /// Rows drawn at once: a bank's whole history is tens of thousands; search or the filter narrow it.
  private static let shownAtOnce = 300

  var body: some View {
    let uses = feed.uses
    let open = pushes.filter { NotificationsView.use(of: $0, in: uses) == .unused }
    let rules = feed.rules.filter { $0.isFor(app: app) }
    let bank = feed.banks.first { $0.owns(app) }
    return List {
      if let bank, !bank.on {
        Section {
          Button("Turn On \(bank.name) Rules") { feed.changeRule?(.bank(app: bank.app, on: true)) }
            .disabled(feed.changeRule == nil)
        } footer: {
          Text("\(bank.name) is off in Settings → Banks: its built-in rules read nothing.")
        }
      }
      Section {
        NavigationLink {
          RulesView(app: app, feed: feed)
        } label: {
          LabeledContent("Rules", value: "\(rules.filter { $0.enabled != false }.count) on")
        }
      }
      if !open.isEmpty {
        Section {
          ForEach(open, id: \.self) { row($0, uses) }
        } header: {
          NotHandledHeader(open: open, feed: feed)
        }
      }
      let words = query.trimmingCharacters(in: .whitespaces)
      let found = pushes.filter { push in
        (only == nil || NotificationsView.use(of: push, in: uses) == only)
          && (words.isEmpty || push.title.localizedCaseInsensitiveContains(words) || push.body.localizedCaseInsensitiveContains(words))
      }
      Section {
        ForEach(found.prefix(Self.shownAtOnce), id: \.self) { row($0, uses) }
      } header: {
        HStack {
          Text(only.map { "\(NotificationsView.label($0).capitalized) (\(found.count))" } ?? "All (\(found.count))")
          Spacer()
          Menu {
            Picker("Show", selection: $only) {
              Text("All").tag(Ledger.Use?.none)
              ForEach([Ledger.Use.unused, .used, .ignored, .seen, .hidden, .repeated], id: \.self) { use in
                Text(NotificationsView.label(use).capitalized).tag(Ledger.Use?.some(use))
              }
            }
          } label: {
            Label("Show", systemImage: "line.3.horizontal.decrease.circle")
          }
          .font(.caption)
          .buttonStyle(.borderless)
        }
      } footer: {
        if found.count > Self.shownAtOnce { Text("The newest \(Self.shownAtOnce) of \(found.count): search to find older ones.") }
      }
      if feed.canCorrect {
        Section {
          Button("Delete All \(NotificationsView.name(app)) Notifications…", role: .destructive) { deletingApp = app }
        } footer: {
          Text("For an app you no longer use, or one captured by mistake. Its rules stay.")
        }
      }
    }
    .navigationTitle(NotificationsView.name(app))
    .searchable(text: $query, prompt: "Title or text")
    .deleteApp($deletingApp, pushes: pushes, feed: feed) { dismiss() }
    .teachingSheet($teaching, feed: feed)
    .deleteConfirmation($deleting, feed: feed)
  }

  private func row(_ push: Push, _ uses: [String: Ledger.Use]) -> some View {
    NotificationRow(push: push, use: NotificationsView.use(of: push, in: uses), feed: feed, now: now, calendar: calendar,
                    teaching: $teaching, deleting: $deleting)
  }
}

/// "Not handled" with Mark All Seen: ads and the like, looked at, nothing to do. Unlike Hide it
/// never touches money: a rule made later still reads them.
struct NotHandledHeader: View {
  let open: [Push]
  let feed: Feed

  var body: some View {
    HStack {
      Text("Not handled")
      Spacer()
      if feed.canCorrect {
        Button("Mark All Seen") { feed.apply(open.compactMap(\.id).map { Correction.seen(id: $0) }) }
          .font(.caption)
          .buttonStyle(.borderless)
      }
    }
  }
}

/// One saved notification and what became of it. One no rule reads opens "What Is This?"; the
/// whole card is the button (selectable text took the taps, only the gaps answered). The text is
/// selectable in the sheet.
struct NotificationRow: View {
  let push: Push
  let use: Ledger.Use
  let feed: Feed
  let now: Date
  let calendar: Calendar
  /// Lists mixing banks name the bank.
  var showsApp = false
  @Binding var teaching: Push?
  @Binding var deleting: Push?

  private var canTeach: Bool { feed.teacher != nil && feed.changeRule != nil }

  var body: some View {
    let teachable = canTeach && (use == .unused || use == .seen)
    // A notification that made a payment opens it; one no rule reads opens What Is This?; the
    // rest (ignored, a repeat) have nothing behind them and look it: no chevron, no press.
    let payment = use == .used ? push.id.flatMap(feed.payment(madeFrom:)) : nil
    return Group {
      if let payment {
        NavigationLink {
          PaymentView(feed: feed, original: payment, now: now, calendar: calendar)
        } label: {
          card(chevron: false)
        }
      } else if teachable {
        Button { teaching = push } label: { card(chevron: true) }
          .buttonStyle(.plain)
      } else {
        card(chevron: false)
      }
    }
    .opacity(use == .hidden ? 0.45 : 1)
    // Only what reparse listed: a repeat or a push the statement replaced is not there.
    .contextMenu {
      if feed.canCorrect, let id = push.id {
        if canTeach, use != .repeated { Button("What Is This?…") { teaching = push } }
        if use == .unused { Button("Seen, Nothing to Do") { feed.apply(.seen(id: id)) } }
        if use == .seen { Button("Not Seen") { feed.apply(.unseen(id: id)) } }
        if use == .hidden { Button("Unhide") { feed.apply(.unhide(id: id)) } }
        if use != .repeated { Button("Delete…", role: .destructive) { deleting = push } }
      }
    }
  }

  private func card(chevron: Bool) -> some View {
    let when = push.date.map { Dates.day($0, now: now, calendar: calendar) + " " + Dates.time($0, calendar: calendar) } ?? push.time
    return HStack(alignment: .top, spacing: 10) {
        VStack(alignment: .leading, spacing: 3) {
          Text(showsApp ? "\(NotificationsView.name(push.app)) · \(when)" : when)
            .font(.caption).foregroundStyle(.secondary)
          Text(push.title).bold()
          Text(push.body).foregroundStyle(.secondary).lineLimit(4)
        }
        Spacer(minLength: 4)
        VStack(alignment: .trailing, spacing: 6) {
        NotificationsView.mark(use).font(.caption).labelStyle(.titleAndIcon).fixedSize()
        if chevron { Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary) }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.vertical, 2)
    .contentShape(Rectangle())
  }
}

extension View {
  /// "What Is This?" for the notification being taught.
  func teachingSheet(_ teaching: Binding<Push?>, feed: Feed) -> some View {
    sheet(isPresented: Binding(get: { teaching.wrappedValue != nil }, set: { if !$0 { teaching.wrappedValue = nil } })) {
      if let push = teaching.wrappedValue, let teacher = feed.teacher { WhatIsThisView(push: push, feed: feed, teacher: teacher) }
    }
  }

  /// "Delete All…" for one app's notifications, confirmed, with what it takes from the totals.
  /// Every one is a delete correction: Recently Deleted restores them for 7 days.
  func deleteApp(_ app: Binding<String?>, pushes: [Push], feed: Feed, done: @escaping () -> Void = {}) -> some View {
    let ids = Set(pushes.compactMap(\.id))
    let payments = app.wrappedValue == nil ? [] : feed.payments(madeFrom: ids)
    let spent = payments.reduce(0) { $0 + ($1.value ?? 0) }
    return confirmationDialog(
      "Delete all \(app.wrappedValue.map(NotificationsView.name) ?? "") notifications?",
      isPresented: Binding(get: { app.wrappedValue != nil }, set: { if !$0 { app.wrappedValue = nil } }),
      titleVisibility: .visible
    ) {
      Button("Delete \(ids.count) Notifications", role: .destructive) {
        feed.apply(ids.sorted().map { .delete(id: $0) })
        app.wrappedValue = nil
        done()
      }
    } message: {
      Text(payments.isEmpty
        ? "None of them made a payment. Recently Deleted restores them for 7 days."
        : "\(payments.count) payments made from them (\(Money.text(spent))) go too. Recently Deleted restores them for 7 days.")
    }
  }
}
