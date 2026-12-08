import Foundation

/// One thing the statement merge did (parse.js `reparseLines` report): a notification or typed
/// entry folded into a statement row, a notification the statement did not list (dropped, or kept
/// at a statement's edge), a row a later statement replaced.
public struct MergeNote: Codable, Hashable, Sendable {
  public let event: String
  public let time: String?
  public let app: String?
  public let merchant: String?
  public let value: Double?
  /// The statement row it went into.
  public let row: String?

  public init(event: String, time: String?, app: String?, merchant: String?, value: Double?, row: String?) {
    self.event = event
    self.time = time
    self.app = app
    self.merchant = merchant
    self.value = value
    self.row = row
  }

  public enum Kind: CaseIterable, Sendable {
    case folded, typedFolded, dropped, keptAtEdge, replaced
  }

  public var kind: Kind {
    switch event {
    case "manual folded": .typedFolded
    case _ where event.hasPrefix("push folded"): .folded
    case _ where event.hasPrefix("push dropped"): .dropped
    case _ where event.hasPrefix("push kept"): .keptAtEdge
    default: .replaced
    }
  }

  /// "61 notifications matched, 1 typed entry matched, 0 dropped, 2 kept at the edges"
  public static func summary(_ notes: [MergeNote]) -> String {
    let count = { (kind: Kind) in notes.filter { $0.kind == kind }.count }
    let plural = { (n: Int, one: String, many: String) in "\(n) \(n == 1 ? one : many)" }
    var parts = [
      plural(count(.folded), "notification matched", "notifications matched"),
      plural(count(.typedFolded), "typed entry matched", "typed entries matched"),
      "\(count(.dropped)) dropped",
      "\(count(.keptAtEdge)) kept at the edges"
    ]
    if count(.replaced) > 0 { parts.append(plural(count(.replaced), "row replaced by a later statement", "rows replaced by a later statement")) }
    return parts.joined(separator: ", ")
  }
}
