package com.afsallais.choreboard

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.google.firebase.FirebaseApp
import com.google.firebase.FirebaseOptions
import com.google.firebase.auth.FirebaseAuth
import com.google.firebase.firestore.FirebaseFirestore
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.coroutines.tasks.await
import kotlinx.coroutines.withTimeout
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.net.HttpURLConnection
import java.net.URL
import java.time.LocalDate

/** Runs the real reads and writes against a Firebase emulator with a throwaway project, never the household's data. */
@RunWith(AndroidJUnit4::class)
class BackendTest {
    companion object {
        private const val HOST = "10.0.2.2"   // the computer running the Android emulator
        private const val PROJECT = "demo-chore-board"
        private val app = FirebaseApp.initializeApp(InstrumentationRegistry.getInstrumentation().targetContext,
            FirebaseOptions.Builder().setProjectId(PROJECT).setApplicationId("1:1:android:1").setApiKey("emulator").build(), "test")
        val db = FirebaseFirestore.getInstance(app).apply { useEmulator(HOST, 8080) }
        val backend = FirebaseBackend(db, FirebaseAuth.getInstance(app).apply { useEmulator(HOST, 9099) })
    }

    private val anna = Person(0, "Anna")
    private val ben = Person(4, "Ben")
    private val today = LocalDate.of(2026, 12, 16)
    private val due = today.dueSunday

    @Before fun empty() {
        val request = URL("http://$HOST:8080/emulator/v1/projects/$PROJECT/databases/(default)/documents").openConnection() as HttpURLConnection
        request.requestMethod = "DELETE"
        assertEquals(200, request.responseCode)
    }

    private fun test(body: suspend () -> Unit) = runBlocking { withTimeout(30_000) { body() } }
    private suspend fun until(check: (BoardState) -> Boolean) = backend.board().first { it.live && check(it) }
    private suspend fun doc(path: String) = db.document(path).get(com.google.firebase.firestore.Source.SERVER).await().data

    @Test fun trashPointsAreGivenOnceAndTakenBack() = test {
        backend.registerDevice("seed", anna)   // signs in
        db.document("leaderboard/0").set(mapOf("points" to 7, "alertsHandled" to 2, "awardedRefs" to listOf("old"))).await()
        backend.setTrashDone(true, due, anna)
        backend.setTrashDone(true, due, anna)
        var state = until { due in it.trashDone && it.scores[0]?.points == 17 }
        assertEquals(Score(17, 1, 0, 2), state.scores[0])
        assertEquals(listOf("old", "2026-12-20|assigned duty"), doc("leaderboard/0")!!["awardedRefs"])
        assertTrue(doc("duties/$due")!!["completedAt"] != null)
        backend.setTrashDone(false, due, anna)
        state = until { due !in it.trashDone && it.scores[0]?.points == 7 }
        assertEquals(Score(7, 0, 0, 2), state.scores[0])
        assertNull(doc("duties/$due")!!["completedAt"])
    }

    @Test fun tappingTogetherScoresOnce() = test {
        kotlinx.coroutines.coroutineScope { (1..3).map { async { backend.setTrashDone(true, due, anna) } }.awaitAll() }
        assertEquals(10, Score.from(doc("leaderboard/0")!!).points)
    }

    @Test fun extraWork() = test {
        backend.addExtraWork("Cleaned sofa", ben, today)
        backend.addExtraWork("Cleaned floor", ben, today)
        val work = backend.extraWork(4).first { it.size == 2 }
        assertEquals(Score(10, 0, 2), Score.from(doc("leaderboard/4")!!))
        backend.editExtraWork(work[1].id, "Cleaned the sofa")
        backend.removeExtraWork(work[0])
        assertEquals(1, doc("extraDuties/2026-12-16_4")!!.int("count"))
        val left = backend.extraWork(4).first { it.size == 1 && it[0].note == "Cleaned the sofa" }
        backend.removeExtraWork(left[0])
        assertEquals(Score(), Score.from(doc("leaderboard/4")!!))
        assertNull(doc("extraDuties/2026-12-16_4"))
        assertTrue(runCatching { backend.removeExtraWork(left[0]) }.isFailure)
    }

