import ExpensesCore
import SwiftUI

/// The top of Payments: what waits for the owner, in one card. New shops without a category
/// (sorted in the suggestion sheet, ten at a time) and the own-card question (answered here).
/// ✕ is done with those shops for good: only a shop whose first payment comes later brings the
/// card back; before any ✕, this month's shops (owner 2026-12-08: sorting belongs on top of a
/// page, dismissable, never dismissed twice). Every shop stays in Categories → Other.
struct ToReview: View {
  let feed: Feed
  let now: Date
  let calendar: Calendar
  /// When ✕ was pressed last (seconds since 1970; 0: never). Per device.
  @AppStorage("reviewedShopsUntil") private var storedUntil: Double = 0
  /// The sample's own, in memory: done with its shops must not hide the real ones after it.
  @State private var sampleUntil: Double = 0
  private var reviewedUntil: Double {
    get { feed.isSample ? sampleUntil : storedUntil }
    nonmutating set { if feed.isSample { sampleUntil = newValue } else { storedUntil = newValue } }
  }
  @State private var sorting = false

  var body: some View {
    let shops = feed.canCorrect ? ToReview.newShops(feed, after: reviewedUntil, now: now, calendar: calendar) : []
    let question = feed.canCorrect ? feed.ownQuestions.first : nil
    if !shops.isEmpty || question != nil {
      VStack(alignment: .leading, spacing: 10) {
        HStack {
          Text("To Review").font(.headline)
          Spacer()
          if !shops.isEmpty {
            Button {
              withAnimation(.snappy) { reviewedUntil = Date.now.timeIntervalSince1970 }
            } label: {
              Label("Done With These Shops", systemImage: "xmark").labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
          }
        }
        if !shops.isEmpty {
          Button { sorting = true } label: {
            HStack {
              Label(shops.count == 1 ? "1 new shop without a category" : "\(shops.count) new shops without a category",
                    systemImage: "sparkles")
              Spacer()
              Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.borderless)
          .sheet(isPresented: $sorting) { CategorySuggestionsView(feed: feed, only: shops) }
        }
        if let question { ownQuestion(question) }
      }
      .padding(10)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(Color.yellow.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }
  }

  /// Shops without a category whose first payment came after the last ✕; never pressed: the
  /// ones paid this month (a whole imported history is Other's to sort, not a card's).
  static func newShops(_ feed: Feed, after reviewed: Double, now: Date, calendar: Calendar) -> [Ledger.Shop] {
    let month = Month(now, calendar: calendar)
    return feed.uncategorized.filter { shop in
      // A shop's history is newest first: its two ends, not every date (each one parsed, per redraw).
      let history = feed.history(of: shop.key)
      guard let newest = history.first?.date, let first = history.last?.date else { return false }
      return reviewed == 0 ? Month(newest, calendar: calendar) == month : first.timeIntervalSince1970 > reviewed
    }
  }

  /// "Is this your own card?" for transfers to a card or another bank: counted as spending until
  /// answered (owner, 2026-12-03), so nothing is lost while it waits. One card at a time, the
  /// most money first; every answer is a correction like any other.
  private func ownQuestion(_ question: OwnQuestion) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      let left = feed.ownQuestions.count
      Label("Is this your own card or account?" + (left > 1 ? " (1 of \(left))" : ""), systemImage: "creditcard")
      let transfers = question.count == 1 ? "1 transfer" : "\(question.count) transfers"
      // The transfers themselves, before answering for them.
      NavigationLink(value: Route.ownCard(question)) {
        Text("\(question.details): \(transfers), \(Money.text(question.value)). Counted as spending until you answer.")
          .font(.caption)
          .foregroundStyle(.secondary)
          .multilineTextAlignment(.leading)
      }
      .buttonStyle(.borderless)
      HStack {
        Button("Mine, not spending") { feed.apply(.own(value: question.key)) }
        Button("Not mine") { feed.apply(.notOwn(value: question.key)) }
      }
      .buttonStyle(.bordered) // two buttons in one list row: each its own tap on the iPhone
    }
  }
}
