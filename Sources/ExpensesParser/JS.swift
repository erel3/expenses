import Foundation

// What parse.js got from JavaScript itself, made explicit: JSON.parse, String(), truthiness,
// Number(), Math.round, Date.parse, string comparison by UTF-16 code units, regular expressions with
// JS meanings of \d, \s, $ and ".". Every id and every amount must come out as parse.js gave it,
// so these follow the language, not Swift's or ICU's defaults.

/// A value as JSON.parse gives it: what a line of the data files holds.
public enum JSON: Hashable, Sendable {
  case null
  case bool(Bool)
  case number(Double)
  case string(String)
  case array([JSON])
  case object([String: JSON])

  public subscript(key: String) -> JSON? {
    if case .object(let fields) = self { return fields[key] }
    return nil
  }

  public var string: String? {
    if case .string(let value) = self { return value }
    return nil
  }

  public var number: Double? {
    if case .number(let value) = self { return value }
    return nil
  }

  public var object: [String: JSON]? {
    if case .object(let fields) = self { return fields }
    return nil
  }

  public var array: [JSON]? {
    if case .array(let items) = self { return items }
    return nil
  }

  /// JavaScript truthiness.
  var truthy: Bool {
    switch self {
    case .null: false
    case .bool(let value): value
    case .number(let value): value != 0 && !value.isNaN
    case .string(let value): !value.isEmpty
    case .array, .object: true
    }
  }

  /// String(value).
  var text: String {
    switch self {
    case .null: "null"
    case .bool(let value): value ? "true" : "false"
    case .number(let value): JS.string(value)
    case .string(let value): value
    case .array(let items): items.map { $0 == .null ? "" : $0.text }.joined(separator: ",")
    case .object: "[object Object]"
    }
  }

  /// Number(value).
  var numeric: Double {
    switch self {
    case .null: 0
    case .bool(let value): value ? 1 : 0
    case .number(let value): value
    case .string(let value): JS.number(value)
    case .array(let items): items.isEmpty ? 0 : items.count == 1 ? JS.number(items[0] == .null ? "" : items[0].text) : .nan
    case .object: .nan
    }
  }
}

extension JSON {
  /// JSON.stringify, keys sorted (one line of a file, the same bytes every time).
  public var serialized: String {
    var out = ""
    write(to: &out)
    return out
  }

  private func write(to out: inout String) {
    switch self {
    case .null: out += "null"
    case .bool(let value): out += value ? "true" : "false"
    case .number(let value): out += value.isFinite ? JS.string(value) : "null"
    case .string(let value): JSON.quote(value, to: &out)
    case .array(let items):
      out += "["
      for (index, item) in items.enumerated() {
        if index > 0 { out += "," }
        item.write(to: &out)
      }
      out += "]"
    case .object(let fields):
      out += "{"
      for (index, key) in JS.sorted(Array(fields.keys)).enumerated() {
        if index > 0 { out += "," }
        JSON.quote(key, to: &out)
        out += ":"
        fields[key]!.write(to: &out)
      }
      out += "}"
    }
  }

  private static func quote(_ text: String, to out: inout String) {
    out += "\""
    for scalar in text.unicodeScalars {
      switch scalar {
      case "\"": out += "\\\""
      case "\\": out += "\\\\"
      case "\n": out += "\\n"
      case "\r": out += "\\r"
      case "\t": out += "\\t"
      case "\u{08}": out += "\\b"
      case "\u{0C}": out += "\\f"
      case _ where scalar.value < 0x20: out += String(format: "\\u%04x", scalar.value)
      default: out.unicodeScalars.append(scalar)
      }
    }
    out += "\""
  }
}

extension Optional where Wrapped == JSON {
  /// String(value ?? '')
  var orEmpty: String {
    switch self {
    case .none, .some(.null): ""
    case .some(let value): value.text
    }
  }

  /// String(value || '')
  var orFalsy: String {
    if let value = self, value.truthy { return value.text }
    return ""
  }

  /// `${value}`: "undefined" when missing.
  var template: String { self?.text ?? "undefined" }

