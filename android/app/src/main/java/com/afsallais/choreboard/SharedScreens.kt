@file:OptIn(ExperimentalMaterial3Api::class)

package com.afsallais.choreboard

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import java.time.LocalDate
import java.time.format.DateTimeFormatter

@Composable
private fun Segments(labels: List<String>, selected: Int, pick: (Int) -> Unit) = SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
    labels.forEachIndexed { i, label -> SegmentedButton(selected == i, { pick(i) }, SegmentedButtonDefaults.itemShape(i, labels.size), icon = {}) { Text(label) } }
}

@Composable
fun SharedScreen(model: AppModel, page: Int, turn: (Int) -> Unit, openHistory: () -> Unit) {
    LaunchedEffect(page) { if (page == 0) model.watchShopping() else model.watchExpenses() }
    Column(Modifier.fillMaxSize()) {
        Box(Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) { Segments(listOf("Shopping", "Costs"), page, turn) }
        val problem = model.sharedProblem
        when {
            page == 0 && model.shopping != null -> Shopping(model, model.shopping!!)
            page == 1 && model.expenses != null -> Costs(model, model.expenses!!, openHistory)
            problem != null -> Text(problem, Modifier.padding(24.dp), color = Coral)
            else -> Box(Modifier.fillMaxSize(), Alignment.Center) { CircularProgressIndicator() }
        }
    }
}

// Shopping

@Composable
private fun Shopping(model: AppModel, all: List<ShoppingItem>) {
    var new by rememberSaveable { mutableStateOf("") }
    var editing by remember { mutableStateOf<ShoppingItem?>(null) }
    fun add() { new.trim().take(80).takeIf { it.isNotEmpty() }?.let { model.addShopping(it); new = "" } }
    val open = all.filter { !it.bought }
    val bought = all.filter { it.bought }
    LazyColumn(Modifier.fillMaxSize().imePadding(), contentPadding = PaddingValues(16.dp, 8.dp, 16.dp, 24.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        item {
            OutlinedTextField(new, { new = it }, Modifier.fillMaxWidth(), label = { Text("Add an item") }, singleLine = true,
                keyboardOptions = KeyboardOptions(KeyboardCapitalization.Sentences, imeAction = ImeAction.Done), keyboardActions = KeyboardActions { add() },
                trailingIcon = { IconButton(::add, enabled = new.isNotBlank()) { Icon(Icons.Default.Add, "Add") } })
        }
        if (open.isEmpty()) item { Text("Nothing to buy.", Modifier.padding(vertical = 12.dp), color = Muted) }
        items(open, key = { it.id }) { ShoppingRow(model, it) { editing = it } }
        if (bought.isNotEmpty()) {
            item {
                Row(Modifier.fillMaxWidth().padding(top = 12.dp), Arrangement.SpaceBetween, Alignment.CenterVertically) {
                    Heading("Bought", 22); TextButton({ model.removeShopping(bought) }) { Text("Clear", color = Coral) }
                }
            }
            items(bought, key = { it.id }) { ShoppingRow(model, it) { editing = it } }
        }
    }
    editing?.let { item ->
        var name by remember(item.id) { mutableStateOf(item.name) }
        AlertDialog({ editing = null }, title = { Text("Edit item") }, text = { OutlinedTextField(name, { name = it.take(80) }, singleLine = true) },
            confirmButton = { TextButton({ model.saveShopping(listOf(item.copy(name = name.trim()))); editing = null }, enabled = name.isNotBlank()) { Text("Save") } },
            dismissButton = { TextButton({ editing = null }) { Text("Cancel") } })
    }
}

@Composable
private fun ShoppingRow(model: AppModel, item: ShoppingItem, edit: () -> Unit) =
    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(BoardBlue), verticalAlignment = Alignment.CenterVertically) {
        Checkbox(item.bought, { model.saveShopping(listOf(item.copy(bought = it))) }, Modifier.semantics { contentDescription = "${item.name} bought" })
        Text(item.name, Modifier.weight(1f).clickable(onClickLabel = "Edit", onClick = edit).padding(vertical = 14.dp), color = if (item.bought) Muted else Paper,
            textDecoration = if (item.bought) TextDecoration.LineThrough else null)
        IconButton({ model.removeShopping(listOf(item)) }) { Icon(Icons.Default.Close, "Remove ${item.name}", tint = Muted) }
    }

