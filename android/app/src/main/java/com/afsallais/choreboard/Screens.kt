@file:OptIn(ExperimentalMaterial3Api::class)

package com.afsallais.choreboard

import android.Manifest
import android.os.Build
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.painter.Painter
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.rememberVectorPainter
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.platform.LocalDensity
import kotlinx.coroutines.withTimeoutOrNull
import java.time.LocalDate
import java.time.format.DateTimeFormatter

private enum class Tab(val label: String, val icon: ImageVector) {
    Board("Board", Icons.Default.Home), Schedule("Schedule", Icons.Default.DateRange),
    Shared("Shared", Icons.Default.ShoppingCart), Points("Points", Icons.Default.Star), Settings("Settings", Icons.Default.Settings)
}

@Composable
fun Root(model: AppModel, page: String?, opened: () -> Unit) {
    var tab by rememberSaveable { mutableIntStateOf(0) }
    var sharedPage by rememberSaveable { mutableIntStateOf(0) }
    /** A full screen on top of the tabs. */
    var over by rememberSaveable { mutableStateOf<String?>(null) }
    val snackbar = remember { SnackbarHostState() }
    LaunchedEffect(page) {
        when (page) {
            null -> return@LaunchedEffect
            "costs" -> { tab = 2; sharedPage = 1; over = null }
            "household", "away", "history" -> over = page
            else -> Tab.entries.indexOfFirst { it.name.equals(page, ignoreCase = true) }.let { if (it >= 0) tab = it }
        }
        opened()
    }
    LaunchedEffect(model.undo) {
        val undo = model.undo ?: return@LaunchedEffect
        val result = withTimeoutOrNull(8_000) { snackbar.showSnackbar(undo.text, "Undo", duration = SnackbarDuration.Indefinite) }
        model.undo = null
        if (result == SnackbarResult.ActionPerformed) undo.action()
    }
    if (over != null && model.board != null) {
        val close = { over = null }
        when (over) {
            "household" -> HouseholdEditor(model, close)
            "away" -> AwayScreen(model, close)
            else -> CostHistory(model, snackbar, close)
        }
        Problem(model)
        return
    }

    Scaffold(containerColor = Wall, snackbarHost = { SnackbarHost(snackbar) }, bottomBar = {
        NavigationBar(containerColor = BoardBlue) {
            Tab.entries.forEachIndexed { i, t ->
                NavigationBarItem(selected = tab == i, onClick = { tab = i }, icon = { Icon(t.icon, null) }, label = { Text(t.label) },
                    colors = NavigationBarItemDefaults.colors(selectedIconColor = Ink, indicatorColor = Signal, selectedTextColor = Accent,
                        unselectedIconColor = Muted, unselectedTextColor = Muted))
            }
        }
    }) { padding ->
        Box(Modifier.fillMaxSize().padding(padding)) {
            when {
                tab == 4 -> SettingsScreen(model) { over = "household" }
                model.config.people.isEmpty() -> NoBoard(model)
                tab == 0 -> BoardScreen(model)
                tab == 1 -> ScheduleScreen(model) { over = "away" }
                tab == 2 -> SharedScreen(model, sharedPage, { sharedPage = it }) { over = "history" }
                else -> PointsScreen(model)
            }
        }
    }
    if (model.config.people.isNotEmpty() && model.mePerson == null) WhoAreYou(model)
    Problem(model)
}

@Composable
fun Problem(model: AppModel) {
    model.problem?.let { text ->
        AlertDialog({ model.problem = null }, { TextButton({ model.problem = null }) { Text("OK") } }, title = { Text("That didn't work") }, text = { Text(text) })
    }
}

@Composable
private fun WhoAreYou(model: AppModel) {
    AlertDialog({}, {}, title = { Text("Who are you?", style = sign(28)) }, text = {
        Column(Modifier.verticalScroll(rememberScrollState())) {
            model.config.people.forEach { person ->
                Text(person.name, Modifier.fillMaxWidth().clickable { model.choose(person) }.padding(vertical = 12.dp), color = Paper, style = sign(24))
            }
        }
    })
}

