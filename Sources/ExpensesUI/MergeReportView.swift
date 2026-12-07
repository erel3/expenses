import ExpensesCore
import SwiftUI

/// What the statement merge did on the last read: notifications and typed entries matched to
/// statement rows, notifications the statement did not list (dropped; kept at a statement's edge),
/// rows a later statement replaced. A drop is the only step that takes a payment away, so every
/// drop is listed.
struct MergeReportView: View {
  let notes: [MergeNote]
  let now: Date
  let calendar: Calendar

  var body: some View {
    List {
      Section { Text(MergeNote.summary(notes)) }
      group(.dropped, "Dropped: not in the statement",
            "The statement lists every payment of the days it covers; a notification it does not list is left out.")
      group(.keptAtEdge, "Kept at the edges",
            "On a statement's first or last day the payment may belong to the day outside it.")
      group(.replaced, "Rows replaced by a later statement", nil)
      group(.typedFolded, "Typed entries matched", nil)
      group(.folded, "Notifications matched", nil)
    }
    .navigationTitle("Statement Merge")
  }

  @ViewBuilder private func group(_ kind: MergeNote.Kind, _ title: String, _ footer: String?) -> some View {
    let notes = notes.filter { $0.kind == kind }
    if !notes.isEmpty {
      Section {
        ForEach(Array(notes.enumerated()), id: \.offset) { _, note in row(note) }
      } header: {
        Text("\(title) (\(notes.count))")
      } footer: {
        if let footer { Text(footer) }
      }
    }
  }

  private func row(_ note: MergeNote) -> some View {
    HStack(alignment: .firstTextBaseline) {
      VStack(alignment: .leading, spacing: 2) {
        Text(note.merchant ?? note.app ?? "").lineLimit(2)
        Text([note.time.flatMap(Push.parseTime).map { Dates.day($0, now: now, calendar: calendar) }, note.app, note.row.map { "→ \($0)" }]
          .compactMap { $0 }.joined(separator: " · "))
          .font(.caption).foregroundStyle(.secondary)
      }
      Spacer()
      if let value = note.value { Text(Money.text(value, code: Currency.tenge)).monospacedDigit() }
    }
  }
}