    @Test fun alertsReassignKitchenAndSettings() = test {
        assertTrue(backend.sendTrashAlert(due, anna, ben))
        assertFalse(backend.sendTrashAlert(due, anna, null))
        val id = until { due in it.pendingAlerts }.pendingAlerts.getValue(due)
        assertEquals("trash_full", doc("alerts/$id")!!["type"])
        backend.cancelAlert(id)
        val empty = until { it.pendingAlerts.isEmpty() }
        assertEquals("cancelled", doc("alerts/$id")!!["status"])

        val config = HouseConfig(listOf(anna, ben), 5).withPairs()
        backend.save(SettingsPlan.check(config, empty, today))
        val turn = config.kitchenTurn(today)!!
        backend.setKitchenDone(true, turn, config)
        backend.reassign(due, ben)
        val state = until { it.config.people.size == 2 && it.overrides.isNotEmpty() && it.kitchenDone.isNotEmpty() }
        assertEquals(config.groups, state.config.groups)
        assertEquals(ben, state.trashPerson(today))
        assertEquals(setOf(turn.due), state.kitchenDone)
        backend.reassign(due, null)
        backend.setKitchenDone(false, turn, config)
        until { it.overrides.isEmpty() && it.kitchenDone.isEmpty() }
    }

    @Test fun shoppingCostsAndReminders() = test {
        val paper = ShoppingItem("p", "Toilet paper", addedBy = 0, createdAt = 100)
        val soap = ShoppingItem("s", "Dish soap", addedBy = 4, createdAt = 200)
        backend.saveShopping(listOf(soap, paper))
        assertEquals(listOf(paper, soap), backend.shopping().first { it.size == 2 })
        backend.removeShopping(listOf(paper, soap))
        backend.shopping().first { it.isEmpty() }
        backend.saveShopping(listOf(soap.copy(bought = true)))
        assertEquals(listOf(soap.copy(bought = true)), backend.shopping().first { it.isNotEmpty() })

        val config = HouseConfig(listOf(anna, ben), 5)
        val expense = Expense("e", "Bin bags", 501, 0, listOf(0, 4), today, createdAt = 100)
        backend.saveExpense(expense)
        val saved = backend.expenses().first { it.isNotEmpty() }
        assertEquals(listOf(expense), saved)
        val debt = Debt.settling(saved).single()
        assertEquals(Debt(4, 0, 250), debt)
        assertTrue(backend.remind(debt, config, today))
        assertFalse(backend.remind(debt, config, today))
        val nudge = doc("nudges/cost_4_0_2026-12-16")!!
        assertEquals(listOf("cost_reminder", "pending", "Anna", 4L, 250L), listOf("type", "status", "fromName", "toIndex", "cents").map { nudge[it] })
        backend.removeExpense(expense)
        backend.expenses().first { it.isEmpty() }
    }