  var truthy: Bool { self?.truthy ?? false }

  /// Number(value): NaN when missing.
  var numeric: Double { self?.numeric ?? .nan }
}

extension JSON {
  /// JSON.parse: nil when the text is not exactly one JSON value.
  public static func parse(_ text: some StringProtocol) -> JSON? {
    var reader = JSONReader(bytes: Array(text.utf8))
    guard let value = reader.value(depth: 0) else { return nil }
    reader.skipSpace()
    return reader.index == reader.bytes.count ? value : nil
  }
}

private struct JSONReader {
  let bytes: [UInt8]
  var index = 0

  init(bytes: [UInt8]) { self.bytes = bytes }

  mutating func skipSpace() {
    while index < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[index]) { index += 1 }
  }

  mutating func value(depth: Int) -> JSON? {
    skipSpace()
    guard index < bytes.count, depth < 512 else { return nil }
    switch bytes[index] {
    case UInt8(ascii: "{"): return object(depth: depth)
    case UInt8(ascii: "["): return array(depth: depth)
    case UInt8(ascii: "\""): return string().map(JSON.string)
    case UInt8(ascii: "t"): return literal("true", .bool(true))
    case UInt8(ascii: "f"): return literal("false", .bool(false))
    case UInt8(ascii: "n"): return literal("null", .null)
    case UInt8(ascii: "-"), UInt8(ascii: "0")...UInt8(ascii: "9"): return number()
    default: return nil
    }
  }

  private mutating func literal(_ word: String, _ value: JSON) -> JSON? {
    let word = Array(word.utf8)
    guard index + word.count <= bytes.count, Array(bytes[index..<index + word.count]) == word else { return nil }
    index += word.count
    return value
  }

  private mutating func object(depth: Int) -> JSON? {
    index += 1
    var fields: [String: JSON] = [:]
    skipSpace()
    if index < bytes.count, bytes[index] == UInt8(ascii: "}") {
      index += 1
      return .object(fields)
    }
    while true {
      skipSpace()
      guard index < bytes.count, bytes[index] == UInt8(ascii: "\""), let key = string() else { return nil }
      skipSpace()
      guard index < bytes.count, bytes[index] == UInt8(ascii: ":") else { return nil }
      index += 1
      guard let value = value(depth: depth + 1) else { return nil }
      fields[key] = value
      skipSpace()
      guard index < bytes.count else { return nil }
      if bytes[index] == UInt8(ascii: ",") {
        index += 1
      } else if bytes[index] == UInt8(ascii: "}") {
        index += 1
        return .object(fields)
      } else {
        return nil
      }
    }
  }

  private mutating func array(depth: Int) -> JSON? {
    index += 1
    var items: [JSON] = []
    skipSpace()
    if index < bytes.count, bytes[index] == UInt8(ascii: "]") {
      index += 1
      return .array(items)
    }
    while true {
      guard let value = value(depth: depth + 1) else { return nil }
      items.append(value)
      skipSpace()
      guard index < bytes.count else { return nil }
      if bytes[index] == UInt8(ascii: ",") {
        index += 1
      } else if bytes[index] == UInt8(ascii: "]") {
        index += 1
        return .array(items)
      } else {
        return nil
      }
    }
  }

  private mutating func string() -> String? {
    index += 1
    let start = index
    while index < bytes.count, bytes[index] != UInt8(ascii: "\""), bytes[index] != UInt8(ascii: "\\"), bytes[index] >= 0x20 {
      index += 1
    }
    guard index < bytes.count else { return nil }
    if bytes[index] == UInt8(ascii: "\"") {
      index += 1
      return String(decoding: bytes[start..<index - 1], as: UTF8.self)
    }
    var out = Array(bytes[start..<index])
    while index < bytes.count {
      let byte = bytes[index]
      if byte == UInt8(ascii: "\"") {
        index += 1
        return String(decoding: out, as: UTF8.self)
      }
      if byte < 0x20 { return nil }
      if byte != UInt8(ascii: "\\") {
        out.append(byte)
        index += 1
        continue
      }
      guard index + 1 < bytes.count else { return nil }
      let escaped = bytes[index + 1]
      index += 2
      switch escaped {
      case UInt8(ascii: "\""), UInt8(ascii: "\\"), UInt8(ascii: "/"): out.append(escaped)
      case UInt8(ascii: "b"): out.append(0x08)
      case UInt8(ascii: "f"): out.append(0x0C)
      case UInt8(ascii: "n"): out.append(0x0A)
      case UInt8(ascii: "r"): out.append(0x0D)
      case UInt8(ascii: "t"): out.append(0x09)
      case UInt8(ascii: "u"):
        guard let unit = hex4() else { return nil }
        var scalar = Unicode.Scalar(unit)
        if (0xD800...0xDBFF).contains(unit), index + 1 < bytes.count, bytes[index] == UInt8(ascii: "\\"),
           bytes[index + 1] == UInt8(ascii: "u") {
          let save = index
          index += 2
          if let low = hex4(), (0xDC00...0xDFFF).contains(low) {
            scalar = Unicode.Scalar(0x10000 + ((UInt32(unit) - 0xD800) << 10) + (UInt32(low) - 0xDC00))
          } else {
            index = save
          }
        }
        // A lone surrogate (JavaScript keeps it, Swift cannot): the replacement character.
        out.append(contentsOf: Array(String(Character(scalar ?? "\u{FFFD}")).utf8))
      default: return nil
      }
    }
    return nil
  }

  private mutating func hex4() -> UInt16? {
    guard index + 4 <= bytes.count, let value = UInt16(String(decoding: bytes[index..<index + 4], as: UTF8.self), radix: 16) else {
      return nil
    }
    index += 4
    return value
  }

  private mutating func number() -> JSON? {
    let start = index
    if bytes[index] == UInt8(ascii: "-") { index += 1 }
    guard index < bytes.count else { return nil }
    if bytes[index] == UInt8(ascii: "0") {
      index += 1
    } else if (UInt8(ascii: "1")...UInt8(ascii: "9")).contains(bytes[index]) {
      skipDigits()
    } else {
      return nil
    }
    if index < bytes.count, bytes[index] == UInt8(ascii: ".") {
      index += 1
      guard skipDigits() else { return nil }
    }
    if index < bytes.count, bytes[index] == UInt8(ascii: "e") || bytes[index] == UInt8(ascii: "E") {
      index += 1
      if index < bytes.count, bytes[index] == UInt8(ascii: "+") || bytes[index] == UInt8(ascii: "-") { index += 1 }
      guard skipDigits() else { return nil }
    }
    return Double(String(decoding: bytes[start..<index], as: UTF8.self)).map(JSON.number)
  }

  @discardableResult
  private mutating func skipDigits() -> Bool {
    let start = index
    while index < bytes.count, (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(bytes[index]) { index += 1 }
    return index > start
  }
}

