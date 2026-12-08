import Foundation

/// The lines the app writes into its data file, in the shapes the parser reads: a bank notification
/// as Log Payment received it, a payment typed in by hand.
public enum Capture {
  /// What the notification automation hands Log Payment: its Dictionary `{app, title, subtitle,
  /// body}` as JSON text. Anything else (the notification itself turned into text, which loses the
  /// app's name) is kept whole as the body, so nothing captured is lost.
  public static func notificationLine(_ text: String, at date: Date = .now) -> String {
    var fields: [String: Any] = ["app": "", "title": "", "subtitle": "", "body": text]
    if let given = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] {
      for key in ["app", "title", "subtitle", "body"] {
        if let value = given[key] { fields[key] = "\(value)" }
      }
    }
    fields["time"] = time(date)
    return json(fields)
  }

  /// "2026-12-07T12:53:26+05:00": local time with its offset, as `JSTime.localIso` writes it.
  static func time(_ date: Date) -> String {
    let formatter = ISO8601DateFormatter()
    formatter.timeZone = .current
    return formatter.string(from: date)
  }

  static func json(_ fields: [String: Any]) -> String {
    // Strings only: serializing them cannot fail.
    let data = try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys, .withoutEscapingSlashes])
    return data.flatMap { String(bytes: $0, encoding: .utf8) } ?? "{}"
  }
}

/// A payment typed in (the form, Siri): one line the parser reads as typed, title = what, subtitle =
/// the category picked ("other" or empty: none), body = the amount in tenge.
public struct ManualEntry: Equatable, Sendable {
  public var what: String
  public var category: String?
  public var amount: Double
  public var date: Date

  public init(what: String, category: String?, amount: Double, date: Date = .now) {
    self.what = what
    self.category = category
    self.amount = amount
    self.date = date
  }

  public var line: String {
    Capture.json(["time": Capture.time(date), "app": "Manual", "title": what, "subtitle": category ?? "",
                  "body": amount.formatted(.number.grouping(.never).locale(Locale(identifier: "en_US_POSIX")))])
  }
}
