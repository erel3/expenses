import Foundation

/// A change made in an app, appended to that install's edits-<device>-<id>.json and applied by the parser
/// on every read. Nothing captured is ever rewritten or deleted: hiding is the undoable "delete".
public enum Correction: Equatable, Sendable {
  /// This payment only, or every payment of its merchant (the parser: a payment's own wins).
  case category(id: String, value: String)
  /// `handSetToo`: also the shop's payments given a category one by one (`"all": true`).
  case merchantCategory(merchant: String, value: String, handSetToo: Bool = false)
  /// The payment's tenge, e.g. a foreign payment's final settlement.
  case amount(id: String, value: Double)
  case hide(id: String)
  case unhide(id: String)
  /// A notification no rule reads, looked at: nothing to do. Never touches money.
  case seen(id: String)
  case unseen(id: String)
  /// Gone from every list and total on every device; purged from its file after the undo time.
  case delete(id: String)
  case undelete(id: String)
  /// Transfers whose details hold `value` ("*0000", a card's end) go to the owner's own account.
  case own(value: String)
  /// The answer "not mine" (or an own account taken back): those transfers are spending.
  case notOwn(value: String)
  /// The owner's word on a merchant's charges (`Push.recurring`): a subscription or not.
  case subscription(merchant: String, yes: Bool)
  /// A category made, or given a look (symbol, colour).
  case categoryStyle(name: String, symbol: String?, color: String?)
  /// `name` becomes `to`; into an existing category, a merge. Only corrections made before it.
  case renameCategory(name: String, to: String)
  /// Gone: its payments fall back to their merchant's rule, or none.
  case deleteCategory(name: String)
  case orderCategories([String])
  /// A merchant rule ("every WOLT payment") taken away.
  case removeMerchantCategory(merchant: String)
  /// The currency totals are shown in ("USD"), on every device.
  case baseCurrency(String)

  /// One JSON line, in the shape `Edits` reads.
  public func line(at date: Date = .now) -> String {
    let formatter = ISO8601DateFormatter()
    formatter.timeZone = .current
    var fields = fields
    fields["time"] = formatter.string(from: date)
    let data = (try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys])) ?? Data()
    return String(bytes: data, encoding: .utf8) ?? ""
  }

  private var fields: [String: Any] {
    switch self {
    case .category(let id, let value): ["edit": "category", "id": id, "value": value]
    case .merchantCategory(let merchant, let value, let all):
      all ? ["edit": "category", "merchant": merchant, "value": value, "all": true] : ["edit": "category", "merchant": merchant, "value": value]
    case .amount(let id, let value): ["edit": "amount", "id": id, "value": value]
    case .hide(let id): ["edit": "hide", "id": id]
    case .unhide(let id): ["edit": "unhide", "id": id]
    case .seen(let id): ["edit": "seen", "id": id]
    case .unseen(let id): ["edit": "unseen", "id": id]
    case .delete(let id): ["edit": "delete", "id": id]
    case .undelete(let id): ["edit": "undelete", "id": id]
    case .own(let value): ["edit": "own", "value": value]
    case .notOwn(let value): ["edit": "not-own", "value": value]
    case .subscription(let merchant, let yes): ["edit": "subscription", "merchant": merchant, "value": yes ? "yes" : "no"]
    case .categoryStyle(let name, let symbol, let color):
      ["edit": "category-style", "name": name].merging([("symbol", symbol), ("color", color)].compactMap { key, value in value.map { (key, $0) } }) { $1 }
    case .renameCategory(let name, let to): ["edit": "category-rename", "name": name, "value": to]
    case .deleteCategory(let name): ["edit": "category-delete", "name": name]
    case .orderCategories(let names): ["edit": "category-order", "value": names]
    case .removeMerchantCategory(let merchant): ["edit": "category", "merchant": merchant, "value": NSNull()]
    case .baseCurrency(let code): ["edit": "base-currency", "value": code]
    }
  }

  /// Appends to this device's edits file through a coordinated write (iCloud sees one change).
  /// Only this app writes the file, so appending is safe.
  public func append(to file: URL, at date: Date = .now) throws {
    try ICloud.append(line(at: date), to: file)
  }
}
