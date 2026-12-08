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
  /// parse.js speaks tenge (`kzt`); the apps hold every amount as `value`, in the base currency
  /// (the Reader converts when that is not tenge). One decoder, one renamed key.
  static let decoder: JSONDecoder = {
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .custom { path in
      let key = path[path.count - 1]
      return key.stringValue == "kzt" ? AnyKey("value") : key
    }
    return decoder
  }()

  private struct AnyKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init(_ string: String) { stringValue = string }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
  }
  private let context: JSContext
  private let reparseLines: JSValue
  private let parseStatementFunction: JSValue
  private let subscriptionsFunction: JSValue
  private let capturedFunction: JSValue
  private let shouldSaveFunction: JSValue
  /// The last reparse's result and corrections, still in JavaScript: what `subscriptions` reads.
  private var last: (pushes: JSValue, edits: String)?
  /// What the last reparse's statement merge did (folds, drops, edge keeps, replaced rows).
  public private(set) var report: [MergeNote] = []
  /// What delete corrections took out on the last reparse (Recently Deleted).
  public private(set) var deleted: [Push] = []

  public init(script: String) throws {
    guard let machine = Self.machine(), let context = JSContext(virtualMachine: machine) else {
      throw ParserError.script("no JavaScript context")
    }
    var thrown: String?
    context.exceptionHandler = { _, value in thrown = value?.toString() }
    context.evaluateScript(script)
    if let thrown { throw ParserError.script(thrown) }
    guard let function = context.objectForKeyedSubscript("reparseLines"), !function.isUndefined else {
      throw ParserError.script("defines no reparseLines")
    }
    self.context = context
    self.reparseLines = function
    self.parseStatementFunction = context.objectForKeyedSubscript("parseStatement")
    self.subscriptionsFunction = context.objectForKeyedSubscript("subscriptions")
    self.capturedFunction = context.objectForKeyedSubscript("captured")
    self.shouldSaveFunction = context.objectForKeyedSubscript("shouldSave")
  }

  /// JavaScriptCore runs its collector's timers on the run loop of the thread that made the
  /// virtual machine. Made on the main thread (the apps make their Reader there), they fired there
  /// and waited for the JavaScript lock while a reparse ran on the Reader's thread: the window froze
  /// for 1.7 s of every read on the Mac, longer on the iPhone (measured 2026-12-08). Made on a
  /// thread of its own that ends at once, the machine leaves the main thread alone.
  private static func machine() -> JSVirtualMachine? {
    guard Thread.isMainThread else { return JSVirtualMachine() }
    final class Box: @unchecked Sendable { var machine: JSVirtualMachine? }
    let box = Box()
    let done = DispatchSemaphore(value: 0)
    // A Thread, not a queue: `DispatchQueue.sync` may run the block on the calling thread.
    Thread {
      box.machine = JSVirtualMachine()
      done.signal()
    }.start()
    done.wait()
    return box.machine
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
  /// `rates`: monthly rates against the tenge, for Freedom statement payments in another currency
  /// (parse.js `freedomTenge`); without them those share the bank's tenge by amount.
  public func reparse(_ text: String, edits: String = "", rules: String = "", rates: MonthlyRates = [:]) throws -> [Push] {
    var thrown: String?
    context.exceptionHandler = { _, value in thrown = value?.toString() }
    let notes = JSValue(newArrayIn: context) as Any
    let gone = JSValue(newArrayIn: context) as Any
    let ratesText = (try? JSONEncoder().encode(rates)).flatMap { String(bytes: $0, encoding: .utf8) } ?? "{}"
    let result = reparseLines.call(withArguments: [text, edits, notes, rules, gone, ratesText])
    let stringify = context.objectForKeyedSubscript("JSON")
    let json = stringify?.invokeMethod("stringify", withArguments: [result as Any])
    if let thrown { throw ParserError.result(thrown) }
    guard let json, json.isString, let data = json.toString().data(using: .utf8) else {
      throw ParserError.result("no JSON came back")
    }
    let pushes = try Self.decoder.decode([Push].self, from: data)
    if let result { last = (result, edits) }
    let noted = stringify?.invokeMethod("stringify", withArguments: [notes])?.toString() ?? "[]"
    report = (try? Self.decoder.decode([MergeNote].self, from: Data(noted.utf8))) ?? []
    let goneText = stringify?.invokeMethod("stringify", withArguments: [gone])?.toString() ?? "[]"
    deleted = (try? Self.decoder.decode([Push].self, from: Data(goneText.utf8))) ?? []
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
  public func captured(_ text: String, rules: String = "", edits: String = "") throws -> [Push] {
    var thrown: String?
    context.exceptionHandler = { _, value in thrown = value?.toString() }
    let result = capturedFunction.call(withArguments: [text, rules, edits])
    let json = context.objectForKeyedSubscript("JSON").invokeMethod("stringify", withArguments: [result as Any])
    if let thrown { throw ParserError.result(thrown) }
    guard let json, json.isString, let data = json.toString().data(using: .utf8) else { return [] }
    return try Self.decoder.decode([Push].self, from: data)
  }

  /// Every rule, own ones first, each with its switch and what its example reads.
  public func rules(_ rules: String = "") throws -> [Rule] {
    try call("ruleList", [rules]) ?? []
  }

  /// Every bank with built-in rules and its switch.
  public func banks(_ rules: String = "") throws -> [Bank] {
    try call("banks", [rules]) ?? []
  }

  /// A statement of a bank nobody reads yet, safe to send: layout and bank words kept, every digit
  /// 0, every other word masked (parse.js `anonymizeStatement`).
  public func anonymizeStatement(_ text: String) throws -> String {
    try call("anonymizeStatement", [text]) ?? ""
  }

  /// One file's text without what may go for good (parse.js `purge`): deleted lines older than
  /// `keep`, stored security codes. nil: nothing to drop, leave the file alone.
  public func purge(_ text: String, edits: String, now: Date = .now, keep: TimeInterval) throws -> String? {
    struct Purged: Decodable {
      let text: String
      let removed: Int
    }
    let result: Purged? = try call("purge", [text, edits, now.timeIntervalSince1970 * 1000, keep * 1000])
    guard let result, result.removed > 0 else { return nil }
    return result.text
  }

  /// The amounts a notification holds, for "What is this?" to offer.
  public func amounts(in push: Push) throws -> [Teacher.Amount] {
    try call("amountsIn", [Self.note(push)]) ?? []
  }

  /// A rule made from one notification (parse.js `suggestRule`); nil when nothing stable is left
  /// to recognise it by. `merchant`: nil, "title", or a body line number.
  public func suggestRule(_ push: Push, kind: String, id: String, amount: Int?, merchant: Teacher.MerchantPick?) throws -> Rule? {
    var picks: [String: Any] = ["id": id]
    if let amount { picks["amount"] = amount }
    switch merchant {
    case .title: picks["merchant"] = "title"
    case .line(let line): picks["merchant"] = line
    case nil: break
    }
    return try call("suggestRule", [Self.note(push), kind, picks])
  }

  /// What `rule` would read among everything captured, and the spending it would move by month.
  public func previewRule(_ rule: Rule, data: String, edits: String, rules: String) throws -> RulePreview? {
    let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(rule.stored))
    return try call("previewRule", [data, edits, rules, encoded])
  }

  private static func note(_ push: Push) -> [String: String] {
    ["app": push.app, "title": push.title, "body": push.body]
  }

  /// A parse.js function called with `arguments`, its result decoded; nil for undefined or null.
  private func call<T: Decodable>(_ name: String, _ arguments: [Any]) throws -> T? {
    let function = context.objectForKeyedSubscript(name)
    guard let function, !function.isUndefined else { return nil }
    var thrown: String?
    context.exceptionHandler = { _, value in thrown = value?.toString() }
    let result = function.call(withArguments: arguments)
    let json = context.objectForKeyedSubscript("JSON").invokeMethod("stringify", withArguments: [result as Any])
    if let thrown { throw ParserError.result(thrown) }
    guard let json, json.isString, let data = json.toString().data(using: .utf8), json.toString() != "null" else { return nil }
    return try Self.decoder.decode(T.self, from: data)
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
    return try Self.decoder.decode([Subscription].self, from: data)
  }

  /// Every category in use: parse.js's table, the ones corrections gave, then "other".
  /// The currency totals are shown in (parse.js `baseCurrency`): "KZT" until one is chosen.
  public func baseCurrency(edits: String) -> String {
    let code: String? = try? call("baseCurrency", [edits])
    return code ?? Currency.tenge
  }

  public func categories(edits: String = "") -> [ExpenseCategory] {
    let list: [ExpenseCategory]? = try? call("categories", [edits])
    return list ?? [ExpenseCategory(name: "other")]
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
