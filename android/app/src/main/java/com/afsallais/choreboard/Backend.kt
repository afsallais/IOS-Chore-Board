package com.afsallais.choreboard

import com.google.firebase.Timestamp
import com.google.firebase.auth.FirebaseAuth
import com.google.firebase.firestore.DocumentReference
import com.google.firebase.firestore.DocumentSnapshot
import com.google.firebase.firestore.FieldValue
import com.google.firebase.firestore.FirebaseFirestore
import com.google.firebase.firestore.FirebaseFirestoreException
import com.google.firebase.firestore.MetadataChanges
import com.google.firebase.firestore.Query
import com.google.firebase.firestore.QuerySnapshot
import com.google.firebase.firestore.SetOptions
import com.google.firebase.firestore.Source
import com.google.firebase.firestore.Transaction
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.flow.catch
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.emitAll
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.tasks.await
import java.time.Instant
import java.time.LocalDate
import java.time.temporal.ChronoUnit
import java.util.Date

/** What the app needs from a board, so tests and screenshots can run without Firebase. */
interface BoardBackend {
    fun board(): Flow<BoardState>
    fun extraWork(person: Int): Flow<List<ExtraWork>>
    suspend fun setTrashDone(done: Boolean, due: LocalDate, person: Person)
    suspend fun setKitchenDone(done: Boolean, turn: KitchenTurn, config: HouseConfig)
    suspend fun reassign(due: LocalDate, person: Person?)
    /** Returns false when an alert was already pending. */
    suspend fun sendTrashAlert(due: LocalDate, onDuty: Person, reporter: Person?): Boolean
    suspend fun cancelAlert(id: String)
    suspend fun addExtraWork(note: String, person: Person, day: LocalDate)
    suspend fun editExtraWork(id: String, note: String)
    suspend fun removeExtraWork(work: ExtraWork)
    suspend fun save(plan: SettingsPlan)
    fun shopping(): Flow<List<ShoppingItem>>
    /** Adds the items, or puts back their latest version. Also used to undo a removal. */
    suspend fun saveShopping(items: List<ShoppingItem>)
    suspend fun removeShopping(items: List<ShoppingItem>)
    fun expenses(): Flow<List<Expense>>
    suspend fun saveExpense(expense: Expense)
    suspend fun removeExpense(expense: Expense)
    /** Asks the alert sender to remind whoever owes this. Returns false if they were already reminded today. */
    suspend fun remind(debt: Debt, config: HouseConfig, today: LocalDate): Boolean
    suspend fun saveAbsence(absence: Absence, config: HouseConfig)
    suspend fun cancelAbsence(absence: Absence, config: HouseConfig)
    /** Adds kitchen changes to dates already saved, for when they were saved without them. */
    suspend fun addKitchen(changes: List<Absence.KitchenChange>, absence: Absence)
    suspend fun registerDevice(token: String, person: Person)
    suspend fun unregisterDevice(token: String)
}

/**
 * Reads and writes the same documents, with the same point rules, as the web board.
 * Every change is a transaction: those fail at once when offline instead of waiting silently.
 */
class FirebaseBackend(private val db: FirebaseFirestore, private val auth: FirebaseAuth) : BoardBackend {
    private val now get() = FieldValue.serverTimestamp()
    private val merge = SetOptions.merge()

    private suspend fun signIn() { if (auth.currentUser == null) auth.signInAnonymously().await() }
    private suspend fun change(work: (Transaction) -> Unit) { signIn(); db.runTransaction<Unit?> { work(it); null }.await() }
    private fun Transaction.read(ref: DocumentReference): Map<String, Any?>? = get(ref).data
    private fun doc(path: String) = db.document(path)

    private fun DocumentReference.live(): Flow<DocumentSnapshot> = callbackFlow {
        val listener = addSnapshotListener(MetadataChanges.INCLUDE) { value, error -> if (error != null) close(error) else value?.let(::trySend) }
        awaitClose { listener.remove() }
    }
    private fun Query.live(): Flow<QuerySnapshot> = callbackFlow {
        val listener = addSnapshotListener { value, error -> if (error != null) close(error) else value?.let(::trySend) }
        awaitClose { listener.remove() }
    }
    private fun assigned(docs: List<DocumentSnapshot>) =
        docs.mapNotNull { d -> parseDay(d.id)?.let { day -> (d.get("assignedGroupId") as? Number)?.let { day to it.toInt() } } }.toMap()
    private fun completed(docs: QuerySnapshot) = docs.filter { it.get("completed") == true }.mapNotNull { parseDay(it.id) }.toSet()

