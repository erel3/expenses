import Foundation

/// Search over every month, made once per read: each keystroke then sweeps one buffer instead of
/// lowercasing, grouping and sorting the whole history (20 years: 1.2 s per keystroke before).
/// Every payment, newest first, is one lowercased UTF-8 record "shop \u{1} title \u{1} category"
/// in a single buffer; a query is found with `memmem` and each hit mapped to its payment by a
/// binary search over the records' starts. Hits come out in buffer order, newest first.
public struct SearchIndex: Sendable {
  /// Every counted payment, newest first.
  let payments: [Push]
  /// The records, each ended by a zero byte.
  private let text: [UInt8]
  /// Where each payment's record starts in `text`.
  private let starts: [Int]
  /// Every shop, most spent first, and what a query looks in: its name and key, lowercased.
  private let shops: [Ledger.Shop]
  private let shopTexts: [String]

  public init(_ pushes: [Push]) {
    payments = Ledger.newestFirst(Ledger.payments(pushes))
    var text: [UInt8] = []
    var starts: [Int] = []
    starts.reserveCapacity(payments.count)
    for push in payments {
      starts.append(text.count)
      let record = [push.merchant ?? "", push.title, push.shownCategory].joined(separator: "\u{1}").lowercased()
      text.append(contentsOf: record.utf8)
      text.append(0)
    }
    self.text = text
    self.starts = starts
    shops = Ledger.shops(payments)
    shopTexts = shops.map { $0.name.lowercased() + "\u{0}" + $0.key.lowercased() }
  }

  /// Shops whose name or key holds `query`, most spent first, and up to `limit` payments whose
  /// shop, title or category holds it (or whose amount is the number typed), newest first.
  public func search(_ query: String, limit: Int = 200) -> (shops: [Ledger.Shop], payments: [Push]) {
    let query = query.trimmingCharacters(in: .whitespaces).lowercased()
    guard !query.isEmpty else { return ([], []) }
    let number = Double(query.filter { !$0.isWhitespace }.replacingOccurrences(of: ",", with: "."))
    var found: [Int] = []
    var hits = textHits(query).makeIterator()
    var nextHit = hits.next()
    if let number {
      // Both kinds, merged in order: every payment is looked at once.
      for index in payments.indices where found.count < limit {
        if index == nextHit {
          found.append(index)
          nextHit = hits.next()
        } else if Self.costs(payments[index], number) {
          found.append(index)
        }
      }
    } else {
      while let hit = nextHit, found.count < limit {
        found.append(hit)
        nextHit = hits.next()
      }
    }
    let shops = zip(shops, shopTexts).filter { $0.1.contains(query) }.map(\.0)
    return (shops, found.map { payments[$0] })
  }

  /// The amount typed is what it cost: in its own currency to the tiyn, or in the base to half a unit.
  private static func costs(_ push: Push, _ number: Double) -> Bool {
    abs(number - abs(push.amount ?? .nan)) < 0.005 || abs(number - abs(push.value ?? .nan)) < 0.5
  }

  /// The payments whose record holds `query`, in order, each once; found lazily.
  private func textHits(_ query: String) -> AnySequence<Int> {
    let needle = Array(query.utf8)
    let text = text
    let starts = starts
    return AnySequence { () -> AnyIterator<Int> in
      var from = 0
      return AnyIterator {
        guard from < text.count else { return nil }
        let at: Int? = text.withUnsafeBytes { haystack in
          needle.withUnsafeBytes { word in
            guard let base = haystack.baseAddress, let found = memmem(base + from, text.count - from, word.baseAddress, word.count) else {
              return nil
            }
            return base.distance(to: UnsafeRawPointer(found))
          }
        }
        guard let at else {
          from = text.count
          return nil
        }
        // The record holding the hit: the last start at or before it.
        var low = 0
        var high = starts.count
        while low < high {
          let middle = (low + high) / 2
          if starts[middle] <= at { low = middle + 1 } else { high = middle }
        }
        let index = low - 1
        from = index + 1 < starts.count ? starts[index + 1] : text.count
        return index
      }
    }
  }
}
