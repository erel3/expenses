import ExpensesCore
import Foundation
#if canImport(UserNotifications)
import UserNotifications
#endif

/// What the subscriptions changed since the app last looked: a new one found, a price changed, an
/// expected charge missing. Pure, so tests feed it lists; `SubscriptionNotifier` posts the result.
public enum SubscriptionAlerts {
  /// What was known of a subscription the last time: its latest price, and the expected day a
  /// missing charge was already told about (once per expected day).
  public struct Seen: Codable, Equatable, Sendable {
    public var value: Double?
    public var missingTold: String?
    /// The price before a change already told: the change is told once, not again each time the
    /// price in tenge moves with a rate (a dollar subscription) or the base currency changes.
    public var was: Double?

    public init(value: Double?, missingTold: String? = nil, was: Double? = nil) {
      self.value = value
      self.missingTold = missingTold
      self.was = was
    }
  }

  public struct Alert: Equatable, Sendable {
    /// The notification's id: "new:", "price:", "missing:" or "renew:" + the subscription's key.
    /// The same id again replaces the one before instead of piling up.
    public var id: String
    public var title: String
    public var body: String
  }

  /// A day-before reminder still ahead.
  public struct Reminder: Equatable, Sendable {
    public var alert: Alert
    public var at: DateComponents
  }

  /// Ids that speak of one charge: the reminder before it and the alert when it is late.
  static let chargeKinds = ["renew:", "missing:"]

  /// A charge this many days past its expected day counts as missing (`stopped` comes at 7).
  public static let missingAfter = 3

  /// The alerts, and what to remember for next time. `seen` nil: the first run, which only
  /// remembers, so turning notifications on never floods.
  public static func events(_ subscriptions: [Subscription], seen: [String: Seen]?, today: String)
    -> (alerts: [Alert], seen: [String: Seen]) {
    // Kept for the ones not found this time too: one that drops out for a read (a late bill) and
    // comes back is no new subscription.
    var now = seen ?? [:]
    var alerts: [Alert] = []
    for sub in subscriptions {
      let before = seen?[sub.key]
      var record = Seen(value: sub.value, missingTold: before?.missingTold, was: sub.previous == nil ? nil : before?.was)
      let name = sub.merchant ?? sub.key
      if seen != nil, !sub.isStopped {
        // A subscription the owner just marked one is no news to them.
        if before == nil, sub.confirmed != true {
          alerts.append(Alert(id: "new:" + sub.key, title: "New subscription: \(name)",
                              body: "\(price(sub)) \(sub.cadence), next \(day(sub.next))"))
        } else if let was = sub.previous, sub.varies != true, before?.was == nil, let old = before?.value, let value = sub.value,
                  old != value {
          // ponytail: a second change while the first is still shown (3 bills) is not told.
          alerts.append(Alert(id: "price:" + sub.key, title: "\(name) changed its price",
                              body: "Now \(Money.text(value)), was \(Money.text(was))"))
          record.was = was
        }
        if shift(sub.next, by: missingAfter) < today, before?.missingTold != sub.next {
          alerts.append(Alert(id: "missing:" + sub.key, title: "\(name): no charge yet",
                              body: "Expected \(day(sub.next))."))
          record.missingTold = sub.next
        }
      }
      now[sub.key] = record
    }
    return (alerts, now)
  }

  /// The day-before reminder's text: "Spotify 2 250 ₸ tomorrow".
  public static func reminder(_ sub: Subscription) -> Alert {
    Alert(id: "renew:" + sub.key, title: "\(sub.merchant ?? sub.key) tomorrow", body: "\(price(sub)), \(sub.cadence)")
  }

  /// When the reminder fires: 10:00 the day before the expected charge.
  public static func reminderDate(_ sub: Subscription, calendar: Calendar = .current) -> DateComponents? {
    guard let next = sub.nextDate(calendar: calendar),
          let before = calendar.date(byAdding: .day, value: -1, to: next) else { return nil }
    var parts = calendar.dateComponents([.year, .month, .day], from: before)
    parts.hour = 10
    return parts
  }

  /// Every reminder still ahead, by id: the whole set is rebuilt on each read, so a charge that
  /// came early (its next one moved on), a changed price, a subscription marked "not one" or
  /// stopped all correct themselves.
  /// Below iOS's 64 pending notifications, room left for alerts.
  static let maxReminders = 60

