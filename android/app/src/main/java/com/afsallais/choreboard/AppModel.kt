package com.afsallais.choreboard

import android.app.Application
import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.edit
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import com.google.firebase.firestore.FirebaseFirestoreException
import com.google.firebase.firestore.FirebaseFirestoreException.Code
import com.google.firebase.FirebaseNetworkException
import com.google.firebase.messaging.FirebaseMessaging
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.tasks.await
import java.time.LocalDate
import java.time.LocalTime
import java.util.UUID

class AppModel(app: Application, private val backend: BoardBackend, /** False without google-services.json. */ val pushAvailable: Boolean, private val demo: Boolean = false) : AndroidViewModel(app) {
    private val prefs = app.getSharedPreferences("app", Context.MODE_PRIVATE)

    var board by mutableStateOf<BoardState?>(null); private set
    var syncProblem by mutableStateOf<String?>(null); private set
    var today by mutableStateOf(LocalDate.now()); private set
    var busy by mutableStateOf(emptySet<String>()); private set
    var extraWork by mutableStateOf(emptyList<ExtraWork>()); private set
    /** What went wrong with the last change. */
    var problem by mutableStateOf<String?>(null)

    /** The household member who uses this phone. */
    var me by mutableStateOf(if (prefs.contains("me")) prefs.getInt("me", 0) else null); private set
    val mePerson get() = config.people.firstOrNull { it.id == me }
    val config get() = board?.config ?: HouseConfig()

    var remindersOn by mutableStateOf(prefs.getBoolean("reminders", false)); private set
    var reminderMinutes by mutableStateOf(prefs.getInt("reminderMinutes", 18 * 60)); private set
    var pushOn by mutableStateOf(prefs.getBoolean("push", false)); private set
    var pushProblem by mutableStateOf<String?>(null); private set
    var pushRegistered by mutableStateOf(prefs.contains("pushRegistration")); private set
    private var pushAsked by mutableStateOf(prefs.getBoolean("pushAsked", false))
    val askAboutPush get() = pushAvailable && !pushOn && !pushAsked

    var appearance by mutableStateOf(runCatching { Appearance.valueOf(prefs.getString("appearance", null)!!) }.getOrDefault(Appearance.System)); private set
    fun choose(look: Appearance) { appearance = look; prefs.edit { putString("appearance", look.name) } }

    var shopping by mutableStateOf<List<ShoppingItem>?>(null); private set
    var expenses by mutableStateOf<List<Expense>?>(null); private set
    /** Why shopping or costs couldn't be loaded. */
    var sharedProblem by mutableStateOf<String?>(null); private set
    var remindedToday by mutableStateOf(emptySet<String>()); private set
    class Undo(val text: String, val action: () -> Unit)
    var undo by mutableStateOf<Undo?>(null)

    var update by mutableStateOf<Updater.Release?>(null); private set
    /** Null when nothing is downloading. */
    var updateProgress by mutableStateOf<Float?>(null); private set
    var updateNote by mutableStateOf<String?>(null); private set

    private var workJob: Job? = null
    private var planned: Any? = null

    init {
        viewModelScope.launch {
            while (isActive) {
                try {
                    backend.board().collect { fresh ->
                        board = fresh
                        syncProblem = null
                        today = LocalDate.now()
                        if (!demo && fresh.live) ChoreWidget.draw(getApplication(), fresh, today)
                        planReminders()
                        registerForPush()
                    }
                } catch (e: CancellationException) { throw e } catch (e: Exception) { syncProblem = explain(e) }
                delay(15_000)
            }
        }
        viewModelScope.launch { while (isActive) { delay(60_000); today = LocalDate.now() } }
        watchExtraWork()
    }

    fun choose(person: Person) {
        me = person.id
        prefs.edit { putInt("me", person.id) }
        watchExtraWork()
        planReminders()
        viewModelScope.launch { registerForPush() }
    }

    private fun watchExtraWork() {
        workJob?.cancel()
        extraWork = emptyList()
        val person = me ?: return
        workJob = viewModelScope.launch {
            while (isActive) {
                try { backend.extraWork(person).collect { extraWork = it } }
                catch (e: CancellationException) { throw e } catch (e: Exception) { /* the board shows the sync problem */ }
                delay(15_000)
            }
        }
    }

    private fun explain(e: Throwable): String = when {
        e is BoardProblem -> e.message!!
        e.cause is BoardProblem -> e.cause!!.message!!
        e is FirebaseNetworkException || e is FirebaseFirestoreException && e.code in setOf(Code.UNAVAILABLE, Code.DEADLINE_EXCEEDED) -> "You're offline. Try again when you have a connection."
        e is FirebaseFirestoreException && e.code == Code.PERMISSION_DENIED -> "Firebase refused access. This feature needs a new rule there; see docs/FIREBASE-RULES.md in the app's GitHub repository."
        else -> e.localizedMessage ?: "Something went wrong."
    }

    // Changes. The key marks a control as busy, so it can't be tapped twice.