enum JS {
  /// JavaScript's whitespace: what \s, trim() and Number() skip.
  static func isSpace(_ unit: UInt16) -> Bool {
    switch unit {
    case 0x09...0x0D, 0x20, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000, 0xFEFF: true
    default: false
    }
  }

  // Spaces are single UTF-16 units, so cutting next to one never splits a character's scalars.
  static func trim(_ text: String) -> String {
    let units = text.utf16
    var start = units.startIndex
    var end = units.endIndex
    while start < end, isSpace(units[start]) { start = units.index(after: start) }
    while end > start {
      let before = units.index(before: end)
      if !isSpace(units[before]) { break }
      end = before
    }
    return start == units.startIndex && end == units.endIndex ? text : String(text[start..<end])
  }

  static func trimStart(_ text: String) -> String {
    let units = text.utf16
    var start = units.startIndex
    while start < units.endIndex, isSpace(units[start]) { start = units.index(after: start) }
    return start == units.startIndex ? text : String(text[start...])
  }

  static func string(_ units: some Collection<UInt16>) -> String {
    String(decoding: units, as: UTF16.self)
  }

  /// text.length
  static func length(_ text: String) -> Int { text.utf16.count }

  /// text.slice(from, to), in UTF-16 code units.
  static func slice(_ text: String, _ from: Int, _ to: Int? = nil) -> String {
    let units = Array(text.utf16)
    let count = units.count
    let clamp = { (value: Int) in value < 0 ? max(count + value, 0) : min(value, count) }
    let start = clamp(from)
    let end = clamp(to ?? count)
    return start >= end ? "" : string(units[start..<end])
  }