    override fun board(): Flow<BoardState> = flow {
        signIn()
        val parts = combine(doc("settings/config").live(), db.collection("duties").live(), db.collection("kitchenDuties").live()) { config, duties, kitchen ->
            BoardState(HouseConfig.from(config.data.orEmpty()), completed(duties), completed(kitchen), kitchenAssigned = assigned(kitchen.documents), live = !config.metadata.isFromCache)
        }
        emitAll(combine(parts, db.collection("dutyOverrides").live(), db.collection("leaderboard").live(),
            db.collection("alerts").whereEqualTo("status", "pending").live(), absences()) { state, overrides, scores, alerts, absences ->
            state.copy(
                overrides = overrides.mapNotNull { d -> parseDay(d.id)?.let { day -> (d.get("personIndex") as? Number)?.let { day to it.toInt() } } }.toMap(),
                scores = scores.mapNotNull { d -> d.id.toIntOrNull()?.let { it to Score.from(d.data) } }.toMap(),
                pendingAlerts = alerts.mapNotNull { d -> parseDay(d.get("dueDate"))?.let { it to d.id } }.toMap(),
                absences = absences,
            )
        })
    }

    /** Empty while the Firebase rules don't allow this collection: the board itself must still load. */
    private fun absences(): Flow<List<Absence>> = db.collection("absences").live().map { docs ->
        docs.mapNotNull { d ->
            val changes = (d.get("changes") as? List<*>).orEmpty().mapNotNull { item ->
                val c = item as? Map<*, *> ?: return@mapNotNull null
                Absence.Change(parseDay(c["due"]) ?: return@mapNotNull null, (c["to"] as? Number)?.toInt() ?: return@mapNotNull null, (c["before"] as? Number)?.toInt())
            }
            val kitchen = (d.get("kitchenChanges") as? List<*>).orEmpty().mapNotNull { item ->
                val c = item as? Map<*, *> ?: return@mapNotNull null
                Absence.KitchenChange(parseDay(c["due"]) ?: return@mapNotNull null, (c["to"] as? Number)?.toInt() ?: return@mapNotNull null,
                    (c["before"] as? Number)?.toInt(), parseDay(c["partner"]))
            }
            Absence(d.id, (d.get("personIndex") as? Number)?.toInt() ?: return@mapNotNull null, parseDay(d.get("from")) ?: return@mapNotNull null,
                parseDay(d.get("to")) ?: return@mapNotNull null, changes, kitchen)
        }.sortedWith(compareBy({ it.from }, { it.id }))
    }.catch { e -> if (e is FirebaseFirestoreException && e.code == FirebaseFirestoreException.Code.PERMISSION_DENIED) emit(emptyList()) else throw e }

    /** Just enough for the widget: this week, next week and the current kitchen turn. */
    suspend fun week(today: LocalDate): BoardState {
        signIn()
        suspend fun read(path: String) = doc(path).get(Source.SERVER).await().data.orEmpty()
        val due = today.dueSunday
        val config = HouseConfig.from(read("settings/config"))
        val turn = config.kitchenTurn(today)
        val kitchen = turn?.let { read("kitchenDuties/${it.due}") }.orEmpty()
        return BoardState(config, if (read("duties/$due")["completed"] == true) setOf(due) else emptySet(),
            if (turn != null && kitchen["completed"] == true) setOf(turn.due) else emptySet(),
            listOf(due, due.plusWeeks(1)).mapNotNull { day -> (read("dutyOverrides/$day")["personIndex"] as? Number)?.let { day to it.toInt() } }.toMap(),
            kitchenAssigned = listOfNotNull(turn?.let { t -> (kitchen["assignedGroupId"] as? Number)?.let { t.due to it.toInt() } }).toMap())
    }

    // Shopping

    override fun shopping(): Flow<List<ShoppingItem>> = flow {
        signIn()
        emitAll(db.collection("shopping").live().map { docs ->
            docs.map { d -> ShoppingItem(d.id, d.getString("name").orEmpty(), d.get("bought") == true, d.data.int("addedBy"), time(d)) }
                .sortedWith(compareBy({ it.createdAt }, { it.id }))
        })
    }

    private fun time(d: DocumentSnapshot) = (d.get("createdAt") as? Timestamp)?.toDate()?.time ?: 0

    override suspend fun saveShopping(items: List<ShoppingItem>) = change { tx ->
        items.forEach { tx.set(doc("shopping/${it.id}"), mapOf("name" to it.name, "bought" to it.bought, "addedBy" to it.addedBy, "createdAt" to Timestamp(Date(it.createdAt)), "updatedAt" to now)) }
    }
    override suspend fun removeShopping(items: List<ShoppingItem>) = change { tx -> items.forEach { tx.delete(doc("shopping/${it.id}")) } }