    private fun change(key: String, after: () -> Unit = {}, work: suspend () -> Unit) {
        if (key in busy) return
        busy = busy + key
        viewModelScope.launch {
            try { work(); after() } catch (e: CancellationException) { throw e } catch (e: Exception) { problem = explain(e) } finally { busy = busy - key }
        }
    }

    fun setTrashDone(done: Boolean, due: LocalDate) {
        val person = board?.trashPerson(due) ?: return
        change("trash-$due") { backend.setTrashDone(done, due, person) }
    }
    fun setKitchenDone(done: Boolean, turn: KitchenTurn) = change("kitchen-${turn.due}") { backend.setKitchenDone(done, turn, config) }
    fun reassign(due: LocalDate, person: Person?) = change("reassign-$due") { backend.reassign(due, person) }
    fun sendAlert() {
        val due = today.dueSunday
        val person = board?.trashPerson(due) ?: return
        change("alert") { if (!backend.sendTrashAlert(due, person, mePerson)) problem = "Someone already sent an alert to ${person.name}." }
    }
    fun cancelAlert() { board?.pendingAlerts?.get(today.dueSunday)?.let { change("alert") { backend.cancelAlert(it) } } }
    fun saveExtraWork(note: String, editing: ExtraWork?, after: () -> Unit) {
        val person = mePerson ?: return
        change("work", after) { if (editing != null) backend.editExtraWork(editing.id, note) else backend.addExtraWork(note, person, today) }
    }
    fun removeExtraWork(work: ExtraWork) = change("work") { backend.removeExtraWork(work) }
    fun save(draft: HouseConfig, after: () -> Unit) {
        val current = board ?: return
        change("settings", after) { backend.save(SettingsPlan.check(draft, current, today)) }
    }

    // Shopping and costs. Collected only while they're on screen.

    suspend fun watchShopping() = watch(backend.shopping()) { shopping = it }
    suspend fun watchExpenses() = watch(backend.expenses()) { expenses = it }
    private suspend fun <T> watch(source: Flow<T>, show: (T) -> Unit) {
        while (true) {
            try { source.collect { show(it); sharedProblem = null } }
            catch (e: CancellationException) { throw e } catch (e: Exception) { sharedProblem = explain(e) }
            delay(10_000)
        }
    }

    private fun newId() = UUID.randomUUID().toString()
    fun saveShopping(items: List<ShoppingItem>) = change("shop-${items.firstOrNull()?.id}") { backend.saveShopping(items) }
    fun addShopping(name: String) = saveShopping(listOf(ShoppingItem(newId(), name, addedBy = me ?: -1)))
    fun removeShopping(items: List<ShoppingItem>) {
        if (items.isNotEmpty()) change("shop-remove", { undo = Undo(if (items.size == 1) "Removed ${items[0].name}" else "Removed ${items.size} items") { saveShopping(items) } }) { backend.removeShopping(items) }
    }

    fun newExpense() = Expense(newId(), "", 0, me ?: 0, config.people.map { it.id }, today)
    fun saveExpense(expense: Expense, after: () -> Unit = {}) = change("cost", after) { backend.saveExpense(expense) }
    fun removeExpense(e: Expense) = change("cost", { undo = Undo(if (e.isPayment) "Removed the payment" else "Removed ${e.title}") { saveExpense(e) } }) { backend.removeExpense(e) }
    fun settle(debt: Debt) = saveExpense(Expense(newId(), "Payment", debt.cents, debt.from, listOf(debt.to), today, isPayment = true))

    private fun key(debt: Debt) = "${debt.from}-${debt.to} $today"
    fun wasReminded(debt: Debt) = key(debt) in remindedToday
    fun remind(debts: List<Debt>) = change("remind") {
        val already = debts.filter { debt -> (!backend.remind(debt, config, today)).also { remindedToday = remindedToday + key(debt) } }
        if (already.isNotEmpty()) problem = already.joinToString(" and ") { config.nameOf(it.from) } + " already got a reminder today."
    }

    // Away

    /** Why this kitchen turn isn't the plain rotation, or who in the group is away. Null when there's nothing to say. */
    fun awayNote(turn: KitchenTurn): String? {
        val board = board ?: return null
        if (turn.skipped) return null
        val notes = mutableListOf<String>()
        board.kitchenSwap(turn.due)?.let { (group, due) ->
            notes += if (due > turn.due) "Covering for ${config.names(group)}, who take ${due.short}" else "Making up for ${config.names(group)}, who covered ${due.short}"
        }
        val away = turn.group.members.filter { board.isAway(it, turn.due) }
        if (away.isNotEmpty()) {
            val who = away.joinToString(" & ") { config.nameOf(it) } + if (away.size == 1) " is away" else " are away"
            notes += if (away.size == turn.group.members.size && board.kitchenFix(turn).isEmpty() && turn.due !in board.kitchenDone) "$who, and no other group can take it" else who
        }
        return notes.joinToString(". ").ifEmpty { null }
    }
    /** The button for a kitchen turn whose whole group is away but was never swapped, e.g. dates saved by an older version. */
    fun kitchenFixLabel(turn: KitchenTurn): String? {
        val board = board ?: return null
        val fix = board.kitchenFix(turn).ifEmpty { return null }
        if (awayEntry(turn) == null) return null
        if (fix.last().to == BoardState.SKIPPED) return "Mark as no cleaning"
        return config.activeGroups.firstOrNull { it.id == fix[0].to }?.let { "Give this week to ${config.names(it)}" }
    }
    fun fixKitchen(turn: KitchenTurn) {
        val board = board ?: return
        val absence = awayEntry(turn) ?: return
        val fix = board.kitchenFix(turn).ifEmpty { return }
        change("kitchen-${turn.due}") { backend.addKitchen(fix, absence) }
    }
    private fun awayEntry(turn: KitchenTurn) = board?.absences?.firstOrNull { it.personId in turn.group.members && it.covers(turn.due) }

