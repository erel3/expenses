import ExpensesCore
import SwiftUI

/// Every notification Log Payment saved, by app, each marked by what became of it: read (a payment,
/// a greyed row, folded into a statement row), ignored (a rule knows it is no money), not handled
/// (no rule knows it, a repeat, a push the statement did not list), hidden.
struct NotificationsView: View {
  let feed: Feed
  let now: Date
  let calendar: Calendar

  /// The notifications, not the payments typed in by hand.
  static func notifications(_ feed: Feed) -> [Push] { feed.captured.filter { $0.app != "Manual" } }

  /// What no rule took (hidden ones left out): the tab's badge.
  @MainActor static func notHandled(_ feed: Feed) -> [Push] {
    let uses = Ledger.uses(feed.pushes)
    return notifications(feed).filter { use(of: $0, in: uses) == .unused }
  }

  static func use(of push: Push, in uses: [String: Ledger.Use]) -> Ledger.Use {
    push.id.flatMap { uses[$0] } ?? .unused
  }

  var body: some View {
    let uses = Ledger.uses(feed.pushes)
    let byApp = Dictionary(grouping: Self.notifications(feed), by: \.app)
    let apps = byApp.keys.sorted { (byApp[$0]?.count ?? 0) > (byApp[$1]?.count ?? 0) }
    return Group {
      if apps.isEmpty {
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
        }
      }
    }
    .navigationTitle("Notifications")
  }

  /// A notification passed in without its app (the raw Shortcut Input, not the Dictionary).
  static func name(_ app: String) -> String { app.isEmpty ? "No app name" : app }

  /// "98 read · 40 ignored · 5 not handled"
  static func counts(_ pushes: [Push], _ uses: [String: Ledger.Use]) -> String {
    let marks = pushes.map { use(of: $0, in: uses) }
    let parts: [(Ledger.Use, String)] = [(.used, "read"), (.ignored, "ignored"), (.unused, "not handled"), (.hidden, "hidden")]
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
    case .hidden: Label("hidden", systemImage: "eye.slash").foregroundStyle(.secondary)
    }
  }
}

/// One app's notifications: what no rule took first, then everything, newest first.
struct AppNotifications: View {
  let app: String
  let pushes: [Push]
  let feed: Feed
  let now: Date
  let calendar: Calendar

  var body: some View {
    let uses = Ledger.uses(feed.pushes)
    let open = pushes.filter { NotificationsView.use(of: $0, in: uses) == .unused }
    return List {
      if !open.isEmpty {
        Section("Not handled") { ForEach(open, id: \.self) { row($0, uses) } }
      }
      Section("All") { ForEach(pushes, id: \.self) { row($0, uses) } }
    }
    .navigationTitle(NotificationsView.name(app))
  }

  private func row(_ push: Push, _ uses: [String: Ledger.Use]) -> some View {
    let use = NotificationsView.use(of: push, in: uses)
    return HStack(alignment: .top, spacing: 10) {
      VStack(alignment: .leading, spacing: 3) {
        Text(push.date.map { Dates.day($0, now: now, calendar: calendar) + " " + Dates.time($0, calendar: calendar) } ?? push.time)
          .font(.caption).foregroundStyle(.secondary)
        Text(push.title).bold()
        Text(push.body).foregroundStyle(.secondary).lineLimit(4)
      }
      .textSelection(.enabled)
      Spacer(minLength: 4)
      NotificationsView.mark(use).font(.caption).labelStyle(.titleAndIcon).fixedSize()
    }
    .padding(.vertical, 2)
    .opacity(use == .hidden ? 0.45 : 1)
    // An ad, a broken test entry: hidden (the line itself stays in the file). Only what reparse
    // listed can be: a repeat or a push the statement replaced is not there.
    .contextMenu {
      if feed.apply != nil, let id = push.id {
        if use == .unused { Button("Hide", role: .destructive) { feed.apply?(.hide(id: id)) } }
        if use == .hidden { Button("Unhide") { feed.apply?(.unhide(id: id)) } }
      }
    }
  }
}