    @Test fun awaySwapsWeeksAndTheNotificationButtonWorks() = test {
        var step = "start"
        try {
        step = "val config = HouseConfig(listOf(anna, ben), 5).withPairs()"
            val config = HouseConfig(listOf(anna, ben), 5).withPairs()
        step = "backend.save(SettingsPlan.check(config, BoardState(), today)"
            backend.save(SettingsPlan.check(config, BoardState(), today))
        step = "val start = until { it.config.people.size == 2 }"
            val start = until { it.config.people.size == 2 }
        step = "val me = start.trashPerson(today)!!"
            val me = start.trashPerson(today)!!
        step = "val other = config.people.first { it != me }"
            val other = config.people.first { it != me }
        step = "val (absence, _) = start.planning(Absence('a', me.id, today,"
            val (absence, _) = start.planning(Absence("a", me.id, today, due), today)
        step = "backend.saveAbsence(absence, config)"
            backend.saveAbsence(absence, config)
        step = "val swapped = until { it.absences.isNotEmpty() && it.overrid"
            var last: BoardState? = null
            val swapped = withTimeoutOrNull(10_000) { backend.board().first { last = it; it.live && it.absences.isNotEmpty() && it.overrides.size == 2 } }
                ?: throw AssertionError("Saw live=${last?.live} absences=${last?.absences} overrides=${last?.overrides} planned=$absence")
        step = "assertEquals(listOf(absence), swapped.absences)"
            assertEquals(listOf(absence), swapped.absences)
        step = "assertEquals(listOf(other, me), listOf(due, due.plusWeeks(1)"
            assertEquals(listOf(other, me), listOf(due, due.plusWeeks(1)).map(swapped::trashPerson))
        step = "assertEquals(listOf(other, me), backend.week(today).let { w "
            assertEquals(listOf(other, me), backend.week(today).let { w -> listOf(due, due.plusWeeks(1)).map(w::trashPerson) })
        step = "backend.cancelAbsence(absence, config)"
            backend.cancelAbsence(absence, config)
        step = "until { it.absences.isEmpty() && it.overrides.isEmpty() }"
            until { it.absences.isEmpty() && it.overrides.isEmpty() }
    
        step = "MarkDoneWorker.markDone(backend, due, kitchen = false)"
            MarkDoneWorker.markDone(backend, due, kitchen = false)
        step = "MarkDoneWorker.markDone(backend, due, kitchen = false)"
            MarkDoneWorker.markDone(backend, due, kitchen = false)
        step = "MarkDoneWorker.markDone(backend, config.kitchenTurn(today)!!"
            MarkDoneWorker.markDone(backend, config.kitchenTurn(today)!!.due, kitchen = true)
        step = "val done = until { due in it.trashDone && it.kitchenDone.isN"
            val done = until { due in it.trashDone && it.kitchenDone.isNotEmpty() }
        step = "assertEquals(10, done.scores[me.id]?.points)"
            assertEquals(10, done.scores[me.id]?.points)
        } catch (e: kotlinx.coroutines.TimeoutCancellationException) { throw AssertionError("Timed out at: $step") }
    }

    @Test fun kitchenSkipIsSavedAndCancelled() = test {
        val config = HouseConfig(listOf(anna, ben), 5).withPairs()
        backend.save(SettingsPlan.check(config, BoardState(), today))
        val start = until { it.config.people.size == 2 }
        val first = start.planning(Absence("k1", 0, today, due), today).first
        assertEquals(emptyList<Absence.KitchenChange>(), first.kitchenChanges)
        backend.saveAbsence(first, config)
        val half = until { it.absences.size == 1 }
        val second = half.planning(Absence("k2", 4, today, due), today).first
        assertEquals(listOf(BoardState.SKIPPED), second.kitchenChanges.map { it.to })
        backend.saveAbsence(second, config)
        val skipped = until { it.absences.size == 2 && it.kitchenTurn(today)?.skipped == true }
        assertEquals(second.kitchenChanges, skipped.absences.first { it.id == "k2" }.kitchenChanges)
        assertEquals(true, backend.week(today).kitchenTurn(today)?.skipped)
        backend.cancelAbsence(second, config)
        until { it.absences.size == 1 && it.kitchenTurn(today)?.skipped == false && it.kitchenDone.isEmpty() }
    }

    @Test fun deviceFollowsThePersonUsingIt() = test {
        val token = "abc_DEF-1:APA91b_x-Y"
        backend.registerDevice(token, anna)
        backend.registerDevice(token, ben)
        assertEquals(4, doc("devices/$token")!!.int("personIndex"))
        assertEquals(true, doc("devices/$token")!!["dataOnly"])
        backend.unregisterDevice(token)
        assertNull(doc("devices/$token"))
    }
}