  static func startsWith(_ text: String, _ prefix: String) -> Bool {
    text.utf16.starts(with: prefix.utf16)
  }

  static func endsWith(_ text: String, _ suffix: String) -> Bool {
    text.utf16.reversed().starts(with: suffix.utf16.reversed())
  }

  static func includes(_ text: String, _ part: String) -> Bool {
    part.isEmpty || text.range(of: part, options: .literal) != nil
  }

  /// a < b as JavaScript compares strings: by UTF-16 code units.
  static func less(_ lhs: String, _ rhs: String) -> Bool {
    lhs.utf16.lexicographicallyPrecedes(rhs.utf16)
  }

  /// text.split(/\r?\n/)
  static func lines(_ text: String) -> [String] {
    split(text).map { line in
      line.utf8.last == 0x0D ? String(line[..<line.utf8.index(before: line.utf8.endIndex)]) : String(line)
    }
  }

  /// text.split('\n'): by the newline itself, so "\r\n" leaves its "\r" (Swift's Character
  /// split keeps "\r\n" whole).
  static func split(_ text: String) -> [Substring] {
    var out: [Substring] = []
    var start = text.utf8.startIndex
    var index = start
    while index < text.utf8.endIndex {
      if text.utf8[index] == 0x0A {
        out.append(text[start..<index])
        start = text.utf8.index(after: index)
      }
      index = text.utf8.index(after: index)
    }
    out.append(text[start...])
    return out
  }

  /// text.split(separator) for a plain string separator.
  static func split(_ text: String, _ separator: String) -> [String] {
    text.components(separatedBy: separator)
  }