// Costs

/** Your own position first; everything else is one tap away. */
@Composable
private fun Costs(model: AppModel, expenses: List<Expense>, openHistory: () -> Unit) {
    val debts = remember(expenses) { Debt.settling(expenses) }
    val mine = debts.filter { it.from == model.me || it.to == model.me }
    val others = debts - mine.toSet()
    var editing by remember { mutableStateOf<Expense?>(null) }
    var settling by remember { mutableStateOf<Debt?>(null) }
    var showOthers by rememberSaveable { mutableStateOf(false) }
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp, 8.dp, 16.dp, 24.dp), Arrangement.spacedBy(16.dp)) {
        Panel {
            val owed = mine.filter { it.to == model.me }
            Row(Modifier.fillMaxWidth(), Arrangement.SpaceBetween, Alignment.CenterVertically) {
                Column {
                    Text(if (debts.isEmpty()) "Everyone is even" else if (mine.isEmpty()) "You're even" else if (owed.isEmpty()) "You owe" else "You're owed", color = Muted)
                    Text(Money.show(mine.sumOf { it.cents }), color = if (mine.isNotEmpty() && owed.isEmpty()) Coral else Go, style = sign(40))
                }
                if (owed.size > 1) OutlinedButton({ model.remind(owed) }, enabled = "remind" !in model.busy && !owed.all(model::wasReminded)) { Text("Remind all") }
            }
            mine.forEach { debt -> key(debt.from, debt.to) { DebtRow(model, debt) { settling = debt } } }
            if (others.isNotEmpty()) {
                Row(Modifier.fillMaxWidth().clickable { showOthers = !showOthers }.padding(vertical = 8.dp), Arrangement.SpaceBetween) {
                    Text("Between others (${others.size})", color = Muted)
                    Icon(if (showOthers) Icons.Default.KeyboardArrowUp else Icons.Default.KeyboardArrowDown, if (showOthers) "Hide" else "Show", tint = Muted)
                }
                if (showOthers) others.forEach {
                    Row(Modifier.fillMaxWidth(), Arrangement.SpaceBetween) { Text("${model.config.nameOf(it.from)} owes ${model.config.nameOf(it.to)}", color = Paper); Text(Money.show(it.cents), color = Paper) }
                }
            }
        }
        Panel {
            Heading("Latest", 22)
            SignButton("Add a cost", Modifier.fillMaxWidth()) { editing = model.newExpense() }
            expenses.take(3).forEach { key(it.id) { CostRow(model, it) { editing = it } } }
            if (expenses.size > 3) Text("All costs and payments (${expenses.size})", Modifier.fillMaxWidth().clickable(onClick = openHistory).padding(vertical = 8.dp), color = Accent)
        }
    }
    editing?.let { CostSheet(model, it) { editing = null } }
    settling?.let { debt ->
        fun name(id: Int) = if (id == model.me) "you" else model.config.nameOf(id)
        AlertDialog({ settling = null }, { TextButton({ model.settle(debt); settling = null }) { Text("Confirm") } }, dismissButton = { TextButton({ settling = null }) { Text("Cancel") } },
            title = { Text("Mark as paid?") }, text = { Text("This records that ${name(debt.from)} paid ${name(debt.to)} ${Money.show(debt.cents)}. It doesn't move any money.") })
    }
}

