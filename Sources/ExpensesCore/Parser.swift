import Foundation
import JavaScriptCore

public enum ParserError: Error, CustomStringConvertible {
  case script(String)
  case result(String)

  public var description: String {
    switch self {
    case .script(let message): "parse.js: \(message)"
    case .result(let message): "reparseLines: \(message)"
    }
  }
}

/// expenses-capture's parse.js run in JavaScriptCore, in both apps; `just reparse` runs the same
/// file in node, so all agree on what a payment is: never port a parser or the duplicate rule to
/// Swift.
public final class Parser {
  private let context: JSContext
  private let reparseLines: JSValue
  private let categoriesFunction: JSValue
  private let parseStatementFunction: JSValue
  private let subscriptionsFunction: JSValue
  private let capturedFunction: JSValue
  private let shouldSaveFunction: JSValue
  private let ruleListFunction: JSValue
  /// The last reparse's result and corrections, still in JavaScript: what `subscriptions` reads.
  private var last: (pushes: JSValue, edits: String)?

  public init(script: String) throws {
    guard let context = JSContext() else { throw ParserError.script("no JavaScript context") }
    var thrown: String?
    context.exceptionHandler = { _, value in thrown = value?.toString() }
    context.evaluateScript(script)
    if let thrown { throw ParserError.script(thrown) }
    guard let function = context.objectForKeyedSubscript("reparseLines"), !function.isUndefined else {
      throw ParserError.script("defines no reparseLines")
    }
    self.context = context
    self.reparseLines = function
    self.categoriesFunction = context.objectForKeyedSubscript("categories")
    self.parseStatementFunction = context.objectForKeyedSubscript("parseStatement")
    self.subscriptionsFunction = context.objectForKeyedSubscript("subscriptions")
    self.capturedFunction = context.objectForKeyedSubscript("captured")
    self.shouldSaveFunction = context.objectForKeyedSubscript("shouldSave")
    self.ruleListFunction = context.objectForKeyedSubscript("ruleList")
  }

  /// The parse.js `just app` copies into the bundle's Resources.
  public convenience init(bundle: Bundle = .main) throws {
    guard let url = bundle.url(forResource: "parse", withExtension: "js") else {
      throw ParserError.script("not in the app bundle")
    }
    try self.init(script: String(contentsOf: url, encoding: .utf8))
  }

  /// Every data file's text joined -> every push, oldest first, probes and repeats dropped, the
  /// corrections in `edits` (every edits file's text joined) applied, read by the rules in force
  /// (`rules`: every rules file's text joined).
  public func reparse(_ text: String, edits: String = "", rules: String = "") throws -> [Push] {
    var thrown: String?
    context.exceptionHandler = { _, value in thrown = value?.toString() }
    let result = reparseLines.call(withArguments: [text, edits, NSNull(), rules])
    let json = context.objectForKeyedSubscript("JSON").invokeMethod("stringify", withArguments: [result as Any])
    if let thrown { throw ParserError.result(thrown) }
    guard let json, json.isString, let data = json.toString().data(using: .utf8) else {
      throw ParserError.result("no JSON came back")
    }
    let pushes = try JSONDecoder().decode([Push].self, from: data)
    if let result { last = (result, edits) }
    return pushes
  }

  /// Whether Log Payment may write this line (`Capture.notificationLine`): false when a Don't save
  /// rule (a security code) matches. Anything unexpected: true, capture beats parsing.
  public func shouldSave(_ line: String, rules: String = "") -> Bool {
    guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)),
          let result = shouldSaveFunction.call(withArguments: [object, rules]), result.isBoolean else { return true }
    return result.toBool()
  }

  /// Every push as captured, once, newest first, with the ids `reparse` gives: the Notifications list.
  public func captured(_ text: String, rules: String = "") throws -> [Push] {
    var thrown: String?
    context.exceptionHandler = { _, value in thrown = value?.toString() }
    let result = capturedFunction.call(withArguments: [text, rules])
    let json = context.objectForKeyedSubscript("JSON").invokeMethod("stringify", withArguments: [result as Any])
    if let thrown { throw ParserError.result(thrown) }
    guard let json, json.isString, let data = json.toString().data(using: .utf8) else { return [] }
    return try JSONDecoder().decode([Push].self, from: data)
  }

  /// Every rule, own ones first, each with its switch and what its example reads.
  public func rules(_ rules: String = "") throws -> [Rule] {
    guard !ruleListFunction.isUndefined else { return [] }
    var thrown: String?
    context.exceptionHandler = { _, value in thrown = value?.toString() }
    let result = ruleListFunction.call(withArguments: [rules])
    let json = context.objectForKeyedSubscript("JSON").invokeMethod("stringify", withArguments: [result as Any])
    if let thrown { throw ParserError.result(thrown) }
    guard let json, json.isString, let data = json.toString().data(using: .utf8) else { return [] }
    return try JSONDecoder().decode([Rule].self, from: data)
  }

  /// The subscriptions among the last `reparse`'s payments, coming next first; none before one.
  public func subscriptions(now: Date = .now) throws -> [Subscription] {
    guard let last, !subscriptionsFunction.isUndefined else { return [] }
    var thrown: String?
    context.exceptionHandler = { _, value in thrown = value?.toString() }
    let result = subscriptionsFunction.call(withArguments: [last.pushes, last.edits, now])
    let json = context.objectForKeyedSubscript("JSON").invokeMethod("stringify", withArguments: [result as Any])
    if let thrown { throw ParserError.result(thrown) }
    guard let json, json.isString, let data = json.toString().data(using: .utf8) else { return [] }
    return try JSONDecoder().decode([Subscription].self, from: data)
  }

  /// Every category in use: parse.js's table, the ones corrections gave, then "other".
  public func categories(edits: String = "") -> [String] {
    categoriesFunction.call(withArguments: [edits])?.toArray()?.compactMap { $0 as? String } ?? ["other"]
  }

  /// A statement's text (every page) -> the JSON lines of its file: a header, then one per row.
  public func parseStatement(_ text: String) throws -> [String] {
    var thrown: String?
    context.exceptionHandler = { _, value in thrown = value?.toString() }
    let result = parseStatementFunction.call(withArguments: [text])
    if let thrown { throw ParserError.result(thrown) }
    let lines = context.objectForKeyedSubscript("JSON").invokeMethod("stringify", withArguments: [result as Any])
    guard let lines, lines.isString, let data = lines.toString().data(using: .utf8),
          let objects = try JSONSerialization.jsonObject(with: data) as? [Any] else {
      throw ParserError.result("parseStatement gave nothing back")
    }
    return try objects.map { object in
      String(bytes: try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]), encoding: .utf8) ?? ""
    }
  }
}
