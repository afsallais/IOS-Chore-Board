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
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.tasks.await
import java.time.LocalDate
import java.time.LocalTime

class AppModel(app: Application, private val backend: BoardBackend, /** False without google-services.json. */ val pushAvailable: Boolean) : AndroidViewModel(app) {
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
        e is FirebaseFirestoreException && e.code == Code.PERMISSION_DENIED -> "Firebase refused access."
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
            val registration = "$token|${person.id}|${person.name}"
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
