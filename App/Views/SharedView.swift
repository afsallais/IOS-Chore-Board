import SwiftUI
import ChoreCore

/// Things the household buys and pays for together.
struct SharedView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        if model.config.people.isEmpty { NoBoard() } else {
            NavigationStack {
                Group {
                    if let problem = model.sharedProblem, isEmpty {
                        ContentUnavailableView {
                            Label("Can't load this", systemImage: "exclamationmark.icloud")
                        } description: { Text(problem) } actions: {
                            Button("Try again") { Task { await model.loadShared() } }
                        }
                    } else if isEmpty {
                        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if model.sharedPage == .shopping { ShoppingList() } else { CostsList() }
                }
                .background(Color.wall)
                .safeAreaInset(edge: .top) {
                    Picker("Show", selection: $model.sharedPage) {
                        Text("Shopping").tag(AppModel.SharedPage.shopping)
                        Text("Costs").tag(AppModel.SharedPage.costs)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16).padding(.bottom, 8)
                    .background(Color.wall)
                }
                .safeAreaInset(edge: .bottom) { UndoBar() }
                .navigationTitle(model.sharedPage == .shopping ? "Shopping list" : "Shared costs")
                .navigationBarTitleDisplayMode(.inline)
            }
            // Shopping changes while people are in the shop, so keep it fresh. Costs reload when opened.
            .task(id: "\(model.sharedPage)\(model.me ?? -1)") {
                repeat {
                    await model.loadShared()
                    try? await Task.sleep(for: .seconds(20))
                } while !Task.isCancelled && model.sharedPage == .shopping
            }
        }
    }

    private var isEmpty: Bool { model.sharedPage == .shopping ? model.shopping == nil : model.expenses == nil }
}

private struct UndoBar: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        if let undo = model.undo {
            HStack {
                Text(undo.text).foregroundStyle(Color.flapLetter).lineLimit(1)
                Spacer()
                Button("Undo") { Task { await model.performUndo() } }.fontWeight(.bold).foregroundStyle(Color.signal).frame(minHeight: 44)
            }
            .padding(.horizontal, 16)
            .background(Color.ink, in: .rect(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Color.frame) }
            .padding(12)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

// MARK: Shopping

private struct ShoppingList: View {
    @Environment(AppModel.self) private var model
    @State private var newItem = ""
    @State private var editing: ShoppingItem?
    @State private var name = ""
    @FocusState private var adding: Bool

    var body: some View {
        let all = model.shopping ?? []
        let open = all.filter { !$0.bought }, bought = all.filter(\.bought)
        List {
            Group {
                Section {
                    HStack {
                        TextField("Add an item", text: $newItem).focused($adding).submitLabel(.done).onSubmit(add)
                        Button("Add", action: add).disabled(clean(newItem).isEmpty)
                    }
                    ForEach(open) { row($0) }
                    if open.isEmpty { Text("Nothing to buy.").foregroundStyle(Color.muted) }
                }
                if !bought.isEmpty {
                    Section {
                        ForEach(bought) { row($0) }
                        Button("Clear bought items", role: .destructive) { Task { await model.removeShopping(bought) } }
                    } header: { Text("Bought") }
                }
            }
            .listRowBackground(Color.board)
        }
        .scrollContentBackground(.hidden)
        .refreshable { await model.loadShared() }
        .alert("Edit item", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } }), presenting: editing) { item in
            TextField("Item", text: $name)
            Button("Save") {
                let text = clean(name)
                guard !text.isEmpty, text != item.name else { return }
                var changed = item
                changed.name = text
                Task { await model.saveShopping([changed]) }
            }
            Button("Remove", role: .destructive) { Task { await model.removeShopping([item]) } }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func clean(_ text: String) -> String { String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80)) }

    private func add() {
        let text = clean(newItem)
        guard !text.isEmpty else { return }
        newItem = ""
        adding = true       // ready for the next one
        Task { await model.addShopping(text) }
    }

    private func row(_ item: ShoppingItem) -> some View {
        HStack(spacing: 12) {
            Button {
                var changed = item
                changed.bought.toggle()
                Task { await model.saveShopping([changed]) }
            } label: {
                Image(systemName: item.bought ? "checkmark.circle.fill" : "circle").font(.title2)
                    .foregroundStyle(item.bought ? Color.go : Color.muted).frame(width: 36, height: 36)
            }
            .accessibilityLabel(item.bought ? "\(item.name), bought" : "Mark \(item.name) as bought")
            Button { name = item.name; editing = item } label: {
                Text(item.name).strikethrough(item.bought).foregroundStyle(item.bought ? Color.muted : Color.paper)
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
            }
            .accessibilityHint("Edit")
        }
        .buttonStyle(.borderless)
        .swipeActions { Button("Remove") { Task { await model.removeShopping([item]) } }.tint(.red) }
    }
}