@Composable
private fun NoBoard(model: AppModel) {
    Column(Modifier.fillMaxSize().padding(32.dp), Arrangement.spacedBy(16.dp, Alignment.CenterVertically), Alignment.CenterHorizontally) {
        val problem = model.syncProblem
        when {
            model.board?.live == true -> Text("No one is on the board yet. Add your household under Settings.", color = Muted)
            problem != null -> Text("Can't load the board. $problem", color = Coral)
            else -> { CircularProgressIndicator(); Text("Loading the board…", color = Muted) }
        }
    }
}

@Composable
private fun SyncLine(model: AppModel) {
    val live = model.board?.live == true && model.syncProblem == null
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Box(Modifier.size(9.dp).clip(CircleShape).background(if (live) Go else if (model.syncProblem == null) Accent else Coral))
        Text(if (live) "Live" else model.syncProblem ?: "Connecting. Showing the last known board.", color = Muted, style = MaterialTheme.typography.bodySmall)
    }
}

// Board

@Composable
private fun BoardScreen(model: AppModel) {
    val setPush = rememberPushSwitch(model)
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp), Arrangement.spacedBy(16.dp)) {
        Row(Modifier.fillMaxWidth(), Arrangement.SpaceBetween, Alignment.CenterVertically) {
            Text("Chore board", Modifier.clip(RoundedCornerShape(7.dp)).background(Signal).padding(horizontal = 12.dp, vertical = 4.dp), color = Ink, style = sign(30))
            Text(model.today.long, color = Muted, style = MaterialTheme.typography.bodyMedium)
        }
        if (model.update != null) UpdatePanel(model)
        if (model.askAboutPush) Panel {
            Text("Get an alert when the trash is full and it's your week?", fontWeight = FontWeight.Bold, color = Paper)
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                SignButton("Not now", Modifier.weight(1f), Muted, filled = false) { model.dismissPushInvite() }
                SignButton("Turn on", Modifier.weight(1f)) { setPush(true) }
            }
        }
        TrashPanel(model)
        KitchenPanel(model)
        SyncLine(model)
    }
}

@Composable
private fun PanelTitle(title: String, mine: Boolean) = Row(Modifier.fillMaxWidth(), Arrangement.SpaceBetween, Alignment.Bottom) {
    Heading(title); if (mine) Text("Your turn", color = Muted, style = MaterialTheme.typography.bodyMedium)
}

@Composable
private fun DueLine(due: LocalDate, today: LocalDate) {
    val days = daysBetween(today, due)
    Text(when {
        days <= 0 -> "Due today"
        days == 1 -> "Due tomorrow"
        else -> "Due ${if (days < 7) due.format(DateTimeFormatter.ofPattern("EEEE")) else due.short}, in $days days"
    }, color = if (days <= 0) Coral else Paper, fontWeight = FontWeight.Bold)
}

@Composable
private fun NextLine(text: String) = Text(text, color = Muted, style = MaterialTheme.typography.bodyMedium)

@Composable
private fun DoneButton(busy: Boolean, modifier: Modifier = Modifier.fillMaxWidth(), onClick: () -> Unit) =
    SignButton(if (busy) "Saving…" else "Mark as done", modifier, enabled = !busy, onClick = onClick)

/** A finished duty needs no more than this. */
@Composable
private fun DoneRow(title: String, who: String, next: String?, busy: Boolean, undo: () -> Unit) =
    Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
        Icon(Icons.Default.CheckCircle, null, Modifier.size(32.dp), Go)
        Column(Modifier.weight(1f), Arrangement.spacedBy(3.dp)) {
            Heading(title, 24)
            Text("Done by $who", color = Paper, fontWeight = FontWeight.Bold)
            next?.let { NextLine(it) }
        }
        TextButton(undo, Modifier.semantics { contentDescription = "Undo $title" }, enabled = !busy) { Text(if (busy) "Saving…" else "Undo", color = Muted) }
    }

