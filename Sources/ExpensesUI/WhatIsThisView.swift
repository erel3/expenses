import ExpensesCore
import SwiftUI

/// "What is this?" for one notification: what kind it is, for money which amount and where the
/// merchant is (tapped in the text), then a rule for every notification like it, with what that
/// rule would read and how spending would move before it is saved. Ignore and Don't save can be
/// for this one only.
struct WhatIsThisView: View {
  let push: Push
  let feed: Feed
  let teacher: Teacher
  @State private var kind: String
  @State private var amount: Int?
  @State private var merchant: Teacher.MerchantPick?
  @State private var onlyThis = false
  /// The tests of a not-money rule, editable: ads rarely share a whole title.
  @State private var conditions: [Condition]
  /// The rule as picked: made again when a pick changes, not on every redraw (a parse.js call).
  @State private var rule: Rule?
  @State private var preview: RulePreview?
  @State private var form: Rule?
  @State private var id = Rule.newID()
  /// The on-device model is reading the notification / filled the picks in.
  @State private var asking = false
  @State private var suggested = false
  @Environment(\.dismiss) private var dismiss

  private let amounts: [Teacher.Amount]
  private var lines: [String] { push.body.components(separatedBy: "\n") }

  init(push: Push, feed: Feed, teacher: Teacher) {
    self.push = push
    self.feed = feed
    self.teacher = teacher
    let amounts = teacher.amounts(in: push)
    self.amounts = amounts
    _kind = State(initialValue: amounts.isEmpty ? "ignore" : "payment")
    _amount = State(initialValue: amounts.first?.at)
    // The merchant guess: the line after the amount's line, else the title.
    let body = push.body
    let amountLine = amounts.first.map { first in body.prefix(first.at).filter { $0 == "\n" }.count }
    let lines = body.components(separatedBy: "\n")
    _merchant = State(initialValue: amountLine.map { $0 + 1 < lines.count ? .line($0 + 1) : .title } ?? .title)
    let ignore = teacher.suggest(push, kind: "ignore", id: "", amount: nil, merchant: nil)
    _conditions = State(initialValue: Condition.list(ignore?.when))
  }

  private var isMoney: Bool { Rule.moneyKinds.contains(kind) }

  /// Payments an Ignore or Don't save rule would take out of spending: such a rule is too broad
  /// (own rules come first: one made from a Kaspi Gold reaction would match every purchase).
  private var paymentsLost: Int {
    guard !isMoney, let preview else { return 0 }
    return -preview.months.reduce(0) { $0 + min($1.count, 0) }
  }