// MARK: Costs

private func euros(_ cents: Int) -> String { (Decimal(cents) / 100).formatted(.currency(code: "EUR")) }

private struct CostDraft: Identifiable { let id = UUID(); var expense: Expense? }

/// Your own position first; everything else is one tap away.
private struct CostsList: View {
    @Environment(AppModel.self) private var model
    @State private var draft: CostDraft?
    @State private var settling: Debt?
    @State private var showOthers = false

    var body: some View {
        let expenses = model.expenses ?? []
        let debts = Debt.settling(expenses)
        let mine = debts.filter { $0.from == model.me || $0.to == model.me }
        let others = debts.filter { $0.from != model.me && $0.to != model.me }
        List {
            Group {
                Section {
                    summary(mine, everyoneEven: debts.isEmpty)
                    ForEach(mine) { row($0) }
                    if !others.isEmpty {
                        DisclosureGroup(isExpanded: $showOthers) {
                            ForEach(others) { debt in
                                HStack {
                                    Text("\(name(debt.from)) owes \(name(debt.to))").foregroundStyle(Color.paper)
                                    Spacer()
                                    Text(euros(debt.cents)).foregroundStyle(Color.paper)
                                }
                                .accessibilityElement(children: .combine)
                            }
                        } label: { Text("Between others (\(others.count))").foregroundStyle(Color.muted) }
                    }
                }
                Section {
                    Button("Add a cost", systemImage: "plus.circle.fill") { draft = CostDraft() }
                    ForEach(expenses.prefix(3)) { e in CostRow(expense: e) { draft = CostDraft(expense: e) } }
                    if expenses.count > 3 {
                        NavigationLink("All costs and payments (\(expenses.count))") { CostHistory() }.foregroundStyle(Color.accent)
                    }
                } header: {
                    Text("Latest").font(.sign(22, relativeTo: .headline)).foregroundStyle(Color.accent).textCase(nil)
                }
            }
            .listRowBackground(Color.board)
        }
        .scrollContentBackground(.hidden)
        .refreshable { await model.loadShared() }
        .costSheet($draft)
        .alert("Mark as paid?", isPresented: Binding(get: { settling != nil }, set: { if !$0 { settling = nil } }), presenting: settling) { debt in
            Button("Mark as paid") { Task { await model.settle(debt) } }
            Button("Cancel", role: .cancel) {}
        } message: { debt in
            Text("This records that \(name(debt.from)) paid \(name(debt.to)) \(euros(debt.cents)). It doesn't move any money.")
        }
    }