@Composable
private fun TrashPanel(model: AppModel) {
    val board = model.board ?: return
    val due = model.today.dueSunday
    val done = due in board.trashDone
    val who = board.trashPerson(due)
    val busy = "trash-$due" in model.busy
    val alerted = due in board.pendingAlerts
    val next = "Next: ${board.trashPerson(due.plusWeeks(1))?.name ?: "—"} (${due.plusWeeks(1).short})"
    var confirm by remember { mutableStateOf(false) }
    Panel {
        if (done) DoneRow("Trash", who?.name ?: "—", next, busy) { model.setTrashDone(false, due) }
        else {
            PanelTitle("Trash", who != null && who.id == model.me)
            FlapNames(listOf(who?.name ?: "—"))
            DueLine(due, model.today)
        }
        if (alerted) Text("${who?.name} has been told the trash is full.", color = Coral)
        val alert = @Composable { modifier: Modifier ->
            SignButton(if (alerted) "Cancel the alert" else "Trash is full", modifier, Coral, filled = false, enabled = "alert" !in model.busy) { if (alerted) model.cancelAlert() else confirm = true }
        }
        when {
            done -> if (alerted) alert(Modifier.fillMaxWidth())
            // Large text needs the whole width for each button.
            LocalDensity.current.fontScale > 1.3f -> { DoneButton(busy) { model.setTrashDone(true, due) }; alert(Modifier.fillMaxWidth()) }
            else -> Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) { DoneButton(busy, Modifier.weight(1f)) { model.setTrashDone(true, due) }; alert(Modifier.weight(1f)) }
        }
        if (!done) NextLine(next)
    }
    if (confirm) AlertDialog({ confirm = false }, { TextButton({ confirm = false; model.sendAlert() }) { Text("Send alert") } },
        dismissButton = { TextButton({ confirm = false }) { Text("Cancel") } }, title = { Text("Alert ${who?.name}?") },
        text = { Text("They get a notification within a few minutes, if they turned alerts on.") })
}

@Composable
private fun KitchenPanel(model: AppModel) {
    val board = model.board ?: return
    val turn = board.kitchenTurn(model.today)
    if (turn == null) { Panel { Heading("Kitchen"); Text("No kitchen groups yet. Add them under Settings.", color = Muted) }; return }
    val busy = "kitchen-${turn.due}" in model.busy
    val names = board.config.names(turn.group)
    val next = board.kitchenTurn(turn.index + 1)?.let { "Next: ${if (it.skipped) "nobody, everyone's away" else board.config.names(it.group)} (${it.due.short})" }
    Panel {
        if (turn.skipped) {
            Heading("Kitchen")
            Text("Everyone's away", color = Paper, style = sign(28))
            Text("No cleaning needed this time.", color = Muted, fontWeight = FontWeight.Bold)
            next?.let { NextLine(it) }
        } else if (turn.due in board.kitchenDone) DoneRow("Kitchen", names, next, busy) { model.setKitchenDone(false, turn) }
        else {
            PanelTitle("Kitchen", model.me in turn.group.members)
            Text(names, color = Paper, style = sign(28))
            model.awayNote(turn)?.let { Text(it, color = Muted, style = MaterialTheme.typography.bodyMedium) }
            model.kitchenFixLabel(turn)?.let { SignButton(it, Modifier.fillMaxWidth(), filled = false, enabled = !busy) { model.fixKitchen(turn) } }
            DueLine(turn.due, model.today)
            DoneButton(busy) { model.setKitchenDone(true, turn) }
            next?.let { NextLine(it) }
        }
    }
}

// Schedule

private const val PAST_WEEKS = 12

@Composable
private fun ScheduleScreen(model: AppModel, openAway: () -> Unit) {
    val board = model.board ?: return
    var open by rememberSaveable { mutableStateOf<LocalDate?>(null) }
    val weeks = (-PAST_WEEKS..26).map { model.today.dueSunday.plusWeeks(it.toLong()) }
    // Start with last week just above this one; scroll up for older weeks.
    val list = rememberLazyListState(PAST_WEEKS - 1)
    Column(Modifier.fillMaxSize()) {
    Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 4.dp, top = 8.dp), Arrangement.SpaceBetween, Alignment.CenterVertically) {
        Heading("Schedule", 34)
        TextButton(openAway) { Text("Away") }
    }
    LazyColumn(Modifier.fillMaxSize(), list, PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        items(weeks, key = { it.toEpochDay() }) { due ->
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                if (due.dayOfMonth <= 7) Heading(due.format(DateTimeFormatter.ofPattern("MMMM yyyy")), 22, Modifier.padding(top = 12.dp))
                val turn = board.kitchenTurn(due)?.takeIf { it.due == due }
                val person = board.trashPerson(due)
                Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(if (due == model.today.dueSunday) Frame else BoardBlue)
                    .clickable { open = due }.padding(14.dp), Arrangement.spacedBy(14.dp), Alignment.CenterVertically) {
                    Column(Modifier.width(40.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                        Text("${due.dayOfMonth}", color = Paper, style = sign(28)); Text("Sun", color = Muted, style = MaterialTheme.typography.bodySmall)
                    }
                    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        DutyLine(rememberVectorPainter(Icons.Default.Delete), person?.name ?: "—", due in board.trashDone, person?.id == model.me, board.override(due) != null)
                        if (turn != null) DutyLine(painterResource(R.drawable.ic_kitchen), if (turn.skipped) "No cleaning, everyone's away" else board.config.names(turn.group), due in board.kitchenDone,
                            !turn.skipped && model.me in turn.group.members, due in board.kitchenAssigned)
                        if (turn != null) model.awayNote(turn)?.let { Text(it, Modifier.padding(start = 24.dp), color = Muted, style = MaterialTheme.typography.bodySmall) }
                    }
                }
            }
        }
    }
    }
    open?.let { WeekSheet(model, it) { open = null } }
}

