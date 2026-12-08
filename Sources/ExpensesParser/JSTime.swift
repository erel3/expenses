import Foundation

/// Date.parse and the dates parse.js prints, in milliseconds since 1970 (UTC).
enum JSTime {
  static let day: Double = 86_400_000

  /// Date.parse(text): the ISO forms JavaScript reads ("2026-11-20T16:19:56+05:00", "…Z", a date
  /// alone as UTC, a time without offset as local); nil for NaN.
  static func parse(_ text: String) -> Double? {
    let b = Array(text.utf8)
    var i = 0
    func digits(_ count: Int) -> Int? {
      guard i + count <= b.count else { return nil }
      var value = 0
      for byte in b[i..<i + count] {
        guard (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) else { return nil }
        value = value * 10 + Int(byte - UInt8(ascii: "0"))
      }
      i += count
      return value
    }
    func take(_ char: Unicode.Scalar) -> Bool {
      guard i < b.count, b[i] == UInt8(char.value) else { return false }
      i += 1
      return true
    }
    var year: Int
    if i < b.count, b[i] == UInt8(ascii: "+") || b[i] == UInt8(ascii: "-") {
      let negative = b[i] == UInt8(ascii: "-")
      i += 1
      guard let value = digits(6), !(negative && value == 0) else { return nil }
      year = negative ? -value : value
    } else {
      guard let value = digits(4) else { return nil }
      year = value
    }
    var month = 1
    var day = 1
    if take("-") {
      guard let value = digits(2), (1...12).contains(value) else { return nil }
      month = value
      if take("-") {
        guard let value = digits(2), (1...31).contains(value) else { return nil }
        day = value
      }
    }
    var ms = Double(daysFromCivil(year, month, 1) + day - 1) * Self.day
    guard i < b.count else { return ms }
    guard take("T") || take("t") || take(" ") else { return nil }
    guard let hour = digits(2), take(":"), let minute = digits(2), hour <= 24, minute <= 59 else { return nil }
    var second = 0
    var milli = 0
    if take(":") {
      guard let value = digits(2), value <= 59 else { return nil }
      second = value
      if take(".") || take(",") {
        let start = i
        while i < b.count, (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(b[i]) { i += 1 }
        guard i > start else { return nil }
        let fraction = String(decoding: b[start..<min(start + 3, i)], as: UTF8.self)
        milli = Int(fraction.padding(toLength: 3, withPad: "0", startingAt: 0)) ?? 0
      }
    }
    if hour == 24, minute != 0 || second != 0 || milli != 0 { return nil }
    ms += Double(((hour * 60 + minute) * 60 + second) * 1000 + milli)
    if i == b.count {
      // No offset: local time.
      let guess = Date(timeIntervalSince1970: ms / 1000)
      let offset = Double(TimeZone.current.secondsFromGMT(for: guess)) * 1000
      return ms - offset
    }
    if take("Z") || take("z") { return i == b.count ? ms : nil }
    guard i < b.count, b[i] == UInt8(ascii: "+") || b[i] == UInt8(ascii: "-") else { return nil }
    let sign: Double = b[i] == UInt8(ascii: "-") ? -1 : 1
    i += 1
    guard let offsetHours = digits(2) else { return nil }
    _ = take(":")
    guard let offsetMinutes = digits(2), i == b.count else { return nil }
    return ms - sign * Double(offsetHours * 60 + offsetMinutes) * 60_000
  }

  /// Date.parse(text) || 0
  static func at(_ text: String) -> Double { parse(text) ?? 0 }

  static func at(_ value: JSON?) -> Double {
    guard let value, value != .null else { return 0 }
    return parse(value.text) ?? 0
  }

  /// Days since 1970-01-01 of a civil date (any day of the month counts on: 31 February is
  /// 3 March, as in JavaScript).
  static func daysFromCivil(_ year: Int, _ month: Int, _ day: Int) -> Int {
    let y = month <= 2 ? year - 1 : year
    let era = (y >= 0 ? y : y - 399) / 400
    let yoe = y - era * 400
    let mp = (month + 9) % 12
    let doy = (153 * mp + 2) / 5 + day - 1
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
    return era * 146_097 + doe - 719_468
  }

  static func civil(_ days: Int) -> (year: Int, month: Int, day: Int) {
    let z = days + 719_468
    let era = (z >= 0 ? z : z - 146_096) / 146_097
    let doe = z - era * 146_097
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
    let mp = (5 * doy + 2) / 153
    let day = doy - (153 * mp + 2) / 5 + 1
    let month = mp < 10 ? mp + 3 : mp - 9
    return (yoe + era * 400 + (month <= 2 ? 1 : 0), month, day)
  }

  private static func pad(_ value: Int, _ width: Int = 2) -> String {
    let text = String(abs(value))
    return (value < 0 ? "-" : "") + String(repeating: "0", count: max(0, width - text.count)) + text
  }

  static func dayText(_ days: Int) -> String {
    let (year, month, day) = civil(days)
    return "\(pad(year, 4))-\(pad(month))-\(pad(day))"
  }

  /// new Date(ms).toISOString()
  static func isoString(_ ms: Double) -> String {
    let days = Int((ms / Self.day).rounded(.down))
    let rest = Int(ms - Double(days) * Self.day)
    return "\(dayText(days))T\(pad(rest / 3_600_000)):\(pad(rest / 60000 % 60)):\(pad(rest / 1000 % 60)).\(pad(rest % 1000, 3))Z"
  }

  /// parse.js localIso: local time with its offset, 2026-11-19T19:23:05+05:00.
  static func localIso(_ date: Date) -> String {
    let offset = TimeZone.current.secondsFromGMT(for: date)
    let local = Int((date.timeIntervalSince1970).rounded(.down)) + offset
    let days = Int((Double(local) / 86400).rounded(.down))
    let rest = local - days * 86400
    let sign = offset < 0 ? "-" : "+"
    return "\(dayText(days))T\(pad(rest / 3600)):\(pad(rest / 60 % 60)):\(pad(rest % 60))\(sign)\(pad(abs(offset) / 3600)):\(pad(abs(offset) / 60 % 60))"
  }

  /// "2026-11-23" as days since 1970; nil when it is no such day (JavaScript throws there).
  static func days(_ day: String) -> Int? {
    let parts = day.split(separator: "-", omittingEmptySubsequences: false)
    guard day.utf8.count == 10, parts.count == 3, let year = Int(parts[0]), let month = Int(parts[1]), let date = Int(parts[2]),
          (1...12).contains(month), (1...31).contains(date) else { return nil }
    return daysFromCivil(year, month, 1) + date - 1
  }

  /// parse.js shiftDay: "2026-11-23" moved by `count` days.
  static func shiftDay(_ day: String, _ count: Int) -> String {
    guard let days = days(day) else { return "Invalid Date" }
    return dayText(days + count)
  }

  /// parse.js shiftMonth: "2026-01-31" moved by `count` months, the day kept or the month's last.
  static func shiftMonth(_ day: String, _ count: Int) -> String {
    let parts = day.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3 else { return "Invalid Date" }
    let total = parts[0] * 12 + (parts[1] - 1) + count
    let year = Int((Double(total) / 12).rounded(.down))
    let month = total - year * 12 + 1
    let first = daysFromCivil(year, month, 1)
    let last = daysFromCivil(month == 12 ? year + 1 : year, month == 12 ? 1 : month + 1, 1) - first
    return dayText(first + min(parts[2], last) - 1)
  }
}
