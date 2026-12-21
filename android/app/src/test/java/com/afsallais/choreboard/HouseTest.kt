package com.afsallais.choreboard

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.IOException
import java.time.LocalDate
import kotlin.random.Random

/** The same cases as HouseTests.swift, so both apps always agree on who owes what and who swaps. */
class HouseTest {
    private val today = LocalDate.of(2026, 12, 16)
    private val due = today.dueSunday
    private fun cost(cents: Int, by: Int, vararg shared: Int, payment: Boolean = false) = Expense("", "", cents, by, shared.toList(), today, payment)

    @Test fun readingAmounts() {
        mapOf("12" to 1200, "12,5" to 1250, "12.50" to 1250, " 0,07 " to 7, "1000000" to 100_000_000).forEach { (text, cents) -> assertEquals(text, cents, Money.cents(text)) }
        listOf("", "0", "0,00", "-5", "1,234", "1.2.3", ",5", "5,", "12a", "٣", "1000001", "99999999999999999999").forEach { assertNull(it, Money.cents(it)) }
        assertEquals("€12.05", Money.show(1205))
    }

    @Test fun sharesAlwaysAddUp() {
        for (cents in listOf(1, 2, 100, 101, 1000, 9999)) for (people in 1..7) {
            val shares = cost(cents, 0, *IntArray(people) { it }).shares.values
            assertEquals(cents, shares.sum())
            assertTrue(shares.max() - shares.min() <= 1)
        }
    }

    @Test fun settlingUp() {
        val dinner = cost(3000, 0, 0, 1, 2)
        val soap = cost(600, 1, 0, 1, 2)
        assertEquals(listOf(Debt(2, 0, 1200), Debt(1, 0, 600)), Debt.settling(listOf(dinner, soap)))
        assertEquals(listOf(Debt(1, 0, 600)), Debt.settling(listOf(dinner, soap, cost(1200, 2, 0, payment = true))))
    }

    @Test fun settlingBringsEveryoneToZero() = repeat(200) {
        val all = List(12) { cost(Random.nextInt(1, 10_000), Random.nextInt(6), *(0..5).filter { Random.nextBoolean() }.toIntArray()) }
        val debts = Debt.settling(all)
        assertTrue(debts.size < 6)
        assertEquals(emptyList<Debt>(), Debt.settling(all + debts.map { cost(it.cents, it.from, it.to, payment = true) }))
    }

    private fun board(count: Int) = BoardState(HouseConfig(List(count) { Person(it, "P$it") }, count, due))   // P0 is on duty this week
    private fun turns(b: BoardState, weeks: Int) = (0L until weeks).map { b.trashPerson(due.plusWeeks(it))!!.id }
    private fun BoardState.with(a: Absence) = copy(absences = absences + a, overrides = overrides + a.changes.associate { it.due to it.to })
    private fun away(person: Int, from: LocalDate, to: LocalDate) = Absence("", person, from, to)

    @Test fun awayTurnIsMadeUpLaterAndNobodyDoesExtra() {
        val b = board(4)
        val (a, uncovered) = b.planning(away(0, today, due.plusWeeks(1)), today)
        assertEquals(emptyList<LocalDate>(), uncovered)
        assertEquals(listOf(2, 1, 0, 3), turns(b.with(a), 4))
        assertEquals(turns(b, 12).sorted(), turns(b.with(a), 12).sorted())
    }

    @Test fun awayEdgeCases() {
        assertEquals(emptyList<Absence.Change>(), board(4).planning(away(0, today, today.plusDays(2)), today).first.changes)
        var b = board(3)
        b = b.with(b.planning(away(1, due, due), today).first)
        b = b.with(b.planning(away(0, due, due), today).first)
        assertEquals(listOf(2, 1, 0), turns(b, 3))
        val long = board(3).planning(away(0, today, due.plusWeeks(9)), today)
        assertEquals(emptyList<LocalDate>(), long.second)
        assertFalse(0 in turns(board(3).with(long.first), 10))
        assertEquals(emptyList<Absence.Change>(), board(3).copy(trashDone = setOf(due)).planning(away(0, today, due), today).first.changes)
        assertEquals(listOf(due), board(1).planning(away(0, today, due), today).second)
    }