  /// Number(text) for a string.
  static func number(_ text: String) -> Double {
    let trimmed = trim(text)
    if trimmed.isEmpty { return 0 }
    switch trimmed {
    case "Infinity", "+Infinity": return .infinity
    case "-Infinity": return -.infinity
    default: break
    }
    let bytes = Array(trimmed.utf8)
    if bytes.count > 2, bytes[0] == UInt8(ascii: "0") {
      let radix: Int? = switch bytes[1] {
      case UInt8(ascii: "x"), UInt8(ascii: "X"): 16
      case UInt8(ascii: "o"), UInt8(ascii: "O"): 8
      case UInt8(ascii: "b"), UInt8(ascii: "B"): 2
      default: nil
      }
      if let radix {
        guard let value = UInt64(String(decoding: bytes[2...], as: UTF8.self), radix: radix) else { return .nan }
        return Double(value)
      }
    }
    // A decimal literal: [+-] digits [. digits] [e [+-] digits], one digit at least.
    var index = 0
    if index < bytes.count, bytes[index] == UInt8(ascii: "+") || bytes[index] == UInt8(ascii: "-") { index += 1 }
    var digits = 0
    while index < bytes.count, (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(bytes[index]) {
      index += 1
      digits += 1
    }
    if index < bytes.count, bytes[index] == UInt8(ascii: ".") {
      index += 1
      while index < bytes.count, (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(bytes[index]) {
        index += 1
        digits += 1
      }
    }
    guard digits > 0 else { return .nan }
    if index < bytes.count, bytes[index] == UInt8(ascii: "e") || bytes[index] == UInt8(ascii: "E") {
      index += 1
      if index < bytes.count, bytes[index] == UInt8(ascii: "+") || bytes[index] == UInt8(ascii: "-") { index += 1 }
      let start = index
      while index < bytes.count, (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(bytes[index]) { index += 1 }
      guard index > start else { return .nan }
    }
    guard index == bytes.count else { return .nan }
    // Swift reads "5." and ".5" too, as JavaScript does.
    return Double(trimmed) ?? Double(trimmed.replacingOccurrences(of: ".e", with: "e").replacingOccurrences(of: ".E", with: "E")) ?? .nan
  }

  /// String(number), as JavaScript prints it.
  static func string(_ value: Double) -> String {
    if value.isNaN { return "NaN" }
    if value.isInfinite { return value < 0 ? "-Infinity" : "Infinity" }
    if value == 0 { return "0" }
    if value == value.rounded(.towardZero), abs(value) < 1e21 { return String(format: "%.0f", value) }
    var text = "\(value)"
    // Swift writes 1e-05 and 1.5e+20 where JavaScript writes 0.00001 and 1e-7.
    if let e = text.firstIndex(of: "e"), let exponent = Int(text[text.index(after: e)...]) {
      let mantissa = String(text[..<e])
      if exponent >= -6, exponent < 0 {
        let negative = mantissa.hasPrefix("-")
        let digits = mantissa.replacingOccurrences(of: "-", with: "").replacingOccurrences(of: ".", with: "")
        text = (negative ? "-" : "") + "0." + String(repeating: "0", count: -exponent - 1) + digits
      } else {
        text = mantissa + "e" + (exponent > 0 ? "+" : "-") + String(abs(exponent))
      }
    }
    return text
  }

  /// Math.round: halves up, exactly.
  static func round(_ value: Double) -> Double {
    guard value.isFinite else { return value }
    let floor = value.rounded(.down)
    return value - floor >= 0.5 ? floor + 1 : floor
  }

  /// Math.round(value * 100) / 100
  static func round2(_ value: Double) -> Double { round(value * 100) / 100 }

  /// Math.sign
  static func sign(_ value: Double) -> Double {
    value.isNaN ? .nan : value > 0 ? 1 : value < 0 ? -1 : value
  }

  /// value.toFixed(2)
  static func fixed2(_ value: Double) -> String { String(format: "%.2f", value) }

  /// array.sort(compare): stable, the comparator's sign decides.
  static func sorted<T>(_ items: [T], _ compare: (T, T) -> Double) -> [T] {
    items.enumerated().sorted { lhs, rhs in
      let order = compare(lhs.element, rhs.element)
      if order < 0 { return true }
      if order > 0 { return false }
      return lhs.offset < rhs.offset
    }.map(\.element)
  }

  /// array.sort((a, b) => key(a) - key(b)) for finite keys: each key computed once.
  static func sorted<T>(_ items: [T], by key: (T) -> Double) -> [T] {
    let keys = items.map(key)
    return items.indices.sorted { keys[$0] < keys[$1] || (keys[$0] == keys[$1] && $0 < $1) }.map { items[$0] }
  }

  /// strings.sort(): by UTF-16 code units.
  static func sorted(_ strings: [String]) -> [String] {
    sorted(strings) { less($0, $1) ? -1 : less($1, $0) ? 1 : 0 }
  }

  /// A regular expression's special characters escaped (parse.js `escape`).
  static func escape(_ text: String) -> String {
    var out = ""
    for char in text.unicodeScalars {
      if ".*+?^${}()|[]\\".unicodeScalars.contains(char) { out += "\\" }
      out.unicodeScalars.append(char)
    }
    return out
  }
}

/// A Map, iterated in the order keys were first set (deleting and setting again moves a key last).
struct OrderedMap<Key: Hashable, Value> {
  private(set) var keys: [Key] = []
  private(set) var values: [Key: Value] = [:]

  subscript(key: Key) -> Value? { values[key] }

  func has(_ key: Key) -> Bool { values[key] != nil }

  mutating func set(_ key: Key, _ value: Value) {
    if values[key] == nil { keys.append(key) }
    values[key] = value
  }

  mutating func delete(_ key: Key) {
    guard values.removeValue(forKey: key) != nil, let at = keys.firstIndex(of: key) else { return }
    keys.remove(at: at)
  }

  var entries: [(key: Key, value: Value)] { keys.map { ($0, values[$0]!) } }
  var count: Int { keys.count }
}