    // Shared costs

    override fun expenses(): Flow<List<Expense>> = flow {
        signIn()
        emitAll(db.collection("expenses").live().map { docs ->
            docs.mapNotNull { d ->
                Expense(d.id, d.getString("title").orEmpty(), d.data.int("cents").takeIf { it > 0 } ?: return@mapNotNull null,
                    (d.get("paidBy") as? Number)?.toInt() ?: return@mapNotNull null, (d.get("sharedBy") as? List<*>).orEmpty().mapNotNull { (it as? Number)?.toInt() },
                    parseDay(d.get("date")) ?: return@mapNotNull null, d.get("isPayment") == true, time(d))
            }.sortedWith(compareByDescending<Expense> { it.date }.thenByDescending { it.createdAt }.thenByDescending { it.id })
        })
    }

    override suspend fun saveExpense(expense: Expense) = change { tx ->
        tx.set(doc("expenses/${expense.id}"), mapOf("title" to expense.title, "cents" to expense.cents, "currency" to "EUR", "paidBy" to expense.paidBy,
            "sharedBy" to expense.sharedBy, "date" to expense.date.toString(), "isPayment" to expense.isPayment, "createdAt" to Timestamp(Date(expense.createdAt)), "updatedAt" to now))
    }
    override suspend fun removeExpense(expense: Expense) = change { it.delete(doc("expenses/${expense.id}")) }

    override suspend fun remind(debt: Debt, config: HouseConfig, today: LocalDate): Boolean {
        // One document per pair per day keeps reminders from turning into nagging.
        val ref = doc("nudges/cost_${debt.from}_${debt.to}_$today")
        var sent = false
        change { tx ->
            sent = tx.read(ref) == null
            if (sent) tx.set(ref, mapOf("type" to "cost_reminder", "status" to "pending", "cents" to debt.cents, "toIndex" to debt.from, "toName" to config.nameOf(debt.from),
                "fromIndex" to debt.to, "fromName" to config.nameOf(debt.to), "createdAt" to now))
        }
        return sent
    }

    // Away

    private fun Transaction.override(due: LocalDate, person: Int, config: HouseConfig) =
        set(doc("dutyOverrides/$due"), mapOf("personIndex" to person, "personName" to config.nameOf(person), "updatedAt" to now))

    private fun Transaction.assign(due: LocalDate, group: Int?) =
        set(doc("kitchenDuties/$due"), mapOf("assignedGroupId" to group, "updatedAt" to now), SetOptions.merge())

    private fun encode(changes: List<Absence.KitchenChange>) =
        changes.map { mapOf("due" to it.due.toString(), "to" to it.to, "before" to it.before, "partner" to it.partner?.toString()) }

    override suspend fun addKitchen(changes: List<Absence.KitchenChange>, absence: Absence) = change { tx ->
        tx.set(doc("absences/${absence.id}"), mapOf("kitchenChanges" to encode(absence.kitchenChanges + changes)), SetOptions.merge())
        changes.forEach { tx.assign(it.due, it.to) }
    }

    override suspend fun saveAbsence(absence: Absence, config: HouseConfig) = change { tx ->
        tx.set(doc("absences/${absence.id}"), mapOf("personIndex" to absence.personId, "personName" to config.nameOf(absence.personId), "from" to absence.from.toString(),
            "to" to absence.to.toString(), "changes" to absence.changes.map { mapOf("due" to it.due.toString(), "to" to it.to, "before" to it.before) },
            "kitchenChanges" to encode(absence.kitchenChanges),
            "createdAt" to now))
        absence.changes.forEach { tx.override(it.due, it.to, config) }
        absence.kitchenChanges.forEach { tx.assign(it.due, it.to) }
    }

