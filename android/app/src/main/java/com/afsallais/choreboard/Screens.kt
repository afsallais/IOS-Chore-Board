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
private fun PanelTitle(title: String, detail: String) = Row(Modifier.fillMaxWidth(), Arrangement.SpaceBetween, Alignment.Bottom) {
    Heading(title); Text(detail, color = Muted, style = MaterialTheme.typography.bodyMedium)
}

@Composable
private fun DueLine(due: LocalDate, today: LocalDate, done: Boolean) = Row(Modifier.fillMaxWidth(), Arrangement.SpaceBetween, Alignment.CenterVertically) {
    Text(due.long, Modifier.weight(1f), color = Paper, fontWeight = FontWeight.Bold)
    val days = daysBetween(today, due)
    when {
        done -> Tag("✓ Done", GoFill)
        days <= 0 -> Tag("Due today", CoralFill)
        days == 1 -> Tag("Due tomorrow")
        else -> Tag("Due in $days days")
    }
}

@Composable
private fun UpNext(turns: List<Pair<String, LocalDate>>) = Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
    HorizontalDivider(color = Hairline)
    turns.forEach { (who, due) ->
        Row(Modifier.fillMaxWidth(), Arrangement.SpaceBetween, Alignment.CenterVertically) {
            Text(who, Modifier.weight(1f), color = Paper, style = sign(20)); Text(due.short, color = Muted, style = MaterialTheme.typography.bodyMedium)
        }
    }
}

@Composable
private fun DoneButton(done: Boolean, busy: Boolean, onClick: () -> Unit) =
    SignButton(if (busy) "Saving…" else if (done) "Undo" else "Mark as done", Modifier.fillMaxWidth(), if (done) Muted else null, !done, !busy, onClick)

@Composable
private fun TrashPanel(model: AppModel) {
    val board = model.board ?: return
    val due = model.today.dueSunday
    val done = due in board.trashDone
    val who = board.trashPerson(due)
    val alertBusy = "alert" in model.busy
    var confirm by remember { mutableStateOf(false) }
    Panel {
        PanelTitle("Trash", if (who?.id == model.me) "Your week" else "This week")
        FlapNames(listOf(who?.name ?: "—"))
        DueLine(due, model.today, done)
        DoneButton(done, "trash-$due" in model.busy) { model.setTrashDone(!done, due) }
        if (due in board.pendingAlerts) {
            Text("${who?.name} has been told the trash is full.", color = Coral)
            SignButton("Cancel the alert", Modifier.fillMaxWidth(), Coral, filled = false, enabled = !alertBusy) { model.cancelAlert() }
        } else if (!done) SignButton("Trash is full", Modifier.fillMaxWidth(), Coral, filled = false, enabled = !alertBusy) { confirm = true }
        UpNext((1L..3L).map { (board.trashPerson(due.plusWeeks(it))?.name ?: "—") to due.plusWeeks(it) })
    }
    if (confirm) AlertDialog({ confirm = false }, { TextButton({ confirm = false; model.sendAlert() }) { Text("Send alert") } },
        dismissButton = { TextButton({ confirm = false }) { Text("Cancel") } }, title = { Text("Alert ${who?.name}?") },
        text = { Text("They get a notification within a few minutes, if they turned alerts on.") })
}

@Composable
private fun KitchenPanel(model: AppModel) {
    val board = model.board ?: return
    val turn = board.config.kitchenTurn(model.today)
    if (turn == null) { Panel { Heading("Kitchen"); Text("No kitchen groups yet. Add them under Settings.", color = Muted) }; return }
    val done = turn.due in board.kitchenDone
    Panel {
        PanelTitle("Kitchen", turn.group.name)
        FlapNames(turn.group.members.map(board.config::nameOf))
        model.awayNote(turn)?.let { Text(it, color = Muted, style = MaterialTheme.typography.bodyMedium) }
        DueLine(turn.due, model.today, done)
        DoneButton(done, "kitchen-${turn.due}" in model.busy) { model.setKitchenDone(!done, turn) }
        UpNext((1..3).mapNotNull { board.config.kitchenTurn(turn.index + it) }.map { board.config.names(it.group) to it.due })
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
                val turn = board.config.kitchenTurn(due)?.takeIf { it.due == due }
                val person = board.trashPerson(due)
                Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(if (due == model.today.dueSunday) Frame else BoardBlue)
                    .clickable { open = due }.padding(14.dp), Arrangement.spacedBy(14.dp), Alignment.CenterVertically) {
                    Column(Modifier.width(40.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                        Text("${due.dayOfMonth}", color = Paper, style = sign(28)); Text("Sun", color = Muted, style = MaterialTheme.typography.bodySmall)
                    }
                    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        DutyLine(rememberVectorPainter(Icons.Default.Delete), person?.name ?: "—", due in board.trashDone, person?.id == model.me, board.override(due) != null)
                        if (turn != null) DutyLine(painterResource(R.drawable.ic_kitchen), board.config.names(turn.group), due in board.kitchenDone, model.me in turn.group.members, false)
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
            board.config.kitchenTurn(due)?.takeIf { it.due == due }?.let { turn ->
                HorizontalDivider(color = Hairline)
                SwitchRow("Kitchen done by ${board.config.names(turn.group)}", due in board.kitchenDone, "kitchen-$due" !in model.busy) { model.setKitchenDone(it, turn) }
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
