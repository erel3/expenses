import ExpensesCore
import SwiftUI

/// One test of a rule: the title or the body starts with, contains, has a line starting with, or
/// does not contain some words ("a | b": either). A rule's conditions must all hold.
struct Condition: Identifiable, Equatable {
  enum Field: String, CaseIterable { case title = "Title", body = "Body" }
  enum Match: String, CaseIterable {
    case starts = "starts with", contains = "contains", line = "has a line starting with", without = "does not contain"
  }

  let id = UUID()
  var field: Field
  var match: Match
  var text: String

  var words: [String] {
    text.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
  }

  /// A rule's `when` as a list, one condition per test.
  static func list(_ when: Rule.When?) -> [Condition] {
    func of(_ field: Field, _ test: Rule.Test?) -> [Condition] {
      guard let test else { return [] }
      let parts: [(Match, Rule.Words?)] = [(.starts, test.starts), (.contains, test.contains), (.line, test.line), (.without, test.without)]
      return parts.compactMap { match, words in
        words.map { Condition(field: field, match: match, text: $0.all.joined(separator: " | ")) }
      }
    }
    return of(.title, when?.title) + of(.body, when?.body)
  }

  /// The list as a rule's `when`; nil when no condition has words. Two conditions with the same
  /// field and match become one with either word (the parser has one list per test).
  static func when(_ list: [Condition]) -> Rule.When? {
    func test(_ field: Field) -> Rule.Test? {
      let mine = list.filter { $0.field == field && !$0.words.isEmpty }
      guard !mine.isEmpty else { return nil }
      let words = { (match: Match) -> Rule.Words? in
        let all = mine.filter { $0.match == match }.flatMap(\.words)
        return all.isEmpty ? nil : Rule.Words(all)
      }
      return Rule.Test(starts: words(.starts), contains: words(.contains), line: words(.line), without: words(.without))
    }
    let when = Rule.When(title: test(.title), body: test(.body))
    return when.title == nil && when.body == nil ? nil : when
  }

  /// Whether the list names any word to find (a "does not contain" alone recognises nothing).
  static func finds(_ list: [Condition]) -> Bool {
    list.contains { $0.match != .without && !$0.words.isEmpty }
  }
}

/// The conditions of a rule, editable: add, change, remove.
struct ConditionsEditor: View {
  @Binding var conditions: [Condition]

  var body: some View {
    ForEach($conditions) { $condition in
      VStack(alignment: .leading, spacing: 6) {
        HStack {
          Picker("Field", selection: $condition.field) {
            ForEach(Condition.Field.allCases, id: \.self) { Text($0.rawValue).tag($0) }
          }
          .labelsHidden()
          .fixedSize()
          Picker("Match", selection: $condition.match) {
            ForEach(Condition.Match.allCases, id: \.self) { Text($0.rawValue).tag($0) }
          }
          .labelsHidden()
          .fixedSize()
          Spacer()
          Button(role: .destructive) {
            conditions.removeAll { $0.id == condition.id }
          } label: {
            Image(systemName: "minus.circle.fill")
          }
          .buttonStyle(.borderless)
          .foregroundStyle(.red)
        }
        TextField("Words (a | b: either)", text: $condition.text)
      }
    }
    Button {
      conditions.append(Condition(field: .body, match: .contains, text: ""))
    } label: {
      Label("Add Condition", systemImage: "plus.circle")
    }
  }
}
