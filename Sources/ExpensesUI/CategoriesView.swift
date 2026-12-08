import Charts
import ExpensesCore
import SwiftUI

/// The Categories tab: what each category took in a month, most first, against the month before,
/// with the month as a ring; categories with nothing that month folded away. Reorder (the
/// pickers' order) is its own mode, so the tab shows spending, not management (owner
/// 2026-12-08). Add one. A category opens its screen: twelve months, its shops,
/// its editor. Every change is a correction line, like a payment's category, so it reaches the
/// other device and changes nothing written before.
struct CategoriesView: View {
  let feed: Feed
  let now: Date
  let calendar: Calendar
  @State private var month: Month
  @State private var adding = false
  /// Reorder mode: the owner's order, dragged; else the month's spending, most first.
  @State private var ordering = false

  init(feed: Feed, now: Date, calendar: Calendar) {
    self.feed = feed
    self.now = now
    self.calendar = calendar
    _month = State(initialValue: Month(now, calendar: calendar))
  }

  var body: some View {
    let shown = Ledger.payments(feed.pushes(in: month, calendar: calendar))
    let totals = Dictionary(uniqueKeysWithValues: Ledger.byCategory(shown).map { ($0.category, $0) })
    let before = Dictionary(uniqueKeysWithValues: Ledger.byCategory(Ledger.payments(feed.pushes(in: month.previous, calendar: calendar)))
      .map { ($0.category, $0.value) })
    let all = Ledger.total(shown)
    let named = feed.categoryList.filter { $0.name != "other" }
    // Spending first, the most first, Other among them (and any category the list does not have
    // yet: the ring counts it, so must a row); the rest in the owner's order.
    let names = named.map(\.name) + ["other"]
    let spent = (names + totals.keys.filter { !names.contains($0) }.sorted()).filter { (totals[$0]?.value ?? 0) != 0 }
      .sorted { (totals[$0]?.value ?? 0) > (totals[$1]?.value ?? 0) }
    let idle = names.filter { (totals[$0]?.value ?? 0) == 0 }
    List {
      Section {
        HStack {
          MonthPicker(month: $month, totals: feed.totals(calendar: calendar), now: now, calendar: calendar)
          Spacer()
          if ordering || all <= 0 { Text(Money.text(all)).font(.title.bold().monospacedDigit()) }
        }
        .listRowSeparator(.hidden)
        if !ordering, all > 0 {
          ring(spent.map { ($0, totals[$0]?.value ?? 0) }.filter { $0.1 > 0 }, all: all)
            .listRowSeparator(.hidden)
        }
      }
      if ordering {
        Section {
          ForEach(named) { category in
            link(category.name, totals[category.name], before[category.name], all)
          }
          .onMove { from, to in
            var names = named.map(\.name)
            names.move(fromOffsets: from, toOffset: to)
            feed.apply(.orderCategories(names))
          }
        } footer: {
          Text("Drag to reorder; the pickers follow. No category: Other.")
        }
      } else {
        Section {
          ForEach(spent, id: \.self) { name in link(name, totals[name], before[name], all) }
        }
        if !idle.isEmpty {
          Section {
            DisclosureGroup("Nothing spent (\(idle.count))") {
              ForEach(idle, id: \.self) { name in link(name, totals[name], before[name], all) }
            }
          }
        }
      }
    }
    #if os(iOS)
    .environment(\.editMode, .constant(ordering ? .active : .inactive))
    #endif
    .navigationTitle("Categories")
    .environment(\.categoryLooks, feed.looks)
    .toolbar {
      ToolbarItem(placement: .secondaryAction) {
        Button(ordering ? "Done" : "Reorder") { withAnimation(.snappy) { ordering.toggle() } }
          .disabled(!feed.canCorrect)
      }
      ToolbarItem(placement: .primaryAction) {
        Button { adding = true } label: { Label("New Category", systemImage: "plus") }
          .disabled(!feed.canCorrect)
      }
    }
    .sheet(isPresented: $adding) { CategoryEditor(category: nil, feed: feed) }
  }

  /// One category's month: its sum, its share of the month, and how it moved from the month before.
  private func link(_ name: String, _ total: CategoryTotal?, _ before: Double?, _ all: Double) -> some View {
    let value = total?.value ?? 0
    let style = CategoryStyle(name, look: feed.looks[name])
    return NavigationLink {
      CategoryView(feed: feed, name: name, month: month, now: now, calendar: calendar)
    } label: {
      HStack(spacing: 10) {
        CategoryIcon(category: name)
        VStack(alignment: .leading, spacing: 4) {
          HStack(alignment: .firstTextBaseline) {
            Text(name.capitalized)
            Spacer()
            Text(Money.text(value)).monospacedDigit()
          }
          HStack(alignment: .firstTextBaseline) {
            let count = total?.count ?? 0
            Text("\(count) payment\(count == 1 ? "" : "s")")
            Spacer()
            if let change = CategoriesView.change(value, before: before) { Text(change) }
          }
          .font(.caption).foregroundStyle(.secondary)
          // Its share of the month, in its colour (a ProgressView's tint is ignored on the Mac).
          let share = all > 0 ? max(0, min(1, value / all)) : 0
          Capsule().fill(Color.secondary.opacity(0.15)).frame(height: 4)
            .overlay(alignment: .leading) {
              GeometryReader { size in Capsule().fill(style.color).frame(width: size.size.width * share) }
            }
        }
      }
      .padding(.vertical, 2)
    }
  }

  /// The month as a ring, one arc per category in its colour, the total in the middle.
  private func ring(_ parts: [(String, Double)], all: Double) -> some View {
    Chart(parts, id: \.0) { name, value in
      SectorMark(angle: .value("Spent", value), innerRadius: .ratio(0.68), angularInset: 1.5)
        .cornerRadius(3)
        .foregroundStyle(CategoryStyle(name, look: feed.looks[name]).color)
        .accessibilityLabel(name.capitalized)
        .accessibilityValue(Money.text(value))
    }
    .chartLegend(.hidden)
    .chartBackground { _ in
      VStack(spacing: 0) {
        Text(Money.text(all)).font(.title2.bold().monospacedDigit())
          .contentTransition(.numericText(value: all))
        Text("spent").font(.caption).foregroundStyle(.secondary)
      }
    }
    .animation(.snappy, value: all)
    .frame(height: 190)
    .padding(.vertical, 6)
  }

  /// "+12% vs last month", nil when the month before had nothing to compare with.
  static func change(_ value: Double, before: Double?) -> String? {
    guard let before, before > 0 else { return nil }
    let percent = Int(((value - before) / before * 100).rounded())
    return percent == 0 ? "same as month before" : "\(percent > 0 ? "+" : "−")\(abs(percent))% vs month before"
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
        Text("\(Dates.monthName(month, calendar: calendar)): \(Money.text(Ledger.total(inMonth)))")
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
          NavigationLink {
            ShopView(feed: feed, key: shop.key, now: now, calendar: calendar)
          } label: {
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
            NavigationLink {
              PaymentView(feed: feed, original: push, now: now, calendar: calendar)
            } label: {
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
                Button(role: .destructive) { removing = merchant } label: {
                  Image(systemName: "minus.circle.fill")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.red)
                // The shop itself: its payments, its category.
                NavigationLink {
                  ShopView(feed: feed, key: merchant, now: .now, calendar: .current)
                } label: {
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