    // Kitchen: four people in two pairs; the first pair cleans this week.
    private fun kitchen() = BoardState(HouseConfig(List(4) { Person(it, "P$it") }, 4, due, 1, due).withPairs())
    private fun cleaners(b: BoardState, turns: Int) = (0L until turns).map { w -> b.kitchenTurn(due.plusWeeks(w))?.let { if (it.skipped) null else it.group.id } }
    private fun BoardState.withKitchen(a: Absence) = copy(absences = absences + a, overrides = overrides + a.changes.associate { it.due to it.to },
        kitchenAssigned = kitchenAssigned + a.kitchenChanges.associate { it.due to it.to })
    private fun BoardState.gone(person: Int, from: LocalDate, to: LocalDate): BoardState = withKitchen(planning(away(person, from, to), today).first)

    @Test fun kitchenGroupSwapsOnlyWhenEveryoneInItIsAway() {
        val start = kitchen()
        val (a, b) = start.config.groups.map { it.id }
        assertEquals(listOf(a, b, a, b), cleaners(start, 4))
        val half = start.gone(0, today, due)
        assertEquals(listOf(a, b, a, b), cleaners(half, 4))
        val both = half.gone(1, today, due)
        assertEquals(listOf(b, a, a, b), cleaners(both, 4))
        assertEquals(6, cleaners(both, 12).count { it == a })
        assertEquals(due.plusWeeks(1), both.kitchenSwap(due)?.second)
        assertEquals(due, both.kitchenSwap(due.plusWeeks(1))?.second)
    }

    @Test fun kitchenIsSkippedWhenEveryoneIsAway() {
        var b = kitchen()
        for (p in 0..2) b = b.gone(p, due, due)
        val (a, g) = b.config.groups.map { it.id }
        assertEquals(listOf(g, a), cleaners(b, 2))
        assertEquals(listOf(null, g, a), cleaners(b.gone(3, due, due), 3))
        var empty = kitchen()
        for (p in 0..3) empty = empty.gone(p, due, due)
        assertEquals(listOf(null, g, a), cleaners(empty, 3))
    }

    @Test fun nextGroupInLineCoversEvenWhenTheAwayGroupIsStillGoneNextWeek() {
        var b = BoardState(HouseConfig(List(6) { Person(it, "P$it") }, 6, due, 1, due).withPairs())
        val (a, g, c) = b.config.groups.map { it.id }
        for (p in 0..1) b = b.gone(p, today, due.plusWeeks(1))
        assertEquals(listOf(g, g, c, a, a), cleaners(b, 5))
    }

    @Test fun kitchenFixForDatesSavedWithoutSwaps() {
        var b = kitchen()
        b = b.copy(absences = listOf(away(0, today, due), away(1, today, due)))      // as an older version saved them
        val (a, g) = b.config.groups.map { it.id }
        val fix = b.kitchenFix(b.kitchenTurn(today)!!)
        assertEquals(listOf(g, a), fix.map { it.to })
        b = b.copy(kitchenAssigned = fix.associate { it.due to it.to }, absences = listOf(b.absences[0].copy(kitchenChanges = fix), b.absences[1]))
        assertEquals(listOf(g, a, a), cleaners(b, 3))
        assertEquals(emptyList<Absence.KitchenChange>(), b.kitchenFix(b.kitchenTurn(today)!!))
    }

    @Test fun kitchenSwapLeavesDoneTurnsAlone() {
        val b = kitchen().copy(kitchenDone = setOf(due)).gone(0, today, due)
        assertEquals(emptyList<Absence.KitchenChange>(), b.planning(away(1, today, due), today).first.kitchenChanges)
    }

    @Test fun onlyExpectedUpdateFilesAreAccepted() {
        val hash = "a".repeat(64)
        assertEquals(Updater.Release(7, "1.1", "ChoreBoard-7.apk", hash), Updater.parse("""{"code":7,"name":"1.1","file":"ChoreBoard-7.apk","sha256":"$hash"}"""))
        listOf("../evil.apk" to hash, "https://evil.example/x.apk" to hash, "ChoreBoard-7.apk" to "short").forEach { (file, sha) ->
            assertThrows(IOException::class.java) { Updater.parse("""{"code":7,"name":"1.1","file":"$file","sha256":"$sha"}""") }
        }
    }
}