/** The whole row opens its actions, so there are no buttons to crowd it. */
@Composable
private fun DebtRow(model: AppModel, debt: Debt, settle: () -> Unit) {
    var menu by remember { mutableStateOf(false) }
    val owedToMe = debt.to == model.me
    val other = model.config.nameOf(if (owedToMe) debt.from else debt.to)
    val reminded = model.wasReminded(debt)
    Box {
        Row(Modifier.fillMaxWidth().clickable(onClickLabel = "Options") { menu = true }.padding(vertical = 6.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
            Box(Modifier.size(36.dp).clip(CircleShape).background(AvatarBlue), Alignment.Center) { Text(other.take(1).uppercase(), color = FlapLetter, style = sign(19)) }
            Column(Modifier.weight(1f)) {
                Text(if (owedToMe) "$other owes you" else "You owe $other", color = Paper)
                if (reminded) Text("Reminded today", color = Muted, style = MaterialTheme.typography.bodySmall)
            }
            Text(Money.show(debt.cents), color = Paper, style = sign(21))
            Icon(Icons.Default.MoreVert, null, Modifier.size(18.dp), Muted)
        }
        DropdownMenu(menu, { menu = false }) {
            if (owedToMe) DropdownMenuItem({ Text(if (reminded) "Already reminded today" else "Remind $other") }, { menu = false; model.remind(listOf(debt)) }, enabled = !reminded && "remind" !in model.busy)
            DropdownMenuItem({ Text("Mark as paid") }, { menu = false; settle() }, enabled = "cost" !in model.busy)
        }
    }
}

@Composable
private fun CostRow(model: AppModel, e: Expense, edit: () -> Unit) {
    fun name(id: Int) = if (id == model.me) "you" else model.config.nameOf(id)
    val day = e.date.format(DateTimeFormatter.ofPattern("d MMM"))
    Row(Modifier.fillMaxWidth().clickable(onClick = edit).padding(vertical = 6.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text(if (e.isPayment) "${name(e.paidBy).replaceFirstChar { it.uppercase() }} paid ${e.sharedBy.firstOrNull()?.let(::name) ?: "—"}" else e.title,
                color = Paper, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(if (e.isPayment) "$day, payment" else "$day, paid by ${name(e.paidBy)}", color = Muted, style = MaterialTheme.typography.bodySmall)
        }
        Column(horizontalAlignment = Alignment.End) {
            Text(Money.show(e.cents), color = if (e.isPayment) Go else Paper)
            if (!e.isPayment) Text(e.shares[model.me]?.let { "your part ${Money.show(it)}" } ?: "not yours", color = Muted, style = MaterialTheme.typography.bodySmall)
        }
    }
}

/** Everything, by month, with search and a filter. */
@Composable
fun CostHistory(model: AppModel, snackbar: SnackbarHostState, close: () -> Unit) {
    var search by rememberSaveable { mutableStateOf("") }
    var filter by rememberSaveable { mutableIntStateOf(0) }
    var editing by remember { mutableStateOf<Expense?>(null) }
    LaunchedEffect(Unit) { model.watchExpenses() }
    BackHandler(onBack = close)
    val shown = model.expenses.orEmpty().filter { e ->
        val people = (listOf(e.paidBy) + if (e.isPayment) e.sharedBy else emptyList()).map(model.config::nameOf)
        (filter == 0 || filter == 1 && (e.paidBy == model.me || model.me in e.sharedBy) || filter == 2 && e.isPayment) &&
            (people + e.title).any { it.contains(search.trim(), ignoreCase = true) }
    }
    Scaffold(containerColor = Wall, snackbarHost = { SnackbarHost(snackbar) }, topBar = {
        TopAppBar({ Text("All costs") }, navigationIcon = { TextButton(close) { Text("Back") } }, colors = TopAppBarDefaults.topAppBarColors(containerColor = Wall, titleContentColor = Paper))
    }) { padding ->
        LazyColumn(Modifier.fillMaxSize().padding(padding), contentPadding = PaddingValues(16.dp, 0.dp, 16.dp, 24.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            item { OutlinedTextField(search, { search = it }, Modifier.fillMaxWidth(), label = { Text("Search costs") }, singleLine = true, leadingIcon = { Icon(Icons.Default.Search, null) }) }
            item { Segments(listOf("All", "Mine", "Payments"), filter) { filter = it } }
            if (shown.isEmpty()) item { Text("Nothing found.", Modifier.fillMaxWidth().padding(24.dp), color = Muted, textAlign = TextAlign.Center) }
            shown.groupBy { it.date.withDayOfMonth(1) }.forEach { (month, items) ->
                item(key = month.toString()) {
                    Panel {
                        Row(Modifier.fillMaxWidth(), Arrangement.SpaceBetween, Alignment.CenterVertically) {
                            Heading(month.format(DateTimeFormatter.ofPattern("MMMM yyyy")), 22)
                            val spent = items.filter { !it.isPayment }.sumOf { it.cents }
                            if (spent > 0) Text("${Money.show(spent)} spent", color = Muted, style = MaterialTheme.typography.bodySmall)
                        }
                        items.forEach { key(it.id) { CostRow(model, it) { editing = it } } }
                    }
                }
            }
        }
    }
    editing?.let { CostSheet(model, it) { editing = null } }
}

@Composable
private fun CostSheet(model: AppModel, expense: Expense, close: () -> Unit) {
    val isNew = expense.cents == 0
    var draft by remember { mutableStateOf(expense) }
    var amount by remember { mutableStateOf(if (isNew) "" else Money.input(expense.cents)) }
    val cents = Money.cents(amount)
    val busy = "cost" in model.busy
    if (expense.isPayment) {
        AlertDialog(close, title = { Text("Payment of ${Money.show(expense.cents)}") }, text = { Text("${model.config.nameOf(expense.paidBy)} paid ${expense.sharedBy.firstOrNull()?.let(model.config::nameOf)} on ${expense.date.long}.") },
            confirmButton = { TextButton(close) { Text("Close") } }, dismissButton = { TextButton({ model.removeExpense(expense); close() }) { Text("Remove", color = Coral) } })
        return
    }
    // Everyone who lives here, plus anyone who has left but is part of this cost.
    val here = model.config.people
    val choices = here + (expense.sharedBy + expense.paidBy).distinct().filter { id -> here.none { it.id == id } }.map { Person(it, model.config.nameOf(it)) }
    AlertDialog(close, title = { Text(if (isNew) "Add a cost" else "Edit cost") },
        confirmButton = {
            TextButton({ model.saveExpense(draft.copy(title = draft.title.trim(), cents = cents!!), close) }, enabled = cents != null && draft.title.isNotBlank() && draft.sharedBy.isNotEmpty() && !busy) { Text("Save") }
        },
        dismissButton = {
            if (!isNew) TextButton({ model.removeExpense(expense); close() }, enabled = !busy) { Text("Remove", color = Coral) }
            TextButton(close) { Text("Cancel") }
        },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState())) {
                OutlinedTextField(draft.title, { draft = draft.copy(title = it.take(80)) }, Modifier.fillMaxWidth(), label = { Text("What was it for?") }, singleLine = true)
                OutlinedTextField(amount, { amount = it }, Modifier.fillMaxWidth(), label = { Text("Amount") }, prefix = { Text("€") }, singleLine = true, isError = amount.isNotEmpty() && cents == null,
                    supportingText = { if (amount.isNotEmpty() && cents == null) Text("Enter an amount such as 12.50") }, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal))
                DayRow("Date", draft.date) { draft = draft.copy(date = it) }
                Choice("Paid by", choices.first { it.id == draft.paidBy }.name, options = choices.map { it.name to it.id }) { draft = draft.copy(paidBy = it) }
                Text("Shared by", Modifier.padding(top = 8.dp), color = Muted)
                choices.forEach { p ->
                    val on = p.id in draft.sharedBy
                    Row(Modifier.fillMaxWidth().clickable { draft = draft.copy(sharedBy = if (on) draft.sharedBy - p.id else draft.sharedBy + p.id) }, verticalAlignment = Alignment.CenterVertically) {
                        Checkbox(on, null, Modifier.padding(12.dp)); Text(p.name, color = Paper)
                    }
                }
                if (cents != null && draft.sharedBy.isNotEmpty()) Note("About ${Money.show(cents / draft.sharedBy.size)} each.")
            }
        })
}

