import Foundation

/// Previews of rules over one set of files: what each would take and how it would move spending
/// per month. What the files give without the rule (the captured notifications, the spending per
/// month) is worked out once, so each preview costs one reparse instead of three; a rule that
/// matches no notification costs none (nothing it could change).
public struct RulePreviewer: Sendable {
  private let text: String
  private let editsText: String
  private let rulesText: String
  private let now: Date
  private let before: RuleSet
  private let captured: [Entry]
  private let was: [String: Total]

  struct Total: Sendable {
    var value = 0.0
    var count = 0
  }

  public init(data text: String, edits editsText: String, rules rulesText: String, now: Date = Date()) {
    self.text = text
    self.editsText = editsText
    self.rulesText = rulesText
    self.now = now
    before = Rules.active(rulesText)
    captured = Reparse.captured(text, rules: before, deleted: [:], now: now)
    was = Self.byMonth(Reparse.reparse(text, edits: Edits(editsText), rules: before, rates: [:], now: now).entries)
  }

  public func preview(_ rule: Rule) -> RulePreview {
    let after = Rules.active(rulesText, adding: rule)
    let mine = after.active.firstIndex { $0.rule.id == rule.id }
    var taken: [RulePreview.Taken] = []
    var matched = false
    for entry in captured {
      if entry.app == "Manual" || entry.isStatementRow || !Rules.matches(rule, entry.note) { continue }
      matched = true
      if after.ruleFor(entry.note) != mine { continue }
      let read = Entry.parse(entry.received, now: now, rules: after)
      taken.append(RulePreview.Taken(id: entry.id, time: entry.time, title: entry.title, body: entry.body, amount: read.amount,
                                     value: read.kzt, merchant: read.merchant, kind: read.kind, error: read.error))
    }
    // A rule only ever reads the notifications it matches: matching none, it changes nothing.
    guard matched else { return RulePreview(taken: [], count: 0, months: []) }
    let will = Self.byMonth(Reparse.reparse(text, edits: Edits(editsText), rules: after, rates: [:], now: now).entries)
    let months = JS.sorted(Array(Set(was.keys).union(will.keys))).reversed().compactMap { month -> RulePreview.Month? in
      let value = JS.round2((will[month]?.value ?? 0) - (was[month]?.value ?? 0))
      let count = (will[month]?.count ?? 0) - (was[month]?.count ?? 0)
      return value != 0 || count != 0 ? RulePreview.Month(month: month, value: value, count: count) : nil
    }
    return RulePreview(taken: Array(taken.prefix(50)), count: taken.count, months: months)
  }

  private static func byMonth(_ entries: [Entry]) -> [String: Total] {
    var out: [String: Total] = [:]
    for entry in entries where entry.amount != nil && (entry.kind ?? "").isEmpty && entry.hidden != true && entry.error == nil {
      let month = JS.slice(entry.time, 0, 7)
      out[month, default: Total()].value += entry.kzt ?? 0
      out[month, default: Total()].count += 1
    }
    return out
  }
}
