import ExpensesCore
import Foundation
import SwiftUI
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Categories for shops that have none, from Apple's on-device model: only where it is there
/// (owner, 2026-12-08: no fallback for now), and only as suggestions the owner approves; each
/// approved one is a merchant correction ("every <shop>"). Nothing leaves the device.
enum CategorySuggestions {
  /// Shops per request: the names and the answer fit the model's context with room to spare.
  static let batch = 15
  /// What the model answers when no category fits, or it is not sure.
  static let none = "none"

  /// The categories a shop can be given: the owner's, without the ones the bank's own operations
  /// carry (a shop is never a transfer, a fee or cash).
  static func choices(_ categories: [String]) -> [String] {
    categories.filter { !["other", "transfers", "fees", "cash"].contains($0) }
  }

  /// Shops the owner already gave a category, as examples of what each category holds: the few
  /// with the most payments per category.
  static func examples(_ pushes: [Push], perCategory: Int = 4) -> [(name: String, category: String)] {
    let given = Ledger.payments(pushes).filter { $0.kind == nil && !($0.category ?? "").isEmpty && $0.recurring != nil && $0.transfer != true }
    // A shop is its payments, newest first: its name as printed last, its category.
    let shops = Dictionary(grouping: given) { $0.recurring! }.values.map(Ledger.newestFirst)
    return Dictionary(grouping: shops) { $0[0].category! }.sorted { $0.key < $1.key }.flatMap { category, list in
      list.sorted { ($0.count, $0[0].merchant ?? "") > ($1.count, $1[0].merchant ?? "") }
        .prefix(perCategory).map { (name: $0[0].merchant ?? $0[0].recurring!, category: category) }
    }
  }

  /// The model's pick for each shop of `shops` (by key); a shop it left at "none" is not there.
  static func ask(_ shops: [Ledger.Shop], categories: [String], examples: [(name: String, category: String)] = []) async -> [String: String] {
    #if canImport(FoundationModels)
    guard #available(macOS 26, iOS 26, *), ModelSuggestion.isAvailable, !shops.isEmpty, !categories.isEmpty else { return [:] }
    let names = Dictionary(uniqueKeysWithValues: shops.enumerated().map { ("shop\($0.offset + 1)", $0.element) })
    let schema = DynamicGenerationSchema(name: "Categories", properties: names.keys.sorted().map { property in
      DynamicGenerationSchema.Property(
        name: property,
        description: names[property]!.name,
        schema: DynamicGenerationSchema(name: property, anyOf: categories + [none])
      )
    })
    let session = LanguageModelSession(instructions: """
      You sort the shops a person paid at into spending categories. The names come from bank \
      cards in Kazakhstan, often with the city and the country at the end (ALMATY KZ) or a legal \
      form (TOO, IP). Pick the category the shop's business belongs to: cafés, restaurants, \
      coffee, groceries and food delivery are food; taxis, fuel, parking and transit are transport. \
      Answer \(none) when the name does not tell what the shop sells.
      """)
    let list = names.keys.sorted { $0.count != $1.count ? $0.count < $1.count : $0 < $1 }
      .map { "\($0): \(names[$0]!.name)" }.joined(separator: "\n")
    let known = examples.filter { categories.contains($0.category) }.map { "\($0.name) -> \($0.category)" }.joined(separator: "\n")
    let prompt = "Categories: \(categories.joined(separator: ", "))\n"
      + (known.isEmpty ? "" : "Shops this person already sorted:\n\(known)\n")
      + "Sort these:\n\(list)"
    do {
      let generation = try GenerationSchema(root: schema, dependencies: [])
      let content = try await session.respond(to: prompt, schema: generation).content
      var picks: [String: String] = [:]
      for (property, shop) in names {
        if let value = try? content.value(String.self, forProperty: property), value != none, categories.contains(value) {
          picks[shop.key] = value
        }
      }
      return picks
    } catch {
      return [:]
    }
    #else
    return [:]
    #endif
  }
}

/// Settings → Categories → Suggest Categories: shops without a category, most spent first, asked
/// of the model a batch at a time; every suggestion shows as it comes, checked, its category
/// changeable. Apply writes "every <shop>" for the checked ones; the rest is left as it was.
struct CategorySuggestionsView: View {
  let feed: Feed
  @Environment(\.dismiss) private var dismiss
  @State private var shops: [Ledger.Shop] = []
  @State private var picks: [String: String] = [:]
  @State private var skipped: Set<String> = []
  @State private var asked = 0

  var body: some View {
    NavigationStack {
      List {
        Section {
          if asked < shops.count {
            ProgressView(value: Double(asked), total: Double(max(shops.count, 1))) {
              Text("Asking Apple Intelligence: \(asked) of \(shops.count) shops")
            }
          } else {
            Text("\(picks.count) of \(shops.count) shops got a suggestion.")
          }
        } footer: {
          Text("Runs on this device. Each checked shop gets its category for every payment, past and future.")
        }
        Section {
          ForEach(shops.filter { picks[$0.key] != nil }) { shop in
            row(shop)
          }
        }
      }
      .navigationTitle("Suggest Categories")
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Apply \(chosen.count)") {
            feed.apply(chosen.map { Correction.merchantCategory(merchant: $0.key, value: $0.value) })
            dismiss()
          }
          .disabled(chosen.isEmpty || !feed.canCorrect)
        }
      }
      .environment(\.categoryLooks, feed.looks)
      .task { await suggest() }
    }
    #if os(macOS)
    .frame(minWidth: 520, minHeight: 560)
    #endif
  }

  private var chosen: [String: String] { picks.filter { !skipped.contains($0.key) } }

  private func row(_ shop: Ledger.Shop) -> some View {
    HStack(spacing: 10) {
      Toggle("", isOn: Binding(get: { !skipped.contains(shop.key) }, set: { on in
        if on { skipped.remove(shop.key) } else { skipped.insert(shop.key) }
      }))
      .labelsHidden()
      VStack(alignment: .leading, spacing: 2) {
        Text(shop.name).lineLimit(1)
        Text("\(shop.count) payment\(shop.count == 1 ? "" : "s") · \(Money.text(shop.total))")
          .font(.caption).foregroundStyle(.secondary)
      }
      Spacer()
      Picker("Category", selection: Binding(get: { picks[shop.key] ?? "" }, set: { picks[shop.key] = $0 })) {
        ForEach(CategorySuggestions.choices(feed.categories), id: \.self) { name in
          Label(name.capitalized, systemImage: feed.looks[name]?.symbol ?? "tag").tag(name)
        }
      }
      .labelsHidden()
      .fixedSize()
    }
  }

  /// A batch at a time, so suggestions show while the rest are asked; leaving the sheet stops it.
  private func suggest() async {
    shops = Ledger.uncategorized(feed.pushes)
    let categories = CategorySuggestions.choices(feed.categories)
    let examples = CategorySuggestions.examples(feed.pushes)
    var start = 0
    while start < shops.count, !Task.isCancelled {
      let part = Array(shops[start..<min(start + CategorySuggestions.batch, shops.count)])
      let answer = await CategorySuggestions.ask(part, categories: categories, examples: examples)
      picks.merge(answer) { old, _ in old }
      start += part.count
      asked = start
    }
  }
}
