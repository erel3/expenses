import ExpensesCore
import SwiftUI

/// Settings → Currency: what every total is shown in, the same on every device. The banks print
/// tenge; another currency is worked out at each month's rate.
struct CurrencySection: View {
  let feed: Feed

  var body: some View {
    Section {
      Picker("Show Amounts In", selection: Binding(get: { feed.base }, set: { feed.apply(.baseCurrency($0)) })) {
        ForEach(Currency.offered, id: \.self) { code in
          Text("\(code) \(Currency.symbol(code) == code ? "" : Currency.symbol(code))").tag(code)
        }
      }
      .disabled(!feed.canCorrect)
      if feed.unconverted > 0 {
        Text("\(feed.unconverted) payments wait for an exchange rate (offline?): they are left out of the totals until the next read gets one.")
          .font(.caption).foregroundStyle(.orange)
      }
    } header: {
      Text("Currency")
    } footer: {
      Text("""
        A payment in another currency uses what the bank charged in tenge, at the month's rate from \
        the free currency API (only the currency and the month are asked, never a payment; rates \
        start in March 2024, older months use the earliest).
        """)
    }
  }
}
