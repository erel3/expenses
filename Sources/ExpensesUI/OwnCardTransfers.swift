import ExpensesCore
import SwiftUI

/// The transfers to one card the own-card question asks about, newest first, each opening its
/// payment, with the same two answers.
struct OwnCardTransfers: View {
  let feed: Feed
  let question: OwnQuestion
  let now: Date
  let calendar: Calendar
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    let transfers = Ledger.newestFirst(feed.pushes.filter { $0.ownKey == question.key && !$0.isHidden })
    List {
      if feed.canCorrect {
        Section {
          HStack {
            Button("Mine, not spending") { answer(.own(value: question.key)) }
            Button("Not mine") { answer(.notOwn(value: question.key)) }
          }
          .buttonStyle(.bordered)
        } footer: {
          Text("Counted as spending until you answer.")
        }
      }
      Section("\(transfers.count) transfers · \(Money.text(question.value))") {
        ForEach(transfers, id: \.rowKey) { push in
          NavigationLink {
            PaymentView(feed: feed, original: push, now: now, calendar: calendar)
          } label: {
            HStack {
              Text(push.date.map { Dates.day($0, now: now, calendar: calendar) } ?? push.time).monospacedDigit()
              Spacer()
              Text(Money.text(push.value ?? 0)).monospacedDigit()
            }
          }
        }
      }
    }
    .navigationTitle(question.details)
  }

  private func answer(_ correction: Correction) {
    feed.apply(correction)
    dismiss()
  }
}