    fun newAbsence(person: Int, from: LocalDate, to: LocalDate) = Absence(newId(), person, from, to)
    fun saveAbsence(absence: Absence, after: () -> Unit) = change("away", after) { backend.saveAbsence(absence, config) }
    fun cancelAbsence(absence: Absence) = change("away") { backend.cancelAbsence(absence, config) }

    // Updates

    /** Looks each time the app is opened (at most once a minute); the button in Settings always looks. */
    fun checkForUpdate(asked: Boolean) {
        val now = System.currentTimeMillis()
        if (!asked && (demo || BuildConfig.DEBUG || now - prefs.getLong("updateChecked", 0) < 60_000L)) return
        viewModelScope.launch {
            if (asked) updateNote = "Checking…"
            try {
                update = Updater.check(BuildConfig.VERSION_CODE)
                prefs.edit { putLong("updateChecked", if (update == null) now else 0) }
                updateNote = if (update == null && asked) "You have the latest version." else null
            } catch (e: CancellationException) { throw e } catch (e: Exception) { updateNote = if (asked) "Couldn't check for updates. Try again later." else null }
        }
    }

    fun installUpdate() {
        val release = update ?: return
        val context = getApplication<Application>()
        if (!Updater.allowed(context)) {
            updateNote = "Allow Chore Board to install updates, then come back and tap Update again."
            Updater.askToAllow(context)
            return
        }
        if (updateProgress != null) return
        updateProgress = 0f
        updateNote = null
        viewModelScope.launch {
            try { Updater.install(context, Updater.download(context, release) { updateProgress = it }) }
            catch (e: CancellationException) { throw e } catch (e: Exception) { updateNote = e.localizedMessage ?: "The download failed. Try again." }
            finally { updateProgress = null }
        }
    }

    // Reminders

    fun setReminders(on: Boolean) { remindersOn = on; prefs.edit { putBoolean("reminders", on) }; planReminders() }
    fun setReminderTime(minutes: Int) { reminderMinutes = minutes; prefs.edit { putInt("reminderMinutes", minutes) }; planReminders() }

    private fun planReminders() {
        val person = me
        val state = board
        if (!remindersOn || person == null) { if (planned != null || !remindersOn) ReminderWorker.cancel(getApplication()); planned = null; return }
        if (state == null) return
        val plan = ReminderWorker.plan(state, person, today)
        if (planned == plan to reminderMinutes) return
        planned = plan to reminderMinutes
        ReminderWorker.schedule(getApplication(), plan, LocalTime.of(reminderMinutes / 60, reminderMinutes % 60))
    }

    // Push

    fun dismissPushInvite() { pushAsked = true; prefs.edit { putBoolean("pushAsked", true) } }

    fun setPush(on: Boolean) {
        dismissPushInvite()
        pushOn = on
        pushProblem = null
        prefs.edit { putBoolean("push", on) }
        if (on) { viewModelScope.launch { registerForPush() }; return }
        val token = prefs.getString("pushToken", null)
        pushRegistered = false
        prefs.edit { remove("pushToken"); remove("pushRegistration") }
        if (token != null) change("push") { backend.unregisterDevice(token) }
    }

    /** Ties this phone to whoever is using it. Runs after every sync, but only writes when something changed. */
    private suspend fun registerForPush() {
        val person = mePerson ?: return
        if (!pushOn || !pushAvailable) return
        try {
            val token = FirebaseMessaging.getInstance().token.await()
            val registration = "2|$token|${person.id}|${person.name}"     // 2: registers as able to draw its own alerts
            if (prefs.getString("pushRegistration", null) == registration) { pushRegistered = true; return }
            val old = prefs.getString("pushToken", null)
            backend.registerDevice(token, person)
            prefs.edit { putString("pushToken", token); putString("pushRegistration", registration) }
            pushRegistered = true
            pushProblem = null
            if (old != null && old != token) backend.unregisterDevice(old)
        } catch (e: CancellationException) { throw e } catch (e: Exception) { pushProblem = "Couldn't register this phone. ${explain(e)}" }
    }
}