@Composable
private fun DutyLine(icon: Painter, text: String, done: Boolean, mine: Boolean, swapped: Boolean) =
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Icon(icon, null, Modifier.size(16.dp), Muted)
        Text(text, Modifier.weight(1f, fill = false), color = if (mine) Accent else Paper, fontWeight = if (mine) FontWeight.Bold else null)
        if (swapped) Text("swapped", color = Muted, style = MaterialTheme.typography.bodySmall)
        if (done) Icon(Icons.Default.CheckCircle, "done", Modifier.size(18.dp), Go)
    }

@Composable
private fun WeekSheet(model: AppModel, due: LocalDate, close: () -> Unit) {
    val board = model.board ?: return
    ModalBottomSheet(close, containerColor = BoardBlue) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(horizontal = 20.dp).padding(bottom = 24.dp), Arrangement.spacedBy(12.dp)) {
            Heading(due.long, 26)
            val done = due in board.trashDone
            Choice("Trash", board.override(due)?.name ?: "Rotation (${board.config.rotationPerson(due)?.name})", !done && "reassign-$due" !in model.busy,
                listOf<Pair<String, Person?>>("Rotation (${board.config.rotationPerson(due)?.name})" to null) + board.config.people.map { it.name to it }) { model.reassign(due, it) }
            SwitchRow("Trash done by ${board.trashPerson(due)?.name}", done, "trash-$due" !in model.busy) { model.setTrashDone(it, due) }
            board.kitchenTurn(due)?.takeIf { it.due == due }?.let { turn ->
                HorizontalDivider(color = Hairline)
                if (turn.skipped) Text("Kitchen: everyone's away, so there's no cleaning this time.", color = Muted) else SwitchRow("Kitchen done by ${board.config.names(turn.group)}", due in board.kitchenDone, "kitchen-$due" !in model.busy) { model.setKitchenDone(it, turn) }
                if (!turn.skipped) model.awayNote(turn)?.let { Text(it, color = Muted) }
                if (!turn.skipped) model.kitchenFixLabel(turn)?.let { TextButton({ model.fixKitchen(turn) }, enabled = "kitchen-$due" !in model.busy) { Text(it) } }
            }
        }
    }
}

