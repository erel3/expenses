import ExpensesCore
import SwiftUI

/// One app's rules: own ones first (tap to edit, swipe or right click to delete), then the
/// built-in ones with what each reads from its example. Every rule has a switch.
struct RulesView: View {
  let app: String
  let feed: Feed
  @State private var editing: Rule?
  /// Your rule about to be deleted, waiting for its confirmation.
  @State private var deleting: Rule?

  var body: some View {
    let rules = feed.rules.filter { $0.isFor(app: app) }
    let own = rules.filter { $0.builtIn != true }
    let builtIn = rules.filter { $0.builtIn == true }
    return List {
      Section {
        ForEach(own) { rule in
          // Yours open for editing (a chevron says so); built-in ones are read only.
          Button { editing = rule } label: {
            HStack {
              row(rule)
              Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
            .contextMenu { if feed.changeRule != nil { Button("Delete…", role: .destructive) { deleting = rule } } }
            .swipeActions { if feed.changeRule != nil { Button("Delete…", role: .destructive) { deleting = rule } } }
        }
      } header: {
        Text("Yours")
      } footer: {
        Text(own.isEmpty ? "None yet. Your rules are tried before the built-in ones." : "Tried before the built-in ones, top first.")
      }
      if !builtIn.isEmpty {
        Section("Built in") { ForEach(builtIn) { row($0) } }
      }
    }
    .navigationTitle("\(NotificationsView.name(app)) Rules")
    .confirmationDialog("Delete this rule?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                        titleVisibility: .visible) {
      Button("Delete Rule", role: .destructive) {
        if let id = deleting?.id { feed.changeRule?(.delete(id: id)) }
        deleting = nil
      }
    } message: {
      Text("The notifications it read go back to the built-in rules, or to Not handled.")
    }
    .toolbar {
      if feed.changeRule != nil {
        ToolbarItem(placement: .primaryAction) {
          Button { editing = Rule(id: Rule.newID(), app: app, kind: "ignore") } label: { Label("New Rule", systemImage: "plus") }
        }
      }
      ToolbarItem(placement: .secondaryAction) { ShareRulesButton(app: app, rules: own) }
    }
    .sheet(item: $editing) { rule in
      RuleEditor(rule: rule, isNew: !own.contains { $0.id == rule.id }) { feed.changeRule?(.save($0)) }
    }
  }

  private func row(_ rule: Rule) -> some View {
    HStack(alignment: .top, spacing: 10) {
      VStack(alignment: .leading, spacing: 3) {
        Text(RuleText.summary(rule)).font(.subheadline)
        if let example = rule.example {
          Text([example.title, example.body].compactMap { $0 }.joined(separator: "\n"))
            .font(.caption).foregroundStyle(.secondary).lineLimit(3)
        }
        if rule.bankOff == true {
          Text("Bank off in Settings").font(.caption).foregroundStyle(.orange)
        }
        if let reads = rule.reads, let amount = reads.amount {
          Text("reads \(Money.text(reads.value ?? amount, code: Currency.tenge))\(reads.merchant.map { " · \($0)" } ?? "")")
            .font(.caption).foregroundStyle(.green)
        }
      }
      Spacer(minLength: 4)
      Toggle("On", isOn: Binding(get: { rule.enabled != false }, set: { feed.changeRule?(.enable(id: rule.id, on: $0)) }))
        .labelsHidden()
        .disabled(feed.changeRule == nil)
    }
    .opacity(rule.enabled == false || rule.bankOff == true ? 0.5 : 1)
  }
}

/// How a rule reads, in words.
enum RuleText {
  static let kindNames = ["payment": "Payment", "refund": "Refund", "transfer": "Transfer", "money-in": "Money in",
                          "own": "Between my accounts", "ignore": "Ignore", "dont-save": "Don't save"]

  /// "Payment: body has a line starting with "Покупка:""
  static func summary(_ rule: Rule) -> String {
    let parts = [test("title", rule.when?.title), test("body", rule.when?.body)].compactMap { $0 }
    return (kindNames[rule.kind] ?? rule.kind) + ": " + (parts.isEmpty ? "every notification" : parts.joined(separator: ", "))
  }

  private static func test(_ field: String, _ test: Rule.Test?) -> String? {
    guard let test else { return nil }
    let quoted = { (words: Rule.Words) in words.all.map { "“\($0)”" }.joined(separator: " or ") }
    let parts = [
      test.starts.map { "\(field) starts with \(quoted($0))" },
      test.contains.map { "\(field) contains \(quoted($0))" },
      test.line.map { "\(field) has a line starting with \(quoted($0))" },
      test.without.map { "\(field) without \(quoted($0))" }
    ].compactMap { $0 }
    return parts.isEmpty ? nil : parts.joined(separator: ", ")
  }
}

/// An own rule as a form: which notifications (title / body tests), what they are (kind), and for
/// money where the amount and the merchant are.
struct RuleEditor: View {
  let isNew: Bool
  let save: (Rule) -> Void
  @State private var rule: Rule
  @State private var conditions: [Condition]
  @State private var amountAtStart: Bool
  @State private var amountAfter: String
  @State private var merchantWhere: MerchantWhere
  @State private var merchantWord: String
  @Environment(\.dismiss) private var dismiss

  enum MerchantWhere: String, CaseIterable { case lineAfter = "The line after", titleAfter = "The title after", title = "The title" }

  init(rule: Rule, isNew: Bool, save: @escaping (Rule) -> Void) {
    self.isNew = isNew
    self.save = save
    _rule = State(initialValue: rule)
    _conditions = State(initialValue: Condition.list(rule.when))
    _amountAtStart = State(initialValue: rule.amount?.start == true)
    _amountAfter = State(initialValue: rule.amount?.after ?? "")
    let merchant = rule.merchant
    _merchantWhere = State(initialValue: merchant?.title == true ? .title : merchant?.titleAfter != nil ? .titleAfter : .lineAfter)
    _merchantWord = State(initialValue: merchant?.lineAfter ?? merchant?.titleAfter?.all.joined(separator: " | ") ?? "")
  }

  private var isMoney: Bool { Rule.moneyKinds.contains(rule.kind) }

  /// The rule as the form has it now.
  private var built: Rule {
    var out = rule
    out.when = Condition.when(conditions)
    if isMoney {
      out.amount = amountAtStart ? Rule.Amount(start: true) : Rule.Amount(after: amountAfter)
      out.local = "brackets"
      let words = merchantWord.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
      switch merchantWhere {
      case .title: out.merchant = Rule.Merchant(title: true)
      case .lineAfter: out.merchant = Rule.Merchant(lineAfter: words.first)
      case .titleAfter: out.merchant = Rule.Merchant(titleAfter: Rule.Words(words))
      }
    } else {
      out.amount = nil
      out.local = nil
      out.merchant = nil
    }
    return out
  }

  /// What keeps the rule from being saved; nil when it can be.
  private var problem: String? {
    let rule = built
    if isMoney, !amountAtStart, amountAfter.trimmingCharacters(in: .whitespaces).isEmpty {
      return "Say where the amount is: after which word, or at the start."
    }
    if rule.kind == "dont-save", !Condition.finds(conditions) {
      return "Don't save needs a word to find in the title or body: it would throw away every notification of the app."
    }
    return nil
  }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          ConditionsEditor(conditions: $conditions)
        } header: {
          Text("Notifications of \(NotificationsView.name(rule.app)) whose")
        } footer: {
          Text("Every condition must hold. No condition: every notification of the app.")
        }
        Section {
          Picker("They are", selection: $rule.kind) {
            ForEach(Rule.kinds, id: \.self) { Text(RuleText.kindNames[$0] ?? $0).tag($0) }
          }
        } footer: {
          if rule.kind == "dont-save" {
            Text("""
              Don't save throws a matching notification away before it is written: it cannot come back. \
              Use it for security codes; Ignore keeps the notification and only leaves it out.
              """)
              .foregroundStyle(.orange)
          }
        }
        if isMoney {
          Section("Amount") {
            Toggle("At the start of the body", isOn: $amountAtStart)
            if !amountAtStart { TextField("After", text: $amountAfter, prompt: Text("Покупка:")) }
          }
          Section("Merchant") {
            Picker("Where", selection: $merchantWhere) {
              ForEach(MerchantWhere.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            if merchantWhere != .title { TextField("Word", text: $merchantWord, prompt: Text("Покупка:")) }
          }
        }
        if let problem {
          Text(problem).font(.caption).foregroundStyle(.orange)
        }
      }
      .formStyle(.grouped)
      .navigationTitle(isNew ? "New Rule" : "Edit Rule")
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save") {
            save(built)
            dismiss()
          }
          .disabled(problem != nil)
        }
      }
    }
    #if os(macOS)
    .frame(minWidth: 460, idealWidth: 460, minHeight: 480, idealHeight: 520)
    #endif
  }

}
