import ExpensesCore
import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// What Apple's on-device model makes of a notification no rule reads, as the "What Is This?"
/// sheet's picks: a helper the user confirms, never required. Nothing leaves the device. nil where
/// the model is not there (device not eligible, Apple Intelligence off, model not ready, macOS 15).
///
/// It decides only what it does well (checked 2026-12-07 on the built-in examples and 15 real
/// unhandled notifications): money moved or not (every real advert right), and which amount and
/// merchant (never the balance). Which money kind (payment, refund, own move…) it got right about
/// half the time, so that stays the sheet's guess and the user's pick.
struct ModelSuggestion: Equatable {
  /// "ignore" for an advert; nil: money, the kind stays as guessed.
  var kind: String?
  var amount: Int?
  var merchant: Teacher.MerchantPick?

  /// The model's free text mapped onto what the sheet offers: one of the amounts the parser found
  /// (by value, else by text), the body line or title the merchant is on. Money with no amount the
  /// text holds (the model made one up) is no suggestion.
  static func picks(money: Bool, amountText: String, merchantText: String, push: Push, amounts: [Teacher.Amount]) -> ModelSuggestion? {
    guard money else { return ModelSuggestion(kind: "ignore") }
    let digits = amountText.filter { $0.isNumber || $0 == "," || $0 == "." }.replacingOccurrences(of: ",", with: ".")
    let value = Double(digits)
    let trimmed = amountText.trimmingCharacters(in: .whitespaces)
    guard let amount = amounts.first(where: { value != nil && abs($0.value - value!) < 0.005 })
      ?? amounts.first(where: { !trimmed.isEmpty && ($0.text.contains(trimmed) || trimmed.contains($0.text)) }) else { return nil }
    let name = merchantText.trimmingCharacters(in: .whitespaces).lowercased()
    let lines = push.body.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
    let merchant: Teacher.MerchantPick? = name.isEmpty ? nil
      : lines.firstIndex(of: name).map { .line($0) }
      ?? lines.firstIndex { $0.contains(name) }.map { .line($0) }
      ?? (push.title.lowercased().contains(name) ? .title : nil)
    return ModelSuggestion(amount: amount.at, merchant: merchant)
  }

  static var isAvailable: Bool {
    #if canImport(FoundationModels)
    if #available(macOS 26, iOS 26, *) { return SystemLanguageModel.default.isAvailable }
    #endif
    return false
  }

  /// Asks the model; nil when it is not there or answers nothing usable.
  static func ask(_ push: Push, amounts: [Teacher.Amount]) async -> ModelSuggestion? {
    #if canImport(FoundationModels)
    guard #available(macOS 26, iOS 26, *), isAvailable else { return nil }
    let session = LanguageModelSession(instructions: """
      You read one notification of a banking or shopping app and say what it is. Copy the amount \
      and the merchant exactly as they are written. The amount is the money that moved, never the \
      balance left (Доступно, Available, Баланс, Остаток). Money moved only when the text says it \
      was paid, bought, sent, received, charged or refunded; prices, discounts, bonuses, offers and \
      percentages in adverts are advert, and so is a reaction, comment or reminder about an earlier payment.
      """)
    let prompt = "App: \(push.app)\nTitle: \(push.title)\nText:\n\(push.body)"
    guard let reading = try? await session.respond(to: prompt, generating: NotificationReading.self).content else { return nil }
    return picks(money: reading.kind == .money, amountText: reading.amount, merchantText: reading.merchant, push: push, amounts: amounts)
    #else
    return nil
    #endif
  }
}

#if canImport(FoundationModels)
@available(macOS 26, iOS 26, *)
@Generable
struct NotificationReading {
  @Guide(description: """
    money: the text says the user's money moved (paid, bought, charged, sent, received, refunded, \
    topped up). advert: news, offers, discounts, cashback, bonuses, reactions, reminders, order \
    updates, codes: anything else.
    """)
  var kind: NotificationKind
  @Guide(description: "The amount that moved, as written, with its currency sign; empty when none")
  var amount: String
  @Guide(description: "The shop, service or person paid or paying, as written; empty when none")
  var merchant: String
}

@available(macOS 26, iOS 26, *)
@Generable
enum NotificationKind {
  case money, advert
}
#endif