/** A labelled row that opens a menu. */
@Composable
fun <T> Choice(label: String, value: String, enabled: Boolean = true, options: List<Pair<String, T>>, pick: (T) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box {
        Row(Modifier.fillMaxWidth().clickable(enabled) { open = true }.padding(vertical = 12.dp), Arrangement.SpaceBetween, Alignment.CenterVertically) {
            Text(label, color = Paper)
            Row(verticalAlignment = Alignment.CenterVertically) { Text(value, color = if (enabled) Accent else Muted); Icon(Icons.Default.ArrowDropDown, null, tint = Muted) }
        }
        DropdownMenu(open, { open = false }) { options.forEach { (text, item) -> DropdownMenuItem({ Text(text) }, { open = false; pick(item) }) } }
    }
}

@Composable
private fun SwitchRow(label: String, on: Boolean, enabled: Boolean = true, set: (Boolean) -> Unit) =
    Row(Modifier.fillMaxWidth(), Arrangement.SpaceBetween, Alignment.CenterVertically) {
        Text(label, Modifier.weight(1f).padding(end = 12.dp), color = Paper)
        Switch(on, set, enabled = enabled)
    }

// Points

@Composable
private fun PointsScreen(model: AppModel) {
    val board = model.board ?: return
    var adding by rememberSaveable { mutableStateOf(false) }
    var editing by remember { mutableStateOf<ExtraWork?>(null) }
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        item { Heading("Points", 34) }
        itemsIndexed(board.leaderboard, key = { _, row -> row.first.id }) { i, (person, score) ->
            Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(BoardBlue).padding(14.dp), Arrangement.spacedBy(14.dp), Alignment.CenterVertically) {
                Text("${i + 1}", Modifier.width(22.dp), color = Muted, style = sign(26))
                Column(Modifier.weight(1f)) {
                    Text(person.name, color = if (person.id == model.me) Accent else Paper, fontWeight = FontWeight.Bold)
                    if (score.badges.isNotEmpty()) Text(score.badges.joinToString("  ") { it.replace(' ', '\u00A0') }, color = Muted, style = MaterialTheme.typography.bodySmall)
                }
                Text("${score.points}", color = Paper, style = sign(28))
            }
        }
        item { Text("10 points for a finished trash week, 5 for each piece of extra work.", color = Muted, style = MaterialTheme.typography.bodySmall) }
        item { Heading("Your extra work", 24, Modifier.padding(top = 12.dp)) }
        item { SignButton("Add extra work (+5)", Modifier.fillMaxWidth()) { adding = true } }
        items(model.extraWork, key = { it.id }) { work ->
            Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(BoardBlue).clickable { editing = work }.padding(14.dp), Arrangement.SpaceBetween) {
                Text(work.note, Modifier.weight(1f).padding(end = 12.dp), color = Paper); Text(parseDay(work.date)?.short ?: work.date, color = Muted)
            }
        }
    }
    if (adding || editing != null) ExtraWorkSheet(model, editing) { adding = false; editing = null }
}

private val presets = listOf("Cleaned floor", "Cleaned counter top", "Cleaned sofa", "Cleaned kitchen", "Cleaned bathroom", "Extra trash removed")

