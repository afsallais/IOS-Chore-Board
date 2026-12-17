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

private struct CostsList: View {
    @Environment(AppModel.self) private var model
    @State private var sheet: Draft?
    @State private var settling: Debt?

    struct Draft: Identifiable { let id = UUID(); var expense: Expense? }

    var body: some View {
        let expenses = model.expenses ?? []
        let debts = Debt.settling(expenses)
        let owedToMe = debts.filter { $0.to == model.me }
        List {
            Group {
                Section {
                    if debts.isEmpty { Label("Everyone is even.", systemImage: "checkmark.circle.fill").foregroundStyle(Color.go) }
                    ForEach(debts) { debt in row(debt) }
                    if owedToMe.count > 1 {
                        Button("Remind everyone who owes me", systemImage: "bell.fill") { Task { await model.remind(owedToMe) } }
                            .disabled(model.busy.contains("remind") || owedToMe.allSatisfy(model.wasReminded))
                    }
                } header: { header("Who owes whom") } footer: {
                    if !debts.isEmpty { Text("Debts are combined so there are as few payments as possible.") }
                }
                Section {
                    Button("Add a cost", systemImage: "plus.circle.fill") { sheet = Draft() }
                    ForEach(expenses) { e in row(e) }
                } header: { header("Costs") }
            }
            .listRowBackground(Color.board)
        }
        .scrollContentBackground(.hidden)
        .refreshable { await model.loadShared() }
        .sheet(item: $sheet) { ExpenseSheet(expense: $0.expense, me: model.me ?? 0, everyone: model.config.people.map(\.id), today: model.today) }
        .alert("Mark as paid?", isPresented: Binding(get: { settling != nil }, set: { if !$0 { settling = nil } }), presenting: settling) { debt in
            Button("Mark as paid") { Task { await model.settle(debt) } }
            Button("Cancel", role: .cancel) {}
        } message: { debt in
            Text("This records that \(model.config.name(of: debt.from)) paid \(model.config.name(of: debt.to)) \(euros(debt.cents)). It doesn't move any money.")
        }
    }

    private func header(_ text: String) -> some View {
        Text(text).font(.sign(22, relativeTo: .headline)).foregroundStyle(Color.accent).textCase(nil)
    }

    private func row(_ debt: Debt) -> some View {
        let mine = debt.from == model.me || debt.to == model.me
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("\(name(debt.from)) → \(name(debt.to))").fontWeight(mine ? .bold : .regular).foregroundStyle(mine ? Color.accent : Color.paper)
                Spacer()
                Text(euros(debt.cents)).font(.sign(22)).foregroundStyle(Color.paper)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(name(debt.from)) owes \(name(debt.to)) \(euros(debt.cents))")
            if mine {
                HStack(spacing: 20) {
                    if debt.to == model.me {
                        Button(model.wasReminded(debt) ? "Reminded" : "Remind", systemImage: "bell") { Task { await model.remind([debt]) } }
                            .disabled(model.wasReminded(debt) || model.busy.contains("remind"))
                    }
                    Button("Mark as paid", systemImage: "checkmark") { settling = debt }.disabled(model.busy.contains("cost"))
                }
                .labelStyle(.titleOnly).buttonStyle(.borderless).font(.subheadline.weight(.semibold))
            }
        }
        .padding(.vertical, 4)
    }

    private func name(_ id: Int) -> String { id == model.me ? "You" : model.config.name(of: id) }

    private func row(_ e: Expense) -> some View {
        Button { if !e.isPayment { sheet = Draft(expense: e) } } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(e.isPayment ? "\(name(e.paidBy)) paid \(e.sharedBy.first.map(name) ?? "—")" : e.title).foregroundStyle(Color.paper)
                    Text(e.isPayment ? e.date.short : "\(e.date.short) · paid by \(e.paidBy == model.me ? "you" : model.config.name(of: e.paidBy)) · \(e.sharedBy.count == model.config.people.count ? "everyone" : "\(e.sharedBy.count) sharing")")
                        .font(.caption).foregroundStyle(Color.muted)
                }
                Spacer()
                Text(euros(e.cents)).foregroundStyle(e.isPayment ? Color.go : Color.paper)
            }
        }
        .swipeActions { Button("Remove") { Task { await model.removeExpense(e) } }.tint(.red) }
    }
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
