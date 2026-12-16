package com.afsallais.choreboard

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.update
import java.time.LocalDate

/** Made-up household for tests and screenshots. Debug builds only; never talks to Firebase. */
class DemoBackend(today: LocalDate = LocalDate.now()) : BoardBackend {
    private val due = today.dueSunday
    private val state = MutableStateFlow(BoardState(
        config = HouseConfig(listOf("Maya", "Jonas", "Priya", "Tom", "Elif").mapIndexed(::Person), 5, due.minusWeeks(10), 1, due.minusWeeks(10)).withPairs(),
        trashDone = (2L..9L).map { due.minusWeeks(it) }.toSet(),
        kitchenDone = (0L..9L).map { due.minusWeeks(it) }.toSet(),
        overrides = mapOf(due.plusWeeks(2) to 4),
        scores = mapOf(0 to Score(115, 8, 7), 1 to Score(60, 5, 2), 2 to Score(85, 6, 5, 1), 3 to Score(30, 3)),
    ))
    private val work = MutableStateFlow(listOf(
        ExtraWork("a", 0, "Cleaned counter top", today.minusDays(2).toString(), 5),
        ExtraWork("b", 0, "Extra trash removed", today.minusDays(9).toString(), 5)))

    private fun <T> Set<T>.with(item: T, on: Boolean) = if (on) this + item else this - item
    override fun board() = state
    override fun extraWork(person: Int) = work.map { all -> all.filter { it.personId == person } }
    override suspend fun setTrashDone(done: Boolean, due: LocalDate, person: Person) = state.update { it.copy(trashDone = it.trashDone.with(due, done)) }
    override suspend fun setKitchenDone(done: Boolean, turn: KitchenTurn, config: HouseConfig) = state.update { it.copy(kitchenDone = it.kitchenDone.with(turn.due, done)) }
    override suspend fun reassign(due: LocalDate, person: Person?) = state.update { it.copy(overrides = if (person == null) it.overrides - due else it.overrides + (due to person.id)) }
    override suspend fun sendTrashAlert(due: LocalDate, onDuty: Person, reporter: Person?): Boolean { state.update { it.copy(pendingAlerts = mapOf(due to "demo")) }; return true }
    override suspend fun cancelAlert(id: String) = state.update { it.copy(pendingAlerts = emptyMap()) }
    override suspend fun addExtraWork(note: String, person: Person, day: LocalDate) = work.update { listOf(ExtraWork("new${it.size}", person.id, note, day.toString(), 5)) + it }
    override suspend fun editExtraWork(id: String, note: String) = work.update { all -> all.map { if (it.id == id) it.copy(note = note) else it } }
    override suspend fun removeExtraWork(work: ExtraWork) = this.work.update { all -> all.filter { it.id != work.id } }
    override suspend fun save(plan: SettingsPlan) = state.update { it.copy(config = plan.config) }
    override suspend fun registerDevice(token: String, person: Person) {}
    override suspend fun unregisterDevice(token: String) {}
}
