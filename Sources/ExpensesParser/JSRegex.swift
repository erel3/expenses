import Foundation

/// A JavaScript regular expression run by ICU: \d, \s, \w and \b as JavaScript means them, $ the
/// end of the text (or of a line under "m"), "." no line terminator. Offsets are UTF-16, as in
/// JavaScript.
final class JSRegex: @unchecked Sendable {
  let regex: NSRegularExpression

  struct Match {
    let result: NSTextCheckingResult
    let text: NSString

    /// m[i]; nil for a group that took no part.
    subscript(group: Int) -> String? {
      guard group < result.numberOfRanges else { return nil }
      let range = result.range(at: group)
      return range.location == NSNotFound ? nil : text.substring(with: range)
    }

    func named(_ name: String) -> String? {
      let range = result.range(withName: name)
      return range.location == NSNotFound ? nil : text.substring(with: range)
    }

    /// m.index
    var index: Int { result.range.location }
  }

  init(_ pattern: String, _ flags: String = "") throws {
    let multiline = flags.contains("m")
    regex = try NSRegularExpression(
      pattern: Self.translate(pattern, multiline: multiline, dotAll: flags.contains("s")),
      options: flags.contains("i") ? [.caseInsensitive] : []
    )
  }

  /// A pattern written in parse.js: compiles, or the port is wrong.
  convenience init(_ pattern: String, _ flags: String = "", fixed: Void = ()) {
    // swiftlint:disable:next force_try
    try! self.init(pattern, flags)
  }

  func match(_ text: String) -> Match? {
    let string = text as NSString
    return regex.firstMatch(in: text, range: NSRange(location: 0, length: string.length)).map { Match(result: $0, text: string) }
  }

  func test(_ text: String) -> Bool {
    regex.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil
  }

  func matches(_ text: String) -> [Match] {
    let string = text as NSString
    return regex.matches(in: text, range: NSRange(location: 0, length: string.length)).map { Match(result: $0, text: string) }
  }

  /// text.replace(regex, replacement) for the first match, or every one (a "g" regex); the
  /// replacement taken literally.
  func replace(_ text: String, with replacement: String, all: Bool = false) -> String {
    replace(text, all: all) { _ in replacement }
  }

  func replace(_ text: String, all: Bool = false, with replacement: (Match) -> String) -> String {
    let string = text as NSString
    let found = all ? matches(text) : match(text).map { [$0] } ?? []
    guard !found.isEmpty else { return text }
    var out = ""
    var at = 0
    for match in found {
      out += string.substring(with: NSRange(location: at, length: match.result.range.location - at))
      out += replacement(match)
      at = match.result.range.location + match.result.range.length
    }
    return out + string.substring(from: at)
  }

  /// text.split(regex)[0]: what comes before the first match.
  func before(_ text: String) -> String {
    guard let match = match(text) else { return text }
    return (text as NSString).substring(to: match.index)
  }

  private static let space = "\\t\\n\\x{0B}\\f\\r\\p{Z}\\x{FEFF}"
  private static let word = "A-Za-z0-9_"
  private static let terminators = "\\n\\r\\x{2028}\\x{2029}"

  static func translate(_ pattern: String, multiline: Bool, dotAll: Bool) -> String {
    let chars = Array(pattern.unicodeScalars)
    var out = ""
    var inClass = false
    var index = 0
    while index < chars.count {
      let char = chars[index]
      if char == "\\", index + 1 < chars.count {
        let next = chars[index + 1]
        switch next {
        case "d": out += "[0-9]"
        case "D": out += "[^0-9]"
        case "s": out += "[\(space)]"
        case "S": out += "[^\(space)]"
        case "w": out += "[\(word)]"
        case "W": out += "[^\(word)]"
        case "b" where inClass: out += "\\x{08}"
        case "b": out += "(?:(?<=[\(word)])(?![\(word)])|(?<![\(word)])(?=[\(word)]))"
        case "B" where !inClass: out += "(?:(?<=[\(word)])(?=[\(word)])|(?<![\(word)])(?![\(word)]))"
        default:
          out.unicodeScalars.append(char)
          out.unicodeScalars.append(next)
        }
        index += 2
        continue
      }
      if inClass {
        if char == "]" { inClass = false }
        // A "[" inside a class is a character in JavaScript, a nested set in ICU.
        if char == "[" { out += "\\[" } else { out.unicodeScalars.append(char) }
      } else {
        switch char {
        case "[":
          inClass = true
          out += "["
          // "[^" then "]" first: a character in ICU, the class's end in JavaScript; never written.
          if index + 1 < chars.count, chars[index + 1] == "^" {
            out += "^"
            index += 1
          }
        case "$": out += multiline ? "(?=[\(terminators)]|\\z)" : "\\z"
        case "^": out += multiline ? "(?<![^\(terminators)])" : "^"
        case ".": out += dotAll ? "[\\s\\S]" : "[^\(terminators)]"
        default: out.unicodeScalars.append(char)
        }
      }
      index += 1
    }
    return out
  }
}