    private func summary(_ mine: [Debt], everyoneEven: Bool) -> some View {
        // Settling up never leaves one person both owing and owed.
        let owed = mine.filter { $0.to == model.me }
        let total = mine.reduce(0) { $0 + $1.cents }
        return HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 0) {
                Text(mine.isEmpty ? (everyoneEven ? "Everyone is even" : "You're even") : owed.isEmpty ? "You owe" : "You're owed")
                    .font(.subheadline).foregroundStyle(Color.muted)
                Text(euros(total)).font(.sign(40, relativeTo: .largeTitle)).foregroundStyle(mine.isEmpty ? Color.go : owed.isEmpty ? Color.coral : Color.go)
            }
            .accessibilityElement(children: .combine)
            Spacer()
            if owed.count > 1 {
                Button("Remind all") { Task { await model.remind(owed) } }
                    .buttonStyle(.bordered)
                    .disabled(model.busy.contains("remind") || owed.allSatisfy(model.wasReminded))
            }
        }
        .padding(.vertical, 4)
    }

    /// The whole row opens its actions, so there are no buttons to crowd it.
    private func row(_ debt: Debt) -> some View {
        let owedToMe = debt.to == model.me
        let other = model.config.name(of: owedToMe ? debt.from : debt.to)
        let reminded = model.wasReminded(debt)
        return Menu {
            if owedToMe {
                Button(reminded ? "Already reminded today" : "Remind \(other)", systemImage: "bell") { Task { await model.remind([debt]) } }
                    .disabled(reminded || model.busy.contains("remind"))
            }
            Button("Mark as paid", systemImage: "checkmark") { settling = debt }.disabled(model.busy.contains("cost"))
        } label: {
            HStack(spacing: 12) {
                Text(other.prefix(1).uppercased()).font(.sign(19, relativeTo: .body)).foregroundStyle(Color.flapLetter)
                    .frame(width: 34, height: 34).background(Color.avatar, in: .circle)
                VStack(alignment: .leading, spacing: 1) {
                    Text(owedToMe ? "\(other) owes you" : "You owe \(other)").foregroundStyle(Color.paper)
                    if reminded { Text("Reminded today").font(.caption).foregroundStyle(Color.muted) }
                }
                Spacer()
                Text(euros(debt.cents)).font(.sign(21, relativeTo: .body)).foregroundStyle(Color.paper)
                Image(systemName: "ellipsis").font(.subheadline).foregroundStyle(Color.muted)
            }
            .frame(minHeight: 40)
            .contentShape(.rect)
        }
        .accessibilityLabel("\(owedToMe ? "\(other) owes you" : "You owe \(other)") \(euros(debt.cents))\(reminded ? ", reminded today" : "")")
    }

    private func name(_ id: Int) -> String { id == model.me ? "you" : model.config.name(of: id) }
}

/// One line per cost: what, who paid, and what it means for you.
private struct CostRow: View {
    @Environment(AppModel.self) private var model
    let expense: Expense
    let edit: () -> Void

    var body: some View {
        Button { if !expense.isPayment { edit() } } label: {
            HStack(spacing: 12) {
                Image(systemName: expense.isPayment ? "arrow.right.circle.fill" : "receipt").foregroundStyle(expense.isPayment ? Color.go : Color.muted).frame(width: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).foregroundStyle(Color.paper).lineLimit(1)
                    Text(detail).font(.caption).foregroundStyle(Color.muted)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 1) {
                    Text(euros(expense.cents)).foregroundStyle(Color.paper)
                    if !expense.isPayment {
                        Text(model.me.flatMap { expense.shares[$0] }.map { "your part \(euros($0))" } ?? "not yours").font(.caption).foregroundStyle(Color.muted)
                    }
                }
            }
            .accessibilityElement(children: .combine)
        }
        .swipeActions { Button("Remove") { Task { await model.removeExpense(expense) } }.tint(.red) }
    }

    private func name(_ id: Int) -> String { id == model.me ? "you" : model.config.name(of: id) }
    private var title: String {
        guard expense.isPayment else { return expense.title }
        let payer = expense.paidBy == model.me ? "You" : model.config.name(of: expense.paidBy)
        return "\(payer) paid \(expense.sharedBy.first.map(name) ?? "—")"
    }
    private var detail: String {
        let day = expense.date.date.formatted(.dateTime.day().month(.abbreviated))
        return expense.isPayment ? day : "\(day), paid by \(name(expense.paidBy))"
    }
}

/// Everything, by month, with search and a filter.
struct CostHistory: View {
    @Environment(AppModel.self) private var model
    @State private var filter = Filter.all
    @State private var search = ""
    @State private var draft: CostDraft?

    private enum Filter: String, CaseIterable { case all = "All", mine = "Mine", payments = "Payments" }

    var body: some View {
        List {
            Section {
                Picker("Show", selection: $filter) { ForEach(Filter.allCases, id: \.self) { Text($0.rawValue) } }.pickerStyle(.segmented)
            }
            .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
            ForEach(months, id: \.title) { month in
                Section {
                    ForEach(month.items) { e in CostRow(expense: e) { draft = CostDraft(expense: e) } }
                } header: {
                    HStack {
                        Text(month.title).font(.sign(22, relativeTo: .headline)).foregroundStyle(Color.accent)
                        Spacer()
                        let spent = month.items.filter { !$0.isPayment }.reduce(0) { $0 + $1.cents }
                        if spent > 0 { Text("\(euros(spent)) spent").font(.subheadline).foregroundStyle(Color.muted) }
                    }
                    .textCase(nil)
                }
                .listRowBackground(Color.board)
            }
        }
        .overlay { if months.isEmpty { ContentUnavailableView("Nothing found", systemImage: "magnifyingglass") } }
        .scrollContentBackground(.hidden)
        .background(Color.wall)
        .safeAreaInset(edge: .bottom) { UndoBar() }
        .searchable(text: $search, prompt: "Search costs")
        .refreshable { await model.loadShared() }
        .navigationTitle("All costs")
        .navigationBarTitleDisplayMode(.inline)
        .costSheet($draft)
    }