@Composable
private fun ExtraWorkSheet(model: AppModel, work: ExtraWork?, close: () -> Unit) {
    var note by rememberSaveable { mutableStateOf(work?.note.orEmpty()) }
    var removing by remember { mutableStateOf(false) }
    val busy = "work" in model.busy
    AlertDialog(close, title = { Text(if (work == null) "Add extra work" else "Edit extra work") },
        confirmButton = { TextButton({ model.saveExtraWork(note.trim(), work, close) }, enabled = note.isNotBlank() && !busy) { Text("Save") } },
        dismissButton = {
            if (work != null) TextButton({ removing = true }, enabled = !busy) { Text("Remove", color = Coral) }
            TextButton(close) { Text("Cancel") }
        },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState())) {
                OutlinedTextField(note, { note = it.take(300) }, Modifier.fillMaxWidth(), label = { Text("What did you do?") })
                presets.forEach { preset ->
                    Text(preset, Modifier.fillMaxWidth().clickable { note = preset }.padding(vertical = 12.dp), color = if (note.trim() == preset) Accent else Paper)
                }
            }
        })
    if (work != null && removing) AlertDialog({ removing = false }, { TextButton({ model.removeExtraWork(work); close() }) { Text("Remove", color = Coral) } },
        dismissButton = { TextButton({ removing = false }) { Text("Keep") } }, title = { Text("Remove this entry?") },
        text = { Text(if (work.points > 0) "“${work.note}” and its ${work.points} points will be removed." else "“${work.note}” will be removed.") })
}

// Settings

/** Asks for Android's notification permission first when it's missing. */
@Composable
private fun rememberAllowed(denied: () -> Unit): ((() -> Unit) -> Unit) {
    val context = LocalContext.current
    var then by remember { mutableStateOf<() -> Unit>({}) }
    val ask = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { ok -> if (ok) then() else denied() }
    return { action ->
        when {
            Notifications.allowed(context) -> action()
            Build.VERSION.SDK_INT >= 33 -> { then = action; ask.launch(Manifest.permission.POST_NOTIFICATIONS) }
            else -> denied()
        }
    }
}

@Composable
private fun rememberPushSwitch(model: AppModel): (Boolean) -> Unit {
    val allowed = rememberAllowed { model.dismissPushInvite(); model.problem = NOT_ALLOWED }
    return { on -> if (on) allowed { model.setPush(true) } else model.setPush(false) }
}

private const val NOT_ALLOWED = "Allow notifications for Chore Board in Android's settings, then try again."

@Composable
private fun SettingsScreen(model: AppModel, openHousehold: () -> Unit) {
    val setPush = rememberPushSwitch(model)
    val allowed = rememberAllowed { model.problem = NOT_ALLOWED }
    var pickTime by remember { mutableStateOf(false) }
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp), Arrangement.spacedBy(16.dp)) {
        Heading("Settings", 34)
        if (model.config.people.isNotEmpty()) Panel {
            Choice("You are", model.mePerson?.name ?: "Choose", options = model.config.people.map { it.name to it }) { model.choose(it) }
        }
        Panel {
            SwitchRow("Alerts from the household", model.pushOn, model.pushAvailable) { setPush(it) }
            Note(when {
                !model.pushAvailable -> "This version can't receive alerts yet."
                model.pushProblem != null -> model.pushProblem!!
                model.pushOn && model.pushRegistered -> "On. You'll be told when the trash is full in your week, or when someone reminds you about shared costs."
                model.pushOn -> "Connecting…"
                else -> "Get told when the trash is full in your week, or when someone reminds you about shared costs."
            }, model.pushProblem != null)
            HorizontalDivider(color = Hairline)
            SwitchRow("Remind me on my duty days", model.remindersOn) { on -> if (on) allowed { model.setReminders(true) } else model.setReminders(false) }
            if (model.remindersOn) Row(Modifier.fillMaxWidth().clickable { pickTime = true }.padding(vertical = 8.dp), Arrangement.SpaceBetween) {
                Text("Around", color = Paper); Text("%02d:%02d".format(model.reminderMinutes / 60, model.reminderMinutes % 60), color = Accent)
            }
            Note("Reminders follow the rotation as of the last time you opened the app.")
        }
        Panel {
            Choice("Theme", model.appearance.label, options = Appearance.entries.map { it.label to it }) { model.choose(it) }
        }
        if (model.update != null) UpdatePanel(model) else Panel {
            Row(Modifier.fillMaxWidth(), Arrangement.SpaceBetween, Alignment.CenterVertically) {
                Text("Version ${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})", color = Paper)
                TextButton({ model.checkForUpdate(asked = true) }) { Text("Check for updates") }
            }
            model.updateNote?.let { Note(it) }
        }
        if (model.board != null) Panel {
            Text("People, dates and kitchen groups", Modifier.fillMaxWidth().clickable(onClick = openHousehold).padding(vertical = 8.dp), color = Accent)
            Note("Changes here are shared with everyone.")
        }
        SyncLine(model)
    }
    if (pickTime) {
        val time = rememberTimePickerState(model.reminderMinutes / 60, model.reminderMinutes % 60, is24Hour = true)
        AlertDialog({ pickTime = false }, { TextButton({ model.setReminderTime(time.hour * 60 + time.minute); pickTime = false }) { Text("OK") } },
            dismissButton = { TextButton({ pickTime = false }) { Text("Cancel") } }, text = { TimeInput(time) })
    }
}

