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

  /// The notifications, not the payments typed in by hand.
  static func notifications(_ feed: Feed) -> [Push] { feed.captured.filter { $0.app != "Manual" } }

  /// What no rule took and nobody looked at: the tab's badge.
  @MainActor static func notHandled(_ feed: Feed) -> [Push] {
    let uses = feed.uses
    return notifications(feed).filter { use(of: $0, in: uses) == .unused }
  }

  static func use(of push: Push, in uses: [String: Ledger.Use]) -> Ledger.Use {
    push.id.flatMap { uses[$0] } ?? .repeated
  }

  var body: some View {
    let uses = feed.uses
    let byApp = Dictionary(grouping: Self.notifications(feed), by: \.app)
    let apps = byApp.keys.sorted { (byApp[$0]?.count ?? 0) > (byApp[$1]?.count ?? 0) }
    return Group {
      if apps.isEmpty, feed.isReading {
        ProgressView("Reading notifications…")
      } else if apps.isEmpty {
        ContentUnavailableView("No notifications yet", systemImage: "bell",
                               description: Text("Every bank notification Log Payment saves shows here."))
      } else {
        List(apps, id: \.self) { app in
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
      }
    }
    .navigationTitle("Notifications")
    .deleteApp($deletingApp, pushes: deletingApp.map { byApp[$0] ?? [] } ?? [], feed: feed)
  }

  /// A notification passed in without its app (the raw Shortcut Input, not the Dictionary).
  static func name(_ app: String) -> String { app.isEmpty ? "No app name" : app }

  /// "98 read · 40 ignored · 5 not handled"
  static func counts(_ pushes: [Push], _ uses: [String: Ledger.Use]) -> String {
    let marks = pushes.map { use(of: $0, in: uses) }
    let parts: [(Ledger.Use, String)] = [(.unused, "not handled"), (.used, "read"), (.ignored, "ignored"), (.seen, "seen"),
                                         (.hidden, "hidden"), (.repeated, "repeats")]
    return parts.compactMap { use, name in
      let count = marks.filter { $0 == use }.count
      return count == 0 ? nil : "\(count) \(name)"
    }.joined(separator: " · ")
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
  @Environment(\.dismiss) private var dismiss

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
          HStack {
            Text("Not handled")
            Spacer()
            // Ads and the like: looked at, nothing to do. Unlike Hide, never touches money: a rule
            // made later still reads them.
            if feed.canCorrect {
              Button("Mark All Seen") { feed.apply(open.compactMap(\.id).map { Correction.seen(id: $0) }) }
                .font(.caption)
                .buttonStyle(.borderless)
            }
          }
        }
      }
      Section("All") { ForEach(pushes, id: \.self) { row($0, uses) } }
      if feed.canCorrect {
        Section {
          Button("Delete All \(NotificationsView.name(app)) Notifications…", role: .destructive) { deletingApp = app }
        } footer: {
          Text("For an app you no longer use, or one captured by mistake. Its rules stay.")
        }
      }
    }
    .navigationTitle(NotificationsView.name(app))
    .deleteApp($deletingApp, pushes: pushes, feed: feed) { dismiss() }
    .sheet(isPresented: Binding(get: { teaching != nil }, set: { if !$0 { teaching = nil } })) {
      if let push = teaching, let teacher = feed.teacher { WhatIsThisView(push: push, feed: feed, teacher: teacher) }
    }
  }

  private var canTeach: Bool { feed.teacher != nil && feed.changeRule != nil }

  private func row(_ push: Push, _ uses: [String: Ledger.Use]) -> some View {
    let use = NotificationsView.use(of: push, in: uses)
    // What no rule reads opens "What Is This?"; the whole card is the button (selectable text took
    // the taps, only the gaps answered). The text is selectable in the sheet.
    let teachable = canTeach && (use == .unused || use == .seen)
    return Button { if teachable { teaching = push } } label: {
      HStack(alignment: .top, spacing: 10) {
        VStack(alignment: .leading, spacing: 3) {
          Text(push.date.map { Dates.day($0, now: now, calendar: calendar) + " " + Dates.time($0, calendar: calendar) } ?? push.time)
            .font(.caption).foregroundStyle(.secondary)
          Text(push.title).bold()
          Text(push.body).foregroundStyle(.secondary).lineLimit(4)
        }
        Spacer(minLength: 4)
        VStack(alignment: .trailing, spacing: 6) {
          NotificationsView.mark(use).font(.caption).labelStyle(.titleAndIcon).fixedSize()
          if teachable { Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary) }
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.vertical, 2)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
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
    .deleteConfirmation($deleting, feed: feed)
  }
}

extension View {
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
