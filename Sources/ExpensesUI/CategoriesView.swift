import Charts
import ExpensesCore
import SwiftUI

/// Settings → Categories: managing them, apart from what was spent (owner 2026-12-09: the
/// Categories tab showed the month Spending already shows). The owner's order (the pickers
/// follow it), each one's editor, a new one, and every shop still without one.
struct CategoriesSettings: View {
  let feed: Feed
  @State private var editing: ExpenseCategory?
  @State private var adding = false
  @State private var sorting = false

  var body: some View {
    let named = feed.categoryList.filter { $0.name != "other" }
    let open = feed.uncategorized.count
    List {
      Section {
        ForEach(named) { category in
          Button { editing = category } label: {
            HStack(spacing: 10) {
              CategoryIcon(category: category.name)
              Text(category.name.capitalized).foregroundStyle(.primary)
              Spacer()
              let shops = category.merchants?.count ?? 0
              if shops > 0 { Text("\(shops) shop\(shops == 1 ? "" : "s")").font(.caption).foregroundStyle(.secondary) }
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .disabled(!feed.canCorrect)
        }
        .onMove { from, to in
          var names = named.map(\.name)
          names.move(fromOffsets: from, toOffset: to)
          feed.apply(.orderCategories(names))
        }
        Button { adding = true } label: { Label("New Category", systemImage: "plus") }
          .buttonStyle(.borderless)
          .disabled(!feed.canCorrect)
      } footer: {
        Text("The pickers follow this order. A payment with no category is in Other.")
      }
      if open > 0 {
        // Every shop without a category, the whole history, ten at a time (new ones come up on
        // Spending's To Review card); with Apple Intelligence each comes with a suggestion.
        Section {
          Button("Sort All \(open) Shop\(open == 1 ? "" : "s") Without a Category…") { sorting = true }
            .disabled(!feed.canCorrect)
        }
      }
    }
    .navigationTitle("Categories")
    .environment(\.categoryLooks, feed.looks)
    #if os(iOS)
    .toolbar { EditButton().disabled(!feed.canCorrect) }
    #endif
    .sheet(item: $editing) { CategoryEditor(category: $0, feed: feed) }
    .sheet(isPresented: $adding) { CategoryEditor(category: nil, feed: feed) }
    .sheet(isPresented: $sorting) { CategorySuggestionsView(feed: feed) }
  }
}

/// One category: twelve months up to the one picked, the month's shops (each opens its
/// payments), the payments with no shop (transfers, typed ones), its editor. Other also offers
/// Suggest Categories where Apple Intelligence is.
struct CategoryView: View {
  let feed: Feed
  let name: String
  let month: Month
  let now: Date
  let calendar: Calendar
  @State private var editing: ExpenseCategory?
  @State private var suggesting = false
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    let byMonth = feed.categoryMonths(name, calendar: calendar)
    let year = (0..<12).reversed().map { back in (0..<back).reduce(month) { m, _ in m.previous } }
    let inMonth = Ledger.payments(feed.pushes(in: month, calendar: calendar)).filter { $0.shownCategory == name }
    let shops = Ledger.shops(inMonth)
    let loose = Ledger.newestFirst(inMonth.filter { $0.kind != nil || ($0.recurring ?? "").isEmpty })
    let style = CategoryStyle(name, look: feed.looks[name])
    List {
      Section {
        Chart(year, id: \.self) { item in
          BarMark(x: .value("Month", item.start(calendar: calendar), unit: .month), y: .value("Spent", byMonth[item] ?? 0))
            .foregroundStyle(item == month ? style.color : style.color.opacity(0.35))
        }
        .chartXAxis {
          AxisMarks(values: .stride(by: .month, count: 2)) { _ in AxisValueLabel(format: .dateTime.month(.abbreviated)) }
        }
        .frame(height: 160)
        .padding(.vertical, 4)
      } footer: {
        let spent = Ledger.total(inMonth)
        let change = CategoryView.change(spent, before: byMonth[month.previous]).map { " · \($0)" } ?? ""
        Text("\(Dates.monthName(month, calendar: calendar)): \(Money.text(spent))\(change)")
      }
      if name == "other" {
        let open = feed.uncategorized.count
        if open > 0 {
          // Every shop without a category, the whole history, ten at a time (new ones come up on
          // Payments' To Review card); with Apple Intelligence each comes with a suggestion.
          Section {
            Button("Sort All \(open) Shop\(open == 1 ? "" : "s")…") { suggesting = true }
              .disabled(!feed.canCorrect)
          }
        }
      }
      Section("Shops") {
        if shops.isEmpty, loose.isEmpty { Text("Nothing in \(Dates.monthName(month, calendar: calendar))").foregroundStyle(.secondary) }
        ForEach(shops) { shop in
          NavigationLink(value: Route.shop(shop.key)) {
            HStack {
              Text(shop.name)
              Spacer()
              VStack(alignment: .trailing, spacing: 2) {
                Text(Money.text(shop.total)).monospacedDigit()
                Text("\(shop.count) payment\(shop.count == 1 ? "" : "s")").font(.caption).foregroundStyle(.secondary)
              }
            }
          }
        }
      }
      if !loose.isEmpty {
        Section("Other payments") {
          ForEach(loose, id: \.rowKey) { push in
            NavigationLink(value: Route.payment(push)) {
              HStack {
                Text(push.merchant.flatMap { $0.isEmpty ? nil : $0 } ?? push.title)
                Spacer()
                Text(Money.text(push.value ?? 0)).monospacedDigit()
              }
            }
          }
        }
      }
    }
    .navigationTitle(name.capitalized)
    .toolbar {
      if name != "other", feed.canCorrect {
        ToolbarItem(placement: .primaryAction) {
          Button("Edit") { editing = feed.categoryList.first { $0.name == name } ?? ExpenseCategory(name: name) }
        }
      }
    }
    .sheet(item: $editing) { CategoryEditor(category: $0, feed: feed) }
    .sheet(isPresented: $suggesting) { CategorySuggestionsView(feed: feed) }
    // Renamed, merged or deleted: the page of a name that is gone closes (it stood empty, and
    // Edit made the old name again).
    .onChange(of: feed.categories) { _, names in if !names.contains(name) { dismiss() } }
  }

  /// "+12% vs month before", nil when the month before had nothing to compare with.
  static func change(_ value: Double, before: Double?) -> String? {
    guard let before, before > 0 else { return nil }
    let percent = Int(((value - before) / before * 100).rounded())
    return percent == 0 ? "same as month before" : "\(percent > 0 ? "+" : "−")\(abs(percent))% vs month before"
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
  /// A shop about to leave this category, waiting for its confirmation.
  @State private var removing: String?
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
          if newName == "other" {
            Text("Other is there already: pick it in a payment's or shop's category list.").foregroundStyle(.orange)
          } else if merges, category == nil {
            Text("“\(newName)” is there already: pick it in a payment's or shop's category list.").foregroundStyle(.orange)
          } else if merges {
            Text("“\(newName)” exists: its payments and this one's become one category.").foregroundStyle(.orange)
          }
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
                Button(role: .destructive) { removing = merchant } label: {
                  Image(systemName: "minus.circle.fill")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.red)
                // The shop itself: its payments, its category.
                NavigationLink(value: Route.shop(merchant)) {
                  Text(merchant)
                }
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
      .routes(feed: feed, now: .now, calendar: .current)
      .confirmationDialog("Take \(removing ?? "") out of \(category?.name ?? "this category")?",
                          isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                          titleVisibility: .visible) {
        Button("Take Out", role: .destructive) {
          if let removing { feed.apply(.removeMerchantCategory(merchant: removing)) }
          removing = nil
        }
      } message: {
        Text("Its payments are left without a category.")
      }
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button(merges ? "Merge" : "Save") {
            feed.apply(changes)
            dismiss()
          }
          // A new one with a name that exists has nothing to merge: there is nothing to save.
          .disabled(newName.isEmpty || newName == "other" || !feed.canCorrect || (category == nil && merges))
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