  public static func reminders(_ subscriptions: [Subscription], now: Date, calendar: Calendar = .current) -> [String: Reminder] {
    var soon: [(fires: Date, reminder: Reminder)] = []
    for sub in subscriptions where !sub.isStopped {
      guard let at = reminderDate(sub, calendar: calendar), let fires = calendar.date(from: at), fires > now else { continue }
      soon.append((fires, Reminder(alert: reminder(sub), at: at)))
    }
    // iOS keeps 64 pending notifications and drops the rest: the soonest ones (each read makes
    // the set again, so the later ones come in as these fire).
    let kept = soon.sorted { $0.fires < $1.fires }.prefix(maxReminders)
    return Dictionary(kept.map { ($0.reminder.alert.id, $0.reminder) }) { first, _ in first }
  }

  /// Shown notifications about a charge that is settled: its subscription's next reminder is
  /// already ahead (the charge came, early or late), or the subscription is gone or stopped. A
  /// "Spotify tomorrow" left in Notification Center after Spotify charged goes.
  public static func outdated(delivered: [String], _ subscriptions: [Subscription], now: Date,
                              calendar: Calendar = .current) -> [String] {
    let ahead = reminders(subscriptions, now: now, calendar: calendar)
    let live = Set(subscriptions.filter { !$0.isStopped }.map(\.key))
    return delivered.filter { id in
      guard let kind = chargeKinds.first(where: { id.hasPrefix($0) }) else { return false }
      let key = String(id.dropFirst(kind.count))
      return !live.contains(key) || ahead["renew:" + key] != nil
    }
  }

  static func price(_ sub: Subscription) -> String {
    (sub.varies == true ? "about " : "") + Money.text(sub.value ?? 0)
  }

  /// "2026-12-15" as "15 Dec".
  static func day(_ iso: String) -> String {
    let parts = iso.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3, (1...12).contains(parts[1]) else { return iso }
    var calendar = Calendar(identifier: .gregorian)
    calendar.locale = Locale(identifier: "en_US_POSIX")  // the app speaks English: "Dec", never "M12"
    return "\(parts[2]) \(calendar.shortMonthSymbols[parts[1] - 1])"
  }

  static func shift(_ iso: String, by days: Int) -> String {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    let parts = iso.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3, let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])),
          let moved = calendar.date(byAdding: .day, value: days, to: date) else { return iso }
    let out = calendar.dateComponents([.year, .month, .day], from: moved)
    return String(format: "%04d-%02d-%02d", out.year!, out.month!, out.day!)
  }

  /// Today as the parser writes days ("2026-12-07"), in the device's zone.
  public static func today(_ now: Date = .now, calendar: Calendar = .current) -> String {
    let parts = calendar.dateComponents([.year, .month, .day], from: now)
    return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
  }
}

extension Subscription {
  /// "monthly", "every 2 months", "yearly", "every 45 days".
  public var cadence: String {
    switch interval {
    case 25...36: "monthly"
    case 55...70: "every 2 months"
    case 80...100: "every 3 months"
    case 170...200: "every 6 months"
    case 330...400: "yearly"
    default: "every \(interval) days"
    }
  }
}

#if canImport(UserNotifications)
/// Posts what `SubscriptionAlerts` finds and keeps one day-before reminder per live subscription.
/// Off unless the owner turns it on (`enabled`); each device decides for itself.
@MainActor
public enum SubscriptionNotifier {
  static let enabledKey = "notifySubscriptions"
  static let seenKey = "subscriptionsSeen"
  static let reminderPrefix = "renew:"

  /// Per device: the iPhone starts on, the Mac (a background app) off.
  public static var enabled: Bool {
    get {
      #if os(iOS)
      UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
      #else
      UserDefaults.standard.bool(forKey: enabledKey)
      #endif
    }
    set {
      UserDefaults.standard.set(newValue, forKey: enabledKey)
      if !newValue { UserDefaults.standard.removeObject(forKey: seenKey) }
      Task { await update(latest) }  // queued: on, or off (clears), after any update in flight
    }
  }

