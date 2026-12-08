@testable import ExpensesCore
import XCTest

/// A parser made on the main thread must not hold the main thread while it reparses elsewhere
/// (JavaScriptCore's collector timers once ran on the main run loop and waited for the reparse:
/// the window froze 1.7 s per read).
@MainActor
final class ParserThreadTests: XCTestCase {
  func testAReparseElsewhereLeavesTheMainThreadFree() async throws {
    let parser = try Parser(script: String(contentsOf: Fixtures.parseJS, encoding: .utf8))
    let lines = (0..<20000).map { index in
      #"{"time":"2026-11-\#(10 + index % 18)T12:\#(10 + index % 50):00+05:00","app":"Kaspi.kz","title":"Kaspi Gold","subtitle":"","#
        + #""body":"Покупка: \#(100 + index) ₸\nSHOP \#(index % 300)\nДоступно: 1 ₸"}"#
    }.joined(separator: "\n")
    final class Box: @unchecked Sendable { let parser: Parser; init(_ parser: Parser) { self.parser = parser } }
    let box = Box(parser)
    var gap = 0.0
    let ticker = Task { @MainActor in
      var last = Date()
      while !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(10))
        gap = max(gap, Date().timeIntervalSince(last))
        last = Date()
      }
    }
    for _ in 0..<3 { _ = try await Task.detached { try box.parser.reparse(lines, edits: "") }.value }
    ticker.cancel()
    XCTAssertLessThan(gap, 0.3, "the main thread waited \(Int(gap * 1000)) ms for the reparse")
  }
}
