@testable import ExpensesParser
import ExpensesTesting
import Foundation
import XCTest

final class RulePreviewerTests: XCTestCase {
  /// One previewer kept for many rules (the What Is This? sheet) gives what a fresh preview of
  /// each gives; a rule matching nothing changes nothing.
  func testOnePreviewerGivesWhatFreshPreviewsGive() throws {
    let history = History(years: 1, notesPerMonth: 30, statementYears: 1, shops: 20)
    let now = Date()
    let previewer = RulePreviewer(data: history.data, edits: history.editsText, rules: "", now: now)
    let notes = Reparse.captured(history.data, now: now).filter { $0.app != "Manual" && !$0.isStatementRow }
    XCTAssertGreaterThan(notes.count, 100)
    var rules: [Rule] = []
    for (index, entry) in notes.enumerated() where index % 120 == 0 {
      for kind in ["ignore", "payment"] {
        if let rule = Rules.suggest(entry.note, kind: kind, id: "r\(index)\(kind)", amount: nil, merchant: nil) { rules.append(rule) }
      }
    }
    XCTAssertGreaterThan(rules.count, 4)
    var moved = 0
    for rule in rules {
      let kept = previewer.preview(rule)
      XCTAssertEqual(kept, Reparse.preview(rule, data: history.data, edits: history.editsText, rules: "", now: now), rule.id)
      if !kept.months.isEmpty { moved += 1 }
    }
    XCTAssertGreaterThan(moved, 0, "some rules move spending")
    let nobody = try XCTUnwrap(Rules.suggest(Note(app: "Nobody Bank", title: "Hello", body: "Nothing"), kind: "ignore", id: "n",
                                             amount: nil, merchant: nil))
    XCTAssertEqual(previewer.preview(nobody), RulePreview(taken: [], count: 0, months: []))
    XCTAssertEqual(Reparse.preview(nobody, data: history.data, edits: history.editsText, rules: "", now: now).months, [])
  }
}