    private var months: [(title: String, items: [Expense])] {
        let wanted = search.trimmingCharacters(in: .whitespaces)
        var out: [(title: String, items: [Expense])] = []
        for e in model.expenses ?? [] {
            switch filter {
            case .all: break
            case .mine: guard e.paidBy == model.me || e.sharedBy.contains(model.me ?? -1) else { continue }
            case .payments: guard e.isPayment else { continue }
            }
            let people = ([e.paidBy] + (e.isPayment ? e.sharedBy : [])).map(model.config.name(of:))
            guard wanted.isEmpty || ([e.title] + people).contains(where: { $0.localizedStandardContains(wanted) }) else { continue }
            let title = e.date.date.formatted(.dateTime.month(.wide).year())
            if out.last?.title == title { out[out.count - 1].items.append(e) } else { out.append((title, [e])) }
        }
        return out
    }
}

private struct CostSheetModifier: ViewModifier {
    @Environment(AppModel.self) private var model
    @Binding var draft: CostDraft?
    func body(content: Content) -> some View {
        content.sheet(item: $draft) { ExpenseSheet(expense: $0.expense, me: model.me ?? 0, everyone: model.config.people.map(\.id), today: model.today) }
    }
}

private extension View {
    func costSheet(_ draft: Binding<CostDraft?>) -> some View { modifier(CostSheetModifier(draft: draft)) }
}

private struct ExpenseSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Expense
    @State private var amount: String
    private let isNew: Bool

    init(expense: Expense?, me: Int, everyone: [Int], today: Day) {
        isNew = expense == nil
        // The id is made once here, so saving again after a lost connection can't add it twice.
        _draft = State(initialValue: expense ?? Expense(title: "", cents: 0, paidBy: me, sharedBy: everyone, date: today))
        _amount = State(initialValue: expense.map { String(format: "%d.%02d", $0.cents / 100, $0.cents % 100) } ?? "")
    }

    var body: some View {
        let cents = Money.cents(from: amount)
        let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        NavigationStack {
            Form {
                Group {
                    Section {
                        TextField("What was it for?", text: $draft.title)
                        HStack { Text("€"); TextField("Amount", text: $amount).keyboardType(.decimalPad) }
                        DatePicker("Date", selection: Binding(get: { draft.date.date }, set: { draft.date = Day(date: $0) }), displayedComponents: .date)
                    } footer: { if !amount.isEmpty, cents == nil { Text("Enter an amount such as 12.50.").foregroundStyle(Color.coral) } }
                    Section {
                        Picker("Paid by", selection: $draft.paidBy) { ForEach(choices) { Text($0.name).tag($0.id) } }
                    }
                    Section {
                        ForEach(choices) { person in
                            Toggle(person.name, isOn: Binding(get: { draft.sharedBy.contains(person.id) }, set: { on in
                                draft.sharedBy.removeAll { $0 == person.id }
                                if on { draft.sharedBy.append(person.id) }
                            }))
                        }
                    } header: { Text("Shared by") } footer: {
                        if let cents, !draft.sharedBy.isEmpty { Text("About \(euros(cents / draft.sharedBy.count)) each.") }
                    }
                }
                .listRowBackground(Color.board)
            }
            .scrollContentBackground(.hidden)
            .background(Color.wall)
            .navigationTitle(isNew ? "Add a cost" : "Edit cost")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let cents else { return }
                        var ready = draft
                        ready.title = String(title.prefix(80))
                        ready.cents = cents
                        Task { if await model.saveExpense(ready) { dismiss() } }
                    }
                    .disabled(title.isEmpty || cents == nil || draft.sharedBy.isEmpty || model.busy.contains("cost"))
                }
            }
            .problemAlert()
        }
    }

    /// Everyone who lives here, plus anyone who has left but is part of this cost.
    private var choices: [Person] {
        let here = model.config.people
        let gone = Set(draft.sharedBy + [draft.paidBy]).subtracting(here.map(\.id)).sorted()
        return here + gone.map { Person(id: $0, name: model.config.name(of: $0)) }
    }
}
