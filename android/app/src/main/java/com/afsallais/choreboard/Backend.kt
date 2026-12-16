package com.afsallais.choreboard

import com.google.firebase.auth.FirebaseAuth
import com.google.firebase.firestore.DocumentReference
import com.google.firebase.firestore.DocumentSnapshot
import com.google.firebase.firestore.FieldValue
import com.google.firebase.firestore.FirebaseFirestore
import com.google.firebase.firestore.MetadataChanges
import com.google.firebase.firestore.Query
import com.google.firebase.firestore.QuerySnapshot
import com.google.firebase.firestore.SetOptions
import com.google.firebase.firestore.Source
import com.google.firebase.firestore.Transaction
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.emitAll
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.tasks.await
import java.time.Instant
import java.time.LocalDate
import java.time.temporal.ChronoUnit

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
    private fun completed(docs: QuerySnapshot) = docs.filter { it.get("completed") == true }.mapNotNull { parseDay(it.id) }.toSet()

    override fun board(): Flow<BoardState> = flow {
        signIn()
        val parts = combine(doc("settings/config").live(), db.collection("duties").live(), db.collection("kitchenDuties").live()) { config, duties, kitchen ->
            BoardState(HouseConfig.from(config.data.orEmpty()), completed(duties), completed(kitchen), live = !config.metadata.isFromCache)
        }
        emitAll(combine(parts, db.collection("dutyOverrides").live(), db.collection("leaderboard").live(),
            db.collection("alerts").whereEqualTo("status", "pending").live()) { state, overrides, scores, alerts ->
            state.copy(
                overrides = overrides.mapNotNull { d -> parseDay(d.id)?.let { day -> (d.get("personIndex") as? Number)?.let { day to it.toInt() } } }.toMap(),
                scores = scores.mapNotNull { d -> d.id.toIntOrNull()?.let { it to Score.from(d.data) } }.toMap(),
                pendingAlerts = alerts.mapNotNull { d -> parseDay(d.get("dueDate"))?.let { it to d.id } }.toMap(),
            )
        })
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
        it.set(doc("devices/$token"), mapOf("token" to token, "personIndex" to person.id, "personName" to person.name, "platform" to "android-app", "updatedAt" to now), merge)
    }
    override suspend fun unregisterDevice(token: String) = change { it.delete(doc("devices/$token")) }
}
