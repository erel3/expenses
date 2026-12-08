import ExpensesCore
import SwiftUI

/// Settings → Categories: every category with its look, payments and this month's sum; drag to
/// order (the pickers follow), add one, tap to change it. Every change is a correction line, like
/// a payment's category, so it reaches the other device and changes nothing written before.
struct CategoriesView: View {
  let feed: Feed
  let now: Date
  let calendar: Calendar
  @State private var editing: ExpenseCategory?
  @State private var adding = false
  @State private var suggesting = false

  var body: some View {
    let payments = Ledger.payments(feed.pushes)
    let all = Dictionary(grouping: payments, by: \.shownCategory)
    let month = Month(now, calendar: calendar)
    let named = feed.categoryList.filter { $0.name != "other" }
    List {
      Section {
        ForEach(named) { category in
          Button { editing = category } label: { row(category, all[category.name] ?? [], month) }
            .buttonStyle(.plain)
        }
        .onMove { from, to in
          var names = named.map(\.name)
          names.move(fromOffsets: from, toOffset: to)
          feed.apply(.orderCategories(names))
        }
      } footer: {
        Text("Drag to change the order: the pickers follow it. Payments with no category are Other.")
      }
      Section { row(ExpenseCategory(name: "other"), all["other"] ?? [], month) }
      // Apple Intelligence only: no suggestions where the model is not there.
      if ModelSuggestion.isAvailable, !(all["other"] ?? []).isEmpty {
        Section {
          Button("Suggest Categories…") { suggesting = true }
            .disabled(!feed.canCorrect)
        } footer: {
          Text("Apple Intelligence suggests a category for each shop without one; you check them before they apply.")
        }
      }
    }
    .navigationTitle("Categories")
    .environment(\.categoryLooks, feed.looks)
    .toolbar {
      #if os(iOS)
      ToolbarItem(placement: .topBarLeading) { EditButton() }
      #endif
      ToolbarItem(placement: .primaryAction) {
        Button { adding = true } label: { Label("New Category", systemImage: "plus") }
          .disabled(!feed.canCorrect)
      }
    }
    .sheet(item: $editing) { CategoryEditor(category: $0, feed: feed) }
    .sheet(isPresented: $adding) { CategoryEditor(category: nil, feed: feed) }
    .sheet(isPresented: $suggesting) { CategorySuggestionsView(feed: feed) }
  }

  private func row(_ category: ExpenseCategory, _ payments: [Push], _ month: Month) -> some View {
    let thisMonth = payments.filter { $0.date.map { Month($0, calendar: calendar) == month } ?? false }
    return HStack(spacing: 10) {
      CategoryIcon(category: category.name)
      VStack(alignment: .leading, spacing: 2) {
        Text(category.name.capitalized)
        let rules = category.merchants.map { " · \($0.count) merchant rule\($0.count == 1 ? "" : "s")" } ?? ""
        Text("\(payments.count) payment\(payments.count == 1 ? "" : "s")\(rules)")
          .font(.caption).foregroundStyle(.secondary)
      }
      Spacer()
      Text(Money.text(Ledger.total(thisMonth))).monospacedDigit().foregroundStyle(.secondary)
    }
    .contentShape(Rectangle())
  }
}

/// One category: its name (a name that exists merges the two), glyph, colour and merchant rules;
/// or a new one.
struct CategoryEditor: View {
  let category: ExpenseCategory?
  let feed: Feed
  @State private var name: String
  @State private var symbol: String
  @State private var color: String
  @State private var deleting = false
  @Environment(\.dismiss) private var dismiss

  init(category: ExpenseCategory?, feed: Feed) {
    self.category = category
    self.feed = feed
    let style = CategoryStyle(category?.name ?? "", look: category)
    _name = State(initialValue: category?.name ?? "")
    _symbol = State(initialValue: category?.symbol ?? style.symbol)
    _color = State(initialValue: category?.color ?? CategoryStyle.palette.first { $0.color == style.color }?.name ?? "orange")
  }

  private var newName: String { name.trimmingCharacters(in: .whitespaces).lowercased() }
  private var merges: Bool { newName != category?.name && feed.categories.contains(newName) }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          HStack(spacing: 12) {
            CategoryIcon(category: newName, size: 36)
              .environment(\.categoryLooks, [newName: ExpenseCategory(name: newName, symbol: symbol, color: color)])
            TextField("Name", text: $name)
          }
        } footer: {
          if merges { Text("“\(newName)” exists: its payments and this one's become one category.").foregroundStyle(.orange) }
        }
        Section("Icon") {
          LazyVGrid(columns: [GridItem(.adaptive(minimum: 36))], spacing: 10) {
            ForEach(CategoryStyle.symbols, id: \.self) { glyph in
              Button { symbol = glyph } label: {
                Image(systemName: glyph)
                  .frame(width: 34, height: 34)
                  .background(Circle().fill(glyph == symbol ? Color.accentColor.opacity(0.25) : .clear))
              }
              .buttonStyle(.plain)
            }
          }
        }
        Section("Colour") {
          LazyVGrid(columns: [GridItem(.adaptive(minimum: 30))], spacing: 10) {
            ForEach(CategoryStyle.palette, id: \.name) { swatch in
              Button { color = swatch.name } label: {
                Circle().fill(swatch.color.gradient).frame(width: 26, height: 26)
                  .overlay(Circle().strokeBorder(.primary, lineWidth: swatch.name == color ? 2 : 0).padding(-3))
              }
              .buttonStyle(.plain)
            }
          }
        }
        if let merchants = category?.merchants, !merchants.isEmpty {
          Section {
            ForEach(merchants, id: \.self) { merchant in
              HStack {
                Text(merchant)
                Spacer()
                Button(role: .destructive) { feed.apply(.removeMerchantCategory(merchant: merchant)) } label: {
                  Image(systemName: "minus.circle.fill")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.red)
              }
            }
          } header: {
            Text("Every payment of")
          } footer: {
            Text("Made with “Category for every …” on a payment. Taking one away leaves those payments without it.")
          }
        }
        if let category {
          Section {
            Button("Delete Category…", role: .destructive) { deleting = true }
          } footer: {
            Text("To move its payments to another category instead, give it that category's name.")
          }
          .confirmationDialog("Delete “\(category.name)”?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
              feed.apply(.deleteCategory(name: category.name))
              dismiss()
            }
          } message: {
            Text("Its payments get their merchant's category, or none.")
          }
        }
      }
      .formStyle(.grouped)
      .navigationTitle(category == nil ? "New Category" : "Category")
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button(merges ? "Merge" : "Save") {
            feed.apply(changes)
            dismiss()
          }
          .disabled(newName.isEmpty || newName == "other" || !feed.canCorrect)
        }
      }
    }
    #if os(macOS)
    .frame(minWidth: 420, idealWidth: 460, minHeight: 520, idealHeight: 620)
    #endif
  }

  /// A rename first (it carries the old look along), then the look, unless merging: the category
  /// merged into keeps its own.
  private var changes: [Correction] {
    var out: [Correction] = []
    if let category, category.name != newName { out.append(.renameCategory(name: category.name, to: newName)) }
    if !merges, category == nil || symbol != category?.symbol || color != category?.color || category?.name != newName {
      out.append(.categoryStyle(name: newName, symbol: symbol, color: color))
    }
    return out
  }
}
