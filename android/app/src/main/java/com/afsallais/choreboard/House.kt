package com.afsallais.choreboard

import java.time.LocalDate

// Shopping, shared costs and away dates. The same rules as House.swift in the iPhone app.

data class ShoppingItem(val id: String, val name: String, val bought: Boolean = false, val addedBy: Int = -1, val createdAt: Long = System.currentTimeMillis())

object Money {
    private val pattern = Regex("([0-9]{1,7})(?:[.,]([0-9]{1,2}))?")

    /** Reads "12", "12,5" or "12.50" as cents. Null for anything else, zero, or more than a million. */
    fun cents(text: String): Int? {
        val (whole, rest) = pattern.matchEntire(text.trim())?.destructured ?: return null
        return (whole.toInt() * 100L + rest.padEnd(2, '0').toInt()).takeIf { it in 1..100_000_000 }?.toInt()
    }
    fun input(cents: Int) = "%d.%02d".format(java.util.Locale.ROOT, cents / 100, cents % 100)
    fun show(cents: Int) = "€" + input(cents)
}

/** Something one person paid for several. Paying someone back is the same thing with one person in [sharedBy]. */
data class Expense(
    val id: String, val title: String, val cents: Int, val paidBy: Int, val sharedBy: List<Int>, val date: LocalDate,
    val isPayment: Boolean = false, val createdAt: Long = System.currentTimeMillis(),
) {
    /** Each person's part. Odd cents go to the first people by id, so the parts always add up. */
    val shares: Map<Int, Int> get() {
        val ids = sharedBy.distinct().sorted()
        return ids.withIndex().associate { (i, id) -> id to cents / ids.size + if (i < cents % ids.size) 1 else 0 }
    }
}

/** One payment that would help settle up. */
data class Debt(val from: Int, val to: Int, val cents: Int) {
    companion object {
        /** The fewest simple payments that bring everyone to zero. Every phone works out the same list. */
        fun settling(expenses: List<Expense>): List<Debt> {
            val balance = sortedMapOf<Int, Int>()      // positive: is owed money
            fun add(id: Int, cents: Int) { balance[id] = (balance[id] ?: 0) + cents }
            for (e in expenses) if (e.sharedBy.isNotEmpty()) {
                add(e.paidBy, e.cents)
                e.shares.forEach { (id, share) -> add(id, -share) }
            }
            val debts = mutableListOf<Debt>()
            while (true) {
                // Ties go to the lowest id, because the map is sorted and these keep the first.
                val owed = balance.entries.filter { it.value > 0 }.maxByOrNull { it.value } ?: break
                val owing = balance.entries.filter { it.value < 0 }.minByOrNull { it.value } ?: break
                val cents = minOf(owed.value, -owing.value)
                debts += Debt(owing.key, owed.key, cents)
                add(debts.last().to, -cents)
                add(debts.last().from, cents)
            }
            return debts
        }
    }
}

/** Dates someone is away, and the weeks that were swapped because of it. */
data class Absence(val id: String, val personId: Int, val from: LocalDate, val to: LocalDate, val changes: List<Change> = emptyList()) {
    /** One changed week. [before] is the reassignment that was there already, if any. */
    data class Change(val due: LocalDate, val to: Int, val before: Int?)
    fun covers(day: LocalDate) = day in from..to
}

fun BoardState.isAway(person: Int, day: LocalDate) = absences.any { it.personId == person && it.covers(day) }

/**
 * Swaps each trash week whose Sunday falls in the absence with the next week that works for both people,
 * so the turn is made up later. Returns the weeks nobody can take as well.
 */
fun BoardState.planning(absence: Absence, today: LocalDate): Pair<Absence, List<LocalDate>> {
    var board = copy(absences = absences + absence)
    val me = absence.personId
    val changes = mutableListOf<Absence.Change>()
    val uncovered = mutableListOf<LocalDate>()
    var due = maxOf(absence.from, today).dueSunday
    while (due <= absence.to) {
        if (board.trashPerson(due)?.id == me && due !in trashDone) {
            val later = (1L..52L).map { due.plusWeeks(it) }.firstOrNull { week ->
                val other = board.trashPerson(week)?.id
                other != null && other != me && changes.none { it.due == week } && week !in trashDone && !board.isAway(other, due) && !board.isAway(me, week)
            }
            if (later == null) uncovered += due
            else for ((week, person) in listOf(due to board.trashPerson(later)!!.id, later to me)) {
                changes += Absence.Change(week, person, board.overrides[week])
                board = board.copy(overrides = board.overrides + (week to person))
            }
        }
        due = due.plusWeeks(1)
    }
    return absence.copy(changes = changes) to uncovered
}
