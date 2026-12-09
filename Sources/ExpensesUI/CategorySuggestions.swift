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
  /// Shops per request and per page of the sheet: few enough to check one by one (owner,
  /// 2026-12-08: one Apply for hundreds is too easy to get wrong).
  static let batch = 10
  /// What the model answers when no category fits, or it is not sure.
  static let none = "none"

  /// The categories a shop can be given: the owner's, without the ones the bank's own operations
  /// carry (a shop is never a transfer, a fee or cash).
  static func choices(_ categories: [String]) -> [String] {
    categories.filter { !["other", "transfers", "fees", "cash"].contains($0) }
  }

  /// Shops not seen yet first, the ones passed over on an earlier page last, each part most
  /// spent first as it was.
  static func order(_ shops: [Ledger.Shop], skipped: Set<String>) -> [Ledger.Shop] {
    shops.filter { !skipped.contains($0.key) } + shops.filter { skipped.contains($0.key) }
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
    // shop01…shop10: the fields sort as text in the schema, so they must sort the same as the
    // list the prompt gives (shop10 once came between shop1 and shop2).
    let names = Dictionary(uniqueKeysWithValues: shops.enumerated().map { (String(format: "shop%02d", $0.offset + 1), $0.element) })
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
    let list = names.keys.sorted().map { "\($0): \(names[$0]!.name)" }.joined(separator: "\n")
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

/// Settings → Categories → Suggest Categories: shops without a category, most spent first, ten
/// at a time (owner, 2026-12-08). Each shows its whole name, its payments (tap: the shop's screen)
/// and the model's category, changeable, checked; "Apply and Next" writes "every <shop>" for this
/// page's checked ones only, "Skip" goes on without writing. A page's shops left without a
/// category are remembered on this device and come last next time. The model asks the page shown
/// and the next one ahead.
struct CategorySuggestionsView: View {
  let feed: Feed
  /// These shops only (Payments' To Review card); nil: every shop without a category.
  var only: [Ledger.Shop]?
  @Environment(\.dismiss) private var dismiss
  @State private var shops: [Ledger.Shop] = []
  @State private var examples: [(name: String, category: String)] = []
  /// The model's picks, then the owner's changes, by shop key.
  @State private var picks: [String: String] = [:]
  @State private var unchecked: Set<String> = []
  /// The first shop of the page shown.
  @State private var start = 0
  /// Pages (by first shop) the model was asked for.
  @State private var asked: Set<Int> = []
  @State private var loaded = false
  /// Shops passed over (skipped or left unchecked), by key, one per line: last on the next visit.
  @AppStorage("skippedShops") private var skippedText = ""

  var body: some View {
    NavigationStack {
      List {
        Section {
          if !loaded {
            ProgressView("Finding shops…")
          } else if page.isEmpty {
            Text(shops.isEmpty ? "Every shop has a category." : "That was the last of \(shops.count) shops.")
          } else {
            HStack {
              Text("Shops \(start + 1)–\(start + page.count) of \(shops.count)").font(.headline)
              Spacer()
              if !asked.contains(start) || thinking { ProgressView().controlSize(.small) }
            }
          }
        } footer: {
          Text((ModelSuggestion.isAvailable ? "Apple Intelligence on this device. " : "")
               + "A checked shop gets its category for every payment, past and future.")
        }
        ForEach(page) { shop in
          Section { row(shop) }
        }
      }
      .navigationTitle(ModelSuggestion.isAvailable ? "Suggest Categories" : "Sort Shops")
      .routes(feed: feed, now: .now, calendar: .current)
      #if os(iOS)
      .navigationBarTitleDisplayMode(.inline)
      #endif
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
      }
      .safeAreaInset(edge: .bottom) {
        if !page.isEmpty {
          HStack {
            Button("Skip") { next(applying: [:]) }
              .buttonStyle(.bordered)
            Spacer()
            Button(chosen.isEmpty ? "Next" : "Apply \(chosen.count) and Next") { next(applying: chosen) }
            .buttonStyle(.borderedProminent)
            .disabled(!feed.canCorrect)
          }
          .padding()
          .background(.bar)
        }
      }
      .environment(\.categoryLooks, feed.looks)
      .task {
        // Once per sheet: the task runs again each time a shop's screen is closed, and a list
        // built anew (applied shops gone, skipped ones last) put other shops under the same page.
        guard !loaded else { return }
        shops = only ?? CategorySuggestions.order(feed.uncategorized, skipped: skipped)
        examples = CategorySuggestions.examples(feed.pushes)
        loaded = true
      }
      .task(id: "\(loaded)-\(start)") {
        guard loaded else { return }
        await ask(start)
        await ask(start + CategorySuggestions.batch)
      }
    }
    #if os(macOS)
    .frame(minWidth: 520, minHeight: 600)
    #endif
  }

  private var page: [Ledger.Shop] { Array(shops.dropFirst(start).prefix(CategorySuggestions.batch)) }
  private var thinking: Bool { !asked.contains(start + CategorySuggestions.batch) && start + CategorySuggestions.batch < shops.count }

  private var skipped: Set<String> { Set(skippedText.split(separator: "\n").map(String.init)) }

  /// Writes the page's chosen categories, remembers the rest as passed over, shows the next page.
  /// What the owner approved becomes an example for the pages still to be asked.
  private func next(applying chosen: [String: String]) {
    if !chosen.isEmpty { feed.apply(chosen.map { Correction.merchantCategory(merchant: $0.key, value: $0.value) }) }
    examples += page.compactMap { shop in chosen[shop.key].map { (name: shop.name, category: $0) } }
    let passed = page.map(\.key).filter { chosen[$0] == nil }
    if !feed.isSample { skippedText = skipped.union(passed).subtracting(chosen.keys).sorted().joined(separator: "\n") }
    start += page.count
  }

  /// This page's checked shops that have a category (and still need one).
  private var chosen: [String: String] {
    let open = stillOpen
    return Dictionary(uniqueKeysWithValues: page.compactMap { shop in
      guard open.contains(shop.key) else { return nil }
      return picks[shop.key].flatMap { unchecked.contains(shop.key) ? nil : (shop.key, $0) }
    })
  }

  /// Shops still without a category now. The sheet's list is made once (so a page never changes
  /// under the owner), but "every GLOVO" applied on one page also covers "GLOVO ALMATY…" on a
  /// later one: such a shop shows the category it got instead of a suggestion.
  private var stillOpen: Set<String> { Set(feed.uncategorized.map(\.key)) }

  @ViewBuilder private func row(_ shop: Ledger.Shop) -> some View {
    if !stillOpen.contains(shop.key) {
      HStack {
        Text(shop.name).fixedSize(horizontal: false, vertical: true)
        Spacer()
        let category = feed.history(of: shop.key).first?.shownCategory ?? "other"
        Label(category.capitalized, systemImage: CategoryStyle(category, look: feed.looks[category]).symbol)
          .font(.callout).foregroundStyle(.secondary)
      }
    } else {
      suggestionRow(shop)
    }
  }

  private func suggestionRow(_ shop: Ledger.Shop) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      NavigationLink(value: Route.shop(shop.key)) {
        VStack(alignment: .leading, spacing: 2) {
          Text(shop.name).fixedSize(horizontal: false, vertical: true)
          Text("\(shop.count) payment\(shop.count == 1 ? "" : "s") · \(Money.text(shop.total))")
            .font(.caption).foregroundStyle(.secondary)
        }
      }
      HStack {
        Toggle("Apply", isOn: Binding(get: { picks[shop.key] != nil && !unchecked.contains(shop.key) }, set: { on in
          if on { unchecked.remove(shop.key) } else { unchecked.insert(shop.key) }
        }))
        .disabled(picks[shop.key] == nil)
        .fixedSize()
        Spacer()
        Picker("Category", selection: Binding(get: { picks[shop.key] ?? "" }, set: { value in
          picks[shop.key] = value.isEmpty ? nil : value
          unchecked.remove(shop.key)
        })) {
          if picks[shop.key] == nil {
            Text(!ModelSuggestion.isAvailable ? "Category" : asked.contains(start) ? "No suggestion" : "Asking…").tag("")
          }
          // Every category (the model is asked only among the owner's); Other: a shop nobody can
          // sort, put there on purpose, stops being asked about.
          ForEach(feed.categories, id: \.self) { name in
            Label(name.capitalized, systemImage: CategoryStyle(name, look: feed.looks[name]).symbol).tag(name)
          }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .fixedSize()
      }
      .buttonStyle(.borderless) // the toggle and the menu are their own taps, not the row's link
    }
    .padding(.vertical, 2)
  }

  /// The model's picks for the page starting at `first`, once; the owner's picks stay.
  private func ask(_ first: Int) async {
    guard first < shops.count, !asked.contains(first) else { return }
    let part = Array(shops.dropFirst(first).prefix(CategorySuggestions.batch))
    let answer = await CategorySuggestions.ask(part, categories: CategorySuggestions.choices(feed.categories), examples: examples)
    guard !Task.isCancelled else { return }
    picks.merge(answer) { mine, _ in mine }
    asked.insert(first)
  }
}
