package com.afsallais.choreboard

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.update
import java.time.LocalDate

/** Made-up household for tests and screenshots. Debug builds only; never talks to Firebase. */
class DemoBackend(today: LocalDate = LocalDate.now(), finished: Boolean = false) : BoardBackend {
    private val due = today.dueSunday
    private val state = MutableStateFlow(BoardState(
        config = HouseConfig(listOf("Maya", "Jonas", "Priya", "Tom", "Elif").mapIndexed(::Person), 5, due.minusWeeks(10), 1, due.minusWeeks(10)).withPairs(),
        trashDone = ((2L..9L) + if (finished) listOf(0L) else emptyList()).map { due.minusWeeks(it) }.toSet(),
        kitchenDone = ((if (finished) 0L else 1L)..9L).map { due.minusWeeks(it) }.toSet(),
        overrides = mapOf(due.plusWeeks(2) to 4),
        scores = mapOf(0 to Score(115, 8, 7), 1 to Score(60, 5, 2), 2 to Score(85, 6, 5, 1), 3 to Score(30, 3)),
        absences = listOf(Absence("away", 3, due.minusDays(2), due.plusDays(4))),
    ))
    private val work = MutableStateFlow(listOf(
        ExtraWork("a", 0, "Cleaned counter top", today.minusDays(2).toString(), 5),
        ExtraWork("b", 0, "Extra trash removed", today.minusDays(9).toString(), 5)))

    private val items = MutableStateFlow(listOf("Toilet paper", "Bin bags", "Dish soap", "Sponges").mapIndexed { i, name -> ShoppingItem("$i", name, i == 3, i, i.toLong()) })
    private val costs = MutableStateFlow(listOf(
        Expense("a", "Cleaning supplies", 2350, 0, listOf(0, 1, 2, 3, 4), today.minusDays(1)), Expense("c", "Payment", 1000, 1, listOf(2), today.minusDays(2), true),
        Expense("b", "Pizza night", 4200, 2, listOf(0, 1, 2), today.minusDays(3)), Expense("d", "Light bulbs", 1250, 3, listOf(0, 1, 2, 3, 4), today.minusDays(24)),
        Expense("e", "Vacuum cleaner", 8900, 0, listOf(0, 1, 2, 3, 4), today.minusDays(31)), Expense("f", "Payment", 1780, 4, listOf(0), today.minusDays(33), true)))
    private val nudged = mutableSetOf<Debt>()
    override fun shopping() = items
    override suspend fun saveShopping(items: List<ShoppingItem>) = this.items.update { all -> (all.filter { old -> items.none { it.id == old.id } } + items).sortedBy { it.createdAt } }
    override suspend fun removeShopping(items: List<ShoppingItem>) = this.items.update { all -> all.filter { old -> items.none { it.id == old.id } } }
    override fun expenses() = costs
    override suspend fun saveExpense(expense: Expense) = costs.update { all -> (all.filter { it.id != expense.id } + expense).sortedWith(compareByDescending<Expense> { it.date }.thenByDescending { it.createdAt }) }
    override suspend fun removeExpense(expense: Expense) = costs.update { all -> all.filter { it.id != expense.id } }
    override suspend fun remind(debt: Debt, config: HouseConfig, today: LocalDate) = nudged.add(debt)
    override suspend fun saveAbsence(absence: Absence, config: HouseConfig) =
        state.update { it.copy(absences = it.absences + absence, overrides = it.overrides + absence.changes.associate { c -> c.due to c.to }, kitchenAssigned = it.kitchenAssigned + absence.kitchenChanges.associate { c -> c.due to c.to }) }
    override suspend fun addKitchen(changes: List<Absence.KitchenChange>, absence: Absence) = state.update { s ->
        s.copy(absences = s.absences.map { if (it.id == absence.id) it.copy(kitchenChanges = it.kitchenChanges + changes) else it },
            kitchenAssigned = s.kitchenAssigned + changes.associate { it.due to it.to })
    }
    override suspend fun cancelAbsence(absence: Absence, config: HouseConfig) =
        state.update { it.copy(absences = it.absences - absence, overrides = it.overrides - absence.changes.map { c -> c.due }.toSet(), kitchenAssigned = it.kitchenAssigned - absence.kitchenChanges.map { c -> c.due }.toSet()) }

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