  /// The rule as picked now; nil for "only this one", or when nothing stable is left.
  private func made() -> Rule? {
    if !isMoney {
      guard !onlyThis else { return nil }
      guard Condition.finds(conditions) else { return nil }
      return Rule(id: id, app: push.app, kind: kind, when: Condition.when(conditions))
    }
    return teacher.suggest(push, kind: kind, id: id, amount: amount, merchant: merchant)
  }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          VStack(alignment: .leading, spacing: 4) {
            Text(push.title).bold()
            Text(push.body).foregroundStyle(.secondary)
          }
          .textSelection(.enabled)
        } header: {
          Text(NotificationsView.name(push.app))
        }
        Section {
          Picker("It is", selection: $kind) {
            ForEach(Rule.kinds, id: \.self) { Text(RuleText.kindNames[$0] ?? $0).tag($0) }
          }
          if !isMoney {
            Picker("For", selection: $onlyThis) {
              Text("Every one like it").tag(false)
              Text("Only this one").tag(true)
            }
            .pickerStyle(.segmented)
          }
        } footer: {
          if asking {
            Label("Apple Intelligence is reading it on this device…", systemImage: "apple.intelligence")
          } else if suggested {
            Label("Filled in by Apple Intelligence on this device: check before saving.", systemImage: "apple.intelligence")
          }
          if kind == "dont-save" {
            Text(onlyThis ? "Hidden; it stays in the file."
                 : "Matching notifications are thrown away before they are written, for good. Use it for security codes.")
              .foregroundStyle(onlyThis ? Color.secondary : .orange)
          }
        }
        if isMoney { moneyPicks } else if !onlyThis { tests }
        if let rule { previewSection(rule) } else if isMoney || !onlyThis {
          Text(isMoney ? "Nothing stays the same before this amount to recognise such notifications by. Edit as a form."
               : "Give a word the title or the body starts with or contains.")
            .font(.caption).foregroundStyle(.orange)
        }
      }
      .formStyle(.grouped)
      .navigationTitle("What Is This?")
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save", action: save).disabled((rule == nil && !(onlyThis && !isMoney)) || paymentsLost > 0)
        }
        ToolbarItem(placement: .secondaryAction) {
          Button("Edit as Form…") { form = rule ?? Rule(id: id, app: push.app, kind: kind) }
        }
      }
      .onAppear { rule = made() }
      // The model's picks, only while the user has not changed the first guess meanwhile.
      .task {
        guard ModelSuggestion.isAvailable else { return }
        asking = true
        let guess = (kind, amount, merchant)
        let suggestion = await ModelSuggestion.ask(push, amounts: amounts)
        asking = false
        guard let suggestion, guess == (kind, amount, merchant) else { return }
        if let pick = suggestion.kind { kind = pick }
        if let pick = suggestion.amount { amount = pick }
        if let pick = suggestion.merchant { merchant = pick }
        suggested = true
      }
      .onChange(of: kind) { rule = made() }
      .onChange(of: amount) { rule = made() }
      .onChange(of: merchant) { rule = made() }
      .onChange(of: onlyThis) { rule = made() }
      .onChange(of: conditions) { rule = made() }
      // Off the main thread; a newer rule cancels the wait for the older one's preview.
      .task(id: rule) {
        preview = nil
        guard let rule else { return }
        let result = await teacher.preview(rule)
        if !Task.isCancelled { preview = result }
      }
      .sheet(item: $form) { draft in
        RuleEditor(rule: draft, isNew: true) { saved in
          feed.changeRule?(.save(saved))
          dismiss()
        }
      }
    }
    #if os(macOS)
    .frame(minWidth: 500, idealWidth: 520, minHeight: 560, idealHeight: 640)
    #endif
  }

  /// The amounts and the lines as tappable chips: the one picked is tinted.
  private var moneyPicks: some View {
    Section {
      LabeledContent("Amount") {
        FlowLayout(spacing: 6) {
          ForEach(amounts, id: \.at) { candidate in chip(candidate.text, picked: amount == candidate.at) { amount = candidate.at } }
        }
      }
      LabeledContent("Merchant") {
        FlowLayout(spacing: 6) {
          chip(push.title, picked: merchant == .title) { merchant = .title }
          ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
            if index > 0, !line.trimmingCharacters(in: .whitespaces).isEmpty {
              chip(line, picked: merchant == .line(index)) { merchant = .line(index) }
            }
          }
        }
      }
    } footer: {
      Text("Tap the amount and the merchant.")
    }
  }

  private var tests: some View {
    Section {
      ConditionsEditor(conditions: $conditions)
    } header: {
      Text("Notifications whose")
    } footer: {
      Text("Every condition must hold; a | b: either word.")
    }
  }

  private func chip(_ text: String, picked: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Text(text).lineLimit(1).padding(.horizontal, 8).padding(.vertical, 4)
        .background(Capsule().fill(picked ? Color.accentColor.opacity(0.25) : Color.secondary.opacity(0.12)))
    }
    .buttonStyle(.plain)
  }

  private func previewSection(_ rule: Rule) -> some View {
    Section {
      if let preview {
        if paymentsLost > 0 {
          Text("This would take \(paymentsLost) payments out of spending. Make the words narrower, or mark only this one.")
            .foregroundStyle(.red)
        }
        Text("Reads \(preview.count) notification\(preview.count == 1 ? "" : "s") of \(NotificationsView.name(push.app))")
        ForEach(preview.months.prefix(6), id: \.month) { month in
          let spent = "\(month.value >= 0 ? "+" : "")\(Money.text(month.value, code: Currency.tenge))"
          LabeledContent(month.month, value: "\(spent), \(month.count >= 0 ? "+" : "")\(month.count) payments")
            .monospacedDigit()
        }
        ForEach(preview.taken.prefix(5), id: \.self) { taken in
          HStack {
            Text(taken.merchant ?? taken.title).lineLimit(1)
            Spacer()
            if let value = taken.value {
              Text(Money.text(value, code: Currency.tenge)).monospacedDigit()
            } else {
              Text(RuleText.kindNames[taken.kind ?? ""] ?? "")
            }
          }
          .font(.caption)
        }
      } else {
        ProgressView()
      }
    } header: {
      Text("Preview: \(RuleText.summary(rule))")
    }
  }

  private func save() {
    if let rule {
      feed.changeRule?(.save(rule))
    } else if let id = push.id {
      feed.apply(kind == "dont-save" ? .hide(id: id) : .seen(id: id))
    }
    dismiss()
  }
}