    /** Puts swapped weeks back, except swaps where a week is already done or was changed again since. */
    override suspend fun cancelAbsence(absence: Absence, config: HouseConfig) = change { tx ->
        // Weeks were swapped in pairs; undoing only one half would be unfair to someone.
        val undo = absence.changes.chunked(2).filter { pair ->
            pair.size == 2 && pair.map { c -> tx.read(doc("dutyOverrides/${c.due}"))?.int("personIndex") == c.to && tx.read(doc("duties/${c.due}"))?.get("completed") != true }.all { it }
        }
        // Kitchen swaps go back together; a turn with no cleaning goes back alone.
        val kitchen = absence.kitchenChanges.toMutableList()
        val back = mutableListOf<Absence.KitchenChange>()
        while (kitchen.isNotEmpty()) {
            val first = kitchen.first()
            val group = kitchen.filter { it.due == first.due || it.due == first.partner }
            kitchen.removeAll(group)
            if (group.all { c -> tx.read(doc("kitchenDuties/${c.due}")).let { it != null && (it["assignedGroupId"] as? Number)?.toInt() == c.to && it["completed"] != true } }) back += group
        }
        undo.flatten().forEach { c -> if (c.before != null) tx.override(c.due, c.before, config) else tx.delete(doc("dutyOverrides/${c.due}")) }
        back.forEach { tx.assign(it.due, it.before) }
        tx.delete(doc("absences/${absence.id}"))
    }

    // Duties

    /** +10 points when a week goes from open to done, −10 when it goes back. */
    override suspend fun setTrashDone(done: Boolean, due: LocalDate, person: Person) = change { tx ->
        val dutyRef = doc("duties/$due")
        val boardRef = doc("leaderboard/${person.id}")
        val duty = tx.read(dutyRef)
        val board = tx.read(boardRef).orEmpty()
        // Someone else may have tapped first: never award or remove points twice.
        if ((duty?.get("completed") == true) == done) return@change

        val refs = (board["awardedRefs"] as? List<*>).orEmpty().toMutableList()
        val award = "$due|assigned duty"
        var points = board.count("points")
        var duties = board.count("dutiesCompleted")
        if (done) {
            if (award !in refs) { points += 10; duties += 1; refs += award }
        } else {
            points = maxOf(0, points - 10)
            duties = maxOf(0, duties - 1)
            refs -= award
        }
        tx.set(dutyRef, mapOf("completed" to done, "personIndex" to person.id, "personName" to person.name,
            "completedBy" to if (done) person.name else "", "completedAt" to if (done) now else null, "updatedAt" to now), merge)
        tx.set(boardRef, counters(board, person) + mapOf("points" to points, "dutiesCompleted" to duties, "awardedRefs" to refs), merge)
    }

    /** All leaderboard fields, unchanged; callers overwrite the ones they change. */
    private fun counters(board: Map<String, Any?>, person: Person): Map<String, Any?> = mapOf(
        "name" to person.name, "points" to board.count("points"), "dutiesCompleted" to board.count("dutiesCompleted"),
        "extraDuties" to board.count("extraDuties"), "alertsHandled" to board.count("alertsHandled"),
        "achievements" to (board["achievements"] as? List<*>).orEmpty(), "awardedRefs" to (board["awardedRefs"] as? List<*>).orEmpty(), "updatedAt" to now)

    override suspend fun setKitchenDone(done: Boolean, turn: KitchenTurn, config: HouseConfig) = change { tx ->
        tx.set(doc("kitchenDuties/${turn.due}"), mapOf("completed" to done, "groupId" to turn.group.id, "groupName" to turn.group.name,
            "members" to turn.group.members.map(config::nameOf), "completedAt" to if (done) now else null, "updatedAt" to now), merge)
    }

    override suspend fun reassign(due: LocalDate, person: Person?) = change { tx ->
        val ref = doc("dutyOverrides/$due")
        if (person == null) tx.delete(ref)
        else tx.set(ref, mapOf("personIndex" to person.id, "personName" to person.name, "updatedAt" to now))
    }

    // Alerts

    override suspend fun sendTrashAlert(due: LocalDate, onDuty: Person, reporter: Person?): Boolean {
        signIn()
        val pending = db.collection("alerts").whereEqualTo("dueDate", due.toString()).whereEqualTo("status", "pending").limit(1).get(Source.SERVER).await()
        if (!pending.isEmpty) return false
        change { tx ->
            tx.set(db.collection("alerts").document(), mapOf("type" to "trash_full", "dueDate" to due.toString(),
                "dutyPersonIndex" to onDuty.id, "dutyPerson" to onDuty.name, "reportedByIndex" to (reporter?.id ?: -1),
                "reportedBy" to (reporter?.name ?: "A household member"), "status" to "pending", "createdAt" to now))
        }
        return true
    }

    override suspend fun cancelAlert(id: String) = change { it.update(doc("alerts/$id"), mapOf("status" to "cancelled", "cancelledAt" to now)) }

    // Extra work (+5 each)

