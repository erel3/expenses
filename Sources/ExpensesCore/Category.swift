import Foundation

/// A category as parse.js `categories` lists it: in the owner's order, with its look when it has
/// one (an SF Symbol and a colour of the apps' palette) and the merchant rules that give it.
public struct ExpenseCategory: Codable, Hashable, Sendable, Identifiable {
  public var name: String
  public var symbol: String?
  public var color: String?
  /// The merchants every payment of which gets it ("WOLT").
  public var merchants: [String]?
  public var id: String { name }

  public init(name: String, symbol: String? = nil, color: String? = nil, merchants: [String]? = nil) {
    self.name = name
    self.symbol = symbol
    self.color = color
    self.merchants = merchants
  }

  /// A new user's list, before parse.js has said anything (tests, previews).
  public static let starters = [
    ExpenseCategory(name: "food", symbol: "fork.knife", color: "green"),
    ExpenseCategory(name: "transport", symbol: "car.fill", color: "blue"),
    ExpenseCategory(name: "subscriptions", symbol: "repeat", color: "purple"),
    ExpenseCategory(name: "other")
  ]
}
