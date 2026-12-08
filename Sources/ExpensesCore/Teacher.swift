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

  /// Two full reparses: seconds on an iPhone, so never on the main thread.
  public func preview(_ rule: Rule) async -> RulePreview? {
    await previewer.preview(rule)
  }
}

/// Runs previews one at a time, off the main thread.
actor Previewer {
  private let loaded: Loaded

  init(loaded: Loaded) {
    self.loaded = loaded
  }

  func preview(_ rule: Rule) -> RulePreview {
    Reparse.preview(rule, data: loaded.data, edits: loaded.edits, rules: loaded.rules)
  }
}

extension Push {
  /// What rules read: the app, the title and the body.
  var note: Note { Note(app: app, title: title, body: body) }
}