// Away

@Composable
fun AwayScreen(model: AppModel, close: () -> Unit) {
    val board = model.board ?: return
    var person by remember { mutableIntStateOf(model.me ?: board.config.people.firstOrNull()?.id ?: 0) }
    var from by remember { mutableStateOf(model.today) }
    var to by remember { mutableStateOf(model.today.plusDays(7)) }
    var cancelling by remember { mutableStateOf<Absence?>(null) }
    val busy = "away" in model.busy
    BackHandler(onBack = close)
    Scaffold(containerColor = Wall, topBar = {
        TopAppBar({ Text("Away") }, navigationIcon = { TextButton(close) { Text("Back") } }, colors = TopAppBarDefaults.topAppBarColors(containerColor = Wall, titleContentColor = Paper))
    }) { padding ->
        Column(Modifier.fillMaxSize().padding(padding).verticalScroll(rememberScrollState()).padding(16.dp), Arrangement.spacedBy(16.dp)) {
            val upcoming = board.absences.filter { it.to >= model.today }
            if (upcoming.isNotEmpty()) Panel {
                Heading("Who's away", 22)
                upcoming.forEach { a ->
                    Row(Modifier.fillMaxWidth(), Arrangement.SpaceBetween, Alignment.CenterVertically) {
                        Column { Text(board.config.nameOf(a.personId), color = Paper, fontWeight = FontWeight.Bold); Text("${a.from.short} – ${a.to.short}", color = Muted, style = MaterialTheme.typography.bodySmall) }
                        TextButton({ cancelling = a }, enabled = !busy) { Text("Cancel dates") }
                    }
                }
            }
            Panel {
                Heading("Add dates", 22)
                Choice("Who", board.config.nameOf(person), options = board.config.people.map { it.name to it.id }) { person = it }
                DayRow("First day away", from) { from = maxOf(it, model.today); if (to < from) to = from }
                DayRow("Last day away", to) { to = maxOf(it, from) }
                HorizontalDivider(color = Hairline)
                // Shows exactly what will change before anything is saved.
                val name = board.config.nameOf(person)
                val (plan, uncovered) = remember(board, person, from, to) { board.planning(model.newAbsence(person, from, to), model.today) }
                if (board.absences.any { it.personId == person && it.from <= to && from <= it.to }) Text("$name is already marked away for some of these days.", color = Coral)
                else {
                    if (plan.changes.isEmpty() && plan.kitchenChanges.isEmpty() && uncovered.isEmpty()) Text("Nothing changes: $name has no turn due in these dates.", color = Muted)
                    plan.changes.forEach { Row(Modifier.fillMaxWidth(), Arrangement.SpaceBetween) { Text(it.due.short, color = Muted); Text(board.config.nameOf(it.to), color = Paper, fontWeight = FontWeight.Bold) } }
                    plan.kitchenChanges.forEach { c ->
                        Row(Modifier.fillMaxWidth(), Arrangement.SpaceBetween) {
                            Text("Kitchen ${c.due.short}", color = Muted)
                            Text(if (c.to == BoardState.SKIPPED) "No cleaning" else board.config.groups.firstOrNull { it.id == c.to }?.let(board.config::names) ?: "—", color = Paper, fontWeight = FontWeight.Bold)
                        }
                    }
                    uncovered.forEach { Text("${it.short}: nobody can swap. Agree on someone and reassign the week.", color = Coral) }
                    SignButton("Save dates", Modifier.fillMaxWidth(), enabled = !busy) { model.saveAbsence(plan, close) }
                }
                Note("Each trash turn is swapped with the next person who can take it, and $name does theirs later. A kitchen group swaps only when everyone in it is away; the group that covers gets that turn back later.")
            }
        }
    }
    cancelling?.let { a ->
        AlertDialog({ cancelling = null }, { TextButton({ model.cancelAbsence(a); cancelling = null }) { Text("Cancel dates", color = Coral) } }, dismissButton = { TextButton({ cancelling = null }) { Text("Keep") } },
            title = { Text("Cancel these dates?") }, text = { Text("Swapped weeks go back to how they were, unless one of them is already done or was changed since.") })
    }
}