    override fun extraWork(person: Int): Flow<List<ExtraWork>> = flow {
        signIn()
        db.collection("extraWork").whereEqualTo("personIndex", person).live().collect { docs ->
            emit(docs.map { d ->
                ExtraWork(d.id, person, d.getString("note").orEmpty(), d.getString("date").orEmpty(), d.data.count("pointsAwarded"),
                    d.getTimestamp("createdAt", DocumentSnapshot.ServerTimestampBehavior.ESTIMATE)?.toDate()?.time ?: 0)
            }.sortedWith(compareByDescending<ExtraWork> { it.date }.thenByDescending { it.createdAt }))
        }
    }

    override suspend fun addExtraWork(note: String, person: Person, day: LocalDate) {
        val key = "${day}_${person.id}"
        val workRef = db.collection("extraWork").document()
        change { tx ->
            val dayRef = doc("extraDuties/$key")
            val boardRef = doc("leaderboard/${person.id}")
            val count = tx.read(dayRef).orEmpty().count("count") + 1
            val board = tx.read(boardRef).orEmpty()
            val refs = (board["awardedRefs"] as? List<*>).orEmpty()
            val ref = "${key}_$count|extra voluntary duty"
            if (ref in refs) throw BoardProblem("This extra work already has its points.")
            tx.set(dayRef, mapOf("personIndex" to person.id, "personName" to person.name, "date" to day.toString(), "count" to count, "updatedAt" to now), merge)
            tx.set(boardRef, counters(board, person) + mapOf("points" to board.count("points") + 5,
                "extraDuties" to board.count("extraDuties") + 1, "awardedRefs" to refs + ref), merge)
            tx.set(workRef, mapOf("personIndex" to person.id, "personName" to person.name, "date" to day.toString(), "note" to note,
                "pointsAwarded" to 5, "scoreRef" to ref, "extraDutyEntryId" to key, "extraDutyNumber" to count, "createdAt" to now, "updatedAt" to now))
        }
    }

    override suspend fun editExtraWork(id: String, note: String) =
        change { it.update(doc("extraWork/$id"), mapOf("note" to note, "updatedAt" to now, "editedAt" to now)) }

    override suspend fun removeExtraWork(work: ExtraWork) = change { tx ->
        val ref = doc("extraWork/${work.id}")
        val data = tx.read(ref) ?: throw BoardProblem("This entry was already removed.")
        val awarded = data.count("pointsAwarded")
        if (awarded > 0) {
            val boardRef = doc("leaderboard/${work.personId}")
            val dayRef = doc("extraDuties/" + (data["extraDutyEntryId"] as? String ?: "${data["date"]}_${work.personId}"))
            val board = tx.read(boardRef).orEmpty()
            val day = tx.read(dayRef)
            tx.set(boardRef, mapOf("points" to maxOf(0, board.count("points") - awarded), "extraDuties" to maxOf(0, board.count("extraDuties") - 1),
                "awardedRefs" to (board["awardedRefs"] as? List<*>).orEmpty() - data["scoreRef"], "updatedAt" to now), merge)
            if (day != null) {
                val left = day.count("count") - 1
                if (left <= 0) tx.delete(dayRef) else tx.set(dayRef, mapOf("count" to left, "updatedAt" to now), merge)
            }
        }
        tx.delete(ref)
    }

    // Settings and push

    override suspend fun save(plan: SettingsPlan) = change { tx ->
        val c = plan.config
        tx.set(doc("settings/config"), mapOf(
            "names" to c.people.map { it.name }, "ids" to c.people.map { it.id }, "nextId" to c.nextPersonId, "startDate" to c.trashStart.toString(),
            "kitchen" to mapOf("intervalWeeks" to c.kitchenWeeks, "startDate" to c.kitchenStart.toString(), "nextGroupId" to c.nextGroupId,
                "groups" to c.groups.map { mapOf("id" to it.id, "name" to it.name, "members" to it.members) }),
            "updatedAt" to Instant.now().truncatedTo(ChronoUnit.MILLIS).toString()), merge)
        plan.keepOnDuty?.let {
            tx.set(doc("dutyOverrides/${plan.due}"), mapOf("personIndex" to it.id, "personName" to it.name, "updatedAt" to now))
        }
    }

    /** Same document the web app writes, so the existing alert sender finds it. */
    override suspend fun registerDevice(token: String, person: Person) = change {
        it.set(doc("devices/$token"), mapOf("token" to token, "personIndex" to person.id, "personName" to person.name, "platform" to "android-app",
            // This version draws alerts itself, which is what puts a button on them.
            "dataOnly" to true, "updatedAt" to now), merge)
    }
    override suspend fun unregisterDevice(token: String) = change { it.delete(doc("devices/$token")) }
}