  /// The list the last read found: what turning notifications on schedules at once.
  private static var latest: [Subscription] = []
  private static let presenter = Presenter()
  /// A tapped notification's subscription key, until the window asks for it (a tap may launch
  /// the app before any window is there).
  private static var tapped: String?
  /// Set by the Mac app: brings its window up (it may be closed when a notification is tapped).
  public static var bringForward: (() -> Void)?
  /// Set by the window: opens a subscription's payments.
  public static var open: ((String) -> Void)? {
    didSet { if let open, let key = tapped { tapped = nil; open(key) } }
  }

  /// Takes taps on the notifications from launch on (a tap that launched the app comes before
  /// any read); the apps call it at start.
  public static func listen() {
    UNUserNotificationCenter.current().delegate = presenter
  }

  /// "price:<key>" and the like: the subscription a notification is about.
  static func opened(_ identifier: String) {
    guard let colon = identifier.firstIndex(of: ":") else { return }
    let key = String(identifier[identifier.index(after: colon)...])
    bringForward?()
    if let open { open(key) } else { tapped = key }
  }
  /// Updates run one after another: reads overlap (file change, timer, wake, Log Payment),
  /// and two at once would both post the same alert or leave an older list's reminders behind.
  private static var queue: Task<Void, Never>?

  /// Run after every read. Asks for permission the first time; no permission, nothing happens.
  public static func update(_ subscriptions: [Subscription], now: Date = .now) async {
    latest = subscriptions
    let previous = queue
    let task = Task {
      await previous?.value
      await run(subscriptions, now: now)
    }
    queue = task
    await task.value
  }

  private static func run(_ subscriptions: [Subscription], now: Date) async {
    guard enabled else { return await clearReminders() }
    let center = UNUserNotificationCenter.current()
    center.delegate = presenter
    guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
    let seen = UserDefaults.standard.data(forKey: seenKey)
      .flatMap { try? JSONDecoder().decode([String: SubscriptionAlerts.Seen].self, from: $0) }
    let result = SubscriptionAlerts.events(subscriptions, seen: seen, today: SubscriptionAlerts.today(now))
    // Nothing found yet stays a first run: a new user's first import of years of statements
    // remembers what it finds instead of announcing every one as new.
    if seen != nil || !subscriptions.isEmpty {
      UserDefaults.standard.set(try? JSONEncoder().encode(result.seen), forKey: seenKey)
    }
    let delivered = await center.deliveredNotifications().map(\.request.identifier)
    center.removeDeliveredNotifications(withIdentifiers: SubscriptionAlerts.outdated(delivered: delivered, subscriptions, now: now))
    for alert in result.alerts {
      try? await center.add(request(alert, at: nil))
    }
    // Pending reminders no longer wanted go; the rest are added again, which replaces each one by
    // its id (new price, new day) without a moment with none.
    let reminders = SubscriptionAlerts.reminders(subscriptions, now: now)
    let pending = await center.pendingNotificationRequests().map(\.identifier)
    center.removePendingNotificationRequests(withIdentifiers: pending.filter { $0.hasPrefix(reminderPrefix) && reminders[$0] == nil })
    for reminder in reminders.values {
      try? await center.add(request(reminder.alert, at: reminder.at))
    }
  }

  private static func request(_ alert: SubscriptionAlerts.Alert, at date: DateComponents?) -> UNNotificationRequest {
    let content = UNMutableNotificationContent()
    content.title = alert.title
    content.body = alert.body
    content.sound = .default
    return UNNotificationRequest(identifier: alert.id, content: content,
                                 trigger: date.map { UNCalendarNotificationTrigger(dateMatching: $0, repeats: false) })
  }

  private static func clearReminders() async {
    let center = UNUserNotificationCenter.current()
    let ids = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(reminderPrefix) }
    center.removePendingNotificationRequests(withIdentifiers: ids)
  }

  /// Shows a notification also while the app is in front (the window open): by default the
  /// system drops it then.
  private final class Presenter: NSObject, UNUserNotificationCenterDelegate, Sendable {
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification)
      async -> UNNotificationPresentationOptions { [.banner, .sound] }

    /// A tap opens the subscription it is about.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
      let identifier = response.notification.request.identifier
      await MainActor.run { SubscriptionNotifier.opened(identifier) }
    }
  }
}
#endif
