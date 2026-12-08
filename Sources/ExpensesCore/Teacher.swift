import Foundation

/// "What is this?": a rule made from one notification and what it would do, over the texts of the
/// last read. One per read; the apps hand it to the window.
@MainActor
public final class Teacher {
  private let previewer: Previewer

  public init(loaded: Loaded) {
    previewer = Previewer(loaded: loaded)
  }

  /// An amount in a notification's body: `at` is where it starts (what `suggest` takes).
  public typealias Amount = NoteAmount
  /// Where the merchant is: the title, or a body line counted from 0.
  public typealias MerchantPick = Rules.MerchantPlace

  public func amounts(in push: Push) -> [Amount] {
    Rules.amounts(in: push.note)
  }

  public func suggest(_ push: Push, kind: String, id: String, amount: Int?, merchant: MerchantPick?) -> Rule? {
    Rules.suggest(push.note, kind: kind, id: id, amount: amount, merchant: merchant)
  }

  /// One full reparse (three for the first): seconds on an iPhone, so never on the main thread.
  public func preview(_ rule: Rule) async -> RulePreview? {
    await previewer.preview(rule)
  }
}

/// Runs previews one at a time, off the main thread. What the files give without the rule is
/// worked out on the first preview (not when the read makes the Teacher, on the main thread) and
/// kept for the next ones.
actor Previewer {
  private let loaded: Loaded
  private var previewer: RulePreviewer?

  init(loaded: Loaded) {
    self.loaded = loaded
  }

  /// nil: the asking task was cancelled while this waited its turn (a newer rule replaced it).
  func preview(_ rule: Rule) -> RulePreview? {
    guard !Task.isCancelled else { return nil }
    let previewer = previewer ?? RulePreviewer(data: loaded.data, edits: loaded.edits, rules: loaded.rules)
    self.previewer = previewer
    return previewer.preview(rule)
  }
}

extension Push {
  /// What rules read: the app, the title and the body.
  var note: Note { Note(app: app, title: title, body: body) }
}