@Composable
fun Note(text: String, bad: Boolean = false) = Text(text, color = if (bad) Coral else Muted, style = MaterialTheme.typography.bodySmall)

@Composable
private fun UpdatePanel(model: AppModel) {
    val release = model.update ?: return
    val progress = model.updateProgress
    Panel {
        Text("Version ${release.name} is ready", fontWeight = FontWeight.Bold, color = Paper)
        if (progress != null) LinearProgressIndicator({ progress }, Modifier.fillMaxWidth())
        SignButton(if (progress != null) "Downloading…" else "Update", Modifier.fillMaxWidth(), enabled = progress == null) { model.installUpdate() }
        Note(model.updateNote ?: "Your settings stay as they are.")
    }
}

/** Edits a copy of the shared settings. Nothing changes for the household until Save. */
@Composable
private fun HouseholdEditor(model: AppModel, close: () -> Unit) {
    val original = remember { model.config }
    var draft by remember { mutableStateOf(original) }
    var newName by rememberSaveable { mutableStateOf("") }
    var leaving by remember { mutableStateOf(false) }
    var confirmPairs by remember { mutableStateOf(false) }
    val leave = { if (draft == original) close() else leaving = true }
    BackHandler { leave() }
    val ids = draft.people.map { it.id }
    val free = draft.people.filter { p -> draft.groups.none { p.id in it.members } }
    fun add() { if (newName.isNotBlank()) { draft = draft.withPerson(newName.trim()); newName = "" } }
    fun group(id: Int, edit: (KitchenGroup) -> KitchenGroup) { draft = draft.copy(groups = draft.groups.map { if (it.id == id) edit(it) else it }) }

    Scaffold(containerColor = Wall, topBar = {
        TopAppBar({ Text("Household") }, navigationIcon = { TextButton(leave) { Text(if (draft == original) "Back" else "Cancel") } },
            actions = { TextButton({ model.save(draft, close) }, enabled = draft != original && "settings" !in model.busy) { Text("Save") } },
            colors = TopAppBarDefaults.topAppBarColors(containerColor = Wall, titleContentColor = Paper))
    }) { padding ->
        Column(Modifier.fillMaxSize().padding(padding).imePadding().verticalScroll(rememberScrollState()).padding(16.dp), Arrangement.spacedBy(16.dp)) {
            Panel {
                Heading("People, in trash order", 22)
                draft.people.forEachIndexed { i, person ->
                    key(person.id) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            OutlinedTextField(person.name, { name -> draft = draft.copy(people = draft.people.map { if (it.id == person.id) it.copy(name = name.take(30)) else it }) },
                                Modifier.weight(1f), singleLine = true)
                            IconButton({ draft = draft.copy(people = draft.people.toMutableList().apply { add(i - 1, removeAt(i)) }) }, enabled = i > 0) {
                                Icon(Icons.Default.KeyboardArrowUp, "Move ${person.name} up") }
                            IconButton({ draft = draft.copy(people = draft.people.toMutableList().apply { add(i + 1, removeAt(i)) }) }, enabled = i < draft.people.lastIndex) {
                                Icon(Icons.Default.KeyboardArrowDown, "Move ${person.name} down") }
                            IconButton({ draft = draft.copy(people = draft.people - person) }) { Icon(Icons.Default.Close, "Remove ${person.name}", tint = Coral) }
                        }
                    }
                }
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedTextField(newName, { newName = it.take(30) }, Modifier.weight(1f), label = { Text("Add a person") }, singleLine = true)
                    TextButton(::add, enabled = newName.isNotBlank()) { Text("Add") }
                }
                Note("This week's person stays on duty. Points of people you remove are kept but hidden.")
                SundayRow("First trash due date", draft.trashStart) { draft = draft.copy(trashStart = it) }
            }
            Panel {
                Heading("Kitchen", 22)
                Choice("New group", weeks(draft.kitchenWeeks), options = (1..8).map { weeks(it) to it }) { draft = draft.copy(kitchenWeeks = it) }
                SundayRow("First kitchen due date", draft.kitchenStart) { draft = draft.copy(kitchenStartDate = it) }
            }
            draft.groups.forEach { g ->
                key(g.id) {
                    Panel {
                        OutlinedTextField(g.name, { name -> group(g.id) { it.copy(name = name.take(24)) } }, Modifier.fillMaxWidth(), label = { Text("Group name") }, singleLine = true)
                        g.members.filter { it in ids }.forEach { id ->
                            Row(Modifier.fillMaxWidth(), Arrangement.SpaceBetween, Alignment.CenterVertically) {
                                Text(draft.nameOf(id), color = Paper)
                                IconButton({ group(g.id) { it.copy(members = it.members - id) } }) { Icon(Icons.Default.Close, "Take ${draft.nameOf(id)} out of ${g.name}", tint = Coral) }
                            }
                        }
                        if (free.isNotEmpty()) Choice("Add someone", "", options = free.map { it.name to it.id }) { id -> group(g.id) { it.copy(members = it.members + id) } }
                        TextButton({ draft = draft.copy(groups = draft.groups.filter { it.id != g.id }) }) { Text("Delete group", color = Coral) }
                    }
                }
            }
            SignButton("Add a kitchen group", Modifier.fillMaxWidth(), filled = false) { draft = draft.withGroup() }
            SignButton("Make pairs automatically", Modifier.fillMaxWidth(), filled = false) { if (draft.groups.isEmpty()) draft = draft.withPairs() else confirmPairs = true }
            if (draft.groups.isNotEmpty() && free.isNotEmpty()) Note("Not in a group: ${free.joinToString { it.name }}.")
        }
    }
    if (leaving) AlertDialog({ leaving = false }, { TextButton(close) { Text("Discard", color = Coral) } },
        dismissButton = { TextButton({ leaving = false }) { Text("Keep editing") } }, title = { Text("Discard your changes?") })
    if (confirmPairs) AlertDialog({ confirmPairs = false }, { TextButton({ draft = draft.withPairs(); confirmPairs = false }) { Text("Replace groups") } },
        dismissButton = { TextButton({ confirmPairs = false }) { Text("Cancel") } }, title = { Text("Replace the current groups with pairs?") })
}

private fun weeks(n: Int) = if (n == 1) "Every week" else "Every $n weeks"

/** Any day can be tapped; the Sunday of that week is used. */
@Composable
private fun SundayRow(label: String, day: LocalDate, pick: (LocalDate) -> Unit) = DayRow(label, day) { pick(it.dueSunday) }

@Composable
fun DayRow(label: String, day: LocalDate, pick: (LocalDate) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth().clickable { open = true }.padding(vertical = 12.dp), Arrangement.SpaceBetween) {
        Text(label, color = Paper); Text(day.format(DateTimeFormatter.ofPattern("d MMM yyyy")), color = Accent)
    }
    if (open) {
        val state = rememberDatePickerState(day.toEpochDay() * 86_400_000)
        DatePickerDialog({ open = false }, { TextButton({ state.selectedDateMillis?.let { pick(LocalDate.ofEpochDay(it / 86_400_000)) }; open = false }) { Text("OK") } }) { DatePicker(state) }
    }
}
