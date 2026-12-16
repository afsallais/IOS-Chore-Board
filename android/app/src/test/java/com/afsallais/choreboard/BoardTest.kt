package com.afsallais.choreboard

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test
import java.time.LocalDate

class BoardTest {
    private fun JSONArray.ints() = (0 until length()).map { getInt(it) }
    private fun JSONArray.objects() = (0 until length()).map { getJSONObject(it) }
    private fun JSONObject.text(key: String) = if (isNull(key)) null else getString(key)

    /** Answers produced by the web board's own code; see tools/make-rotation-fixture.js. */
    @Test fun matchesTheWebBoard() {
        val scenarios = JSONArray(javaClass.getResource("/rotation.json")!!.readText()).objects()
        var checked = 0
        for (s in scenarios) {
            val kitchen = s.getJSONObject("kitchen")
            val overrides = s.getJSONObject("overrides")
            val board = BoardState(HouseConfig(
                people = s.getJSONArray("ids").ints().map { Person(it, "P$it") }, trashStart = LocalDate.parse(s.getString("start")),
                kitchenWeeks = kitchen.getInt("intervalWeeks"), kitchenStartDate = parseDay(kitchen.getString("startDate")),
                groups = kitchen.getJSONArray("groups").objects().map { KitchenGroup(it.getInt("id"), "G", it.getJSONArray("members").ints()) }),
                overrides = overrides.keys().asSequence().associate { LocalDate.parse(it) to overrides.getInt(it) })
            for (a in s.getJSONArray("days").objects()) {
                val day = LocalDate.parse(a.getString("day"))
                val turn = board.config.kitchenTurn(day)
                assertEquals("$day", a.getString("due"), day.dueSunday.toString())
                assertEquals("$day", a.getInt("trash"), board.trashPerson(day)?.id)
                assertEquals("$day", a.text("kitchenDue"), turn?.due?.toString())
                if (turn != null) {
                    assertEquals("$day", a.getInt("kitchenGroup"), turn.group.id)
                    assertEquals("$day", a.getJSONArray("kitchenMembers").ints(), turn.group.members)
                }
                checked++
            }
        }
        assertEquals(1260, checked)
    }

    private val today = LocalDate.of(2026, 12, 16)
    private val board = BoardState(HouseConfig((0..4).map { Person(it, "P$it") }, 5).withPairs())

    @Test fun oddPersonJoinsTheLastPair() = assertEquals(listOf(listOf(0, 1), listOf(2, 3, 4)), board.config.groups.map { it.members })

    @Test fun addingSomeoneKeepsThisWeeksPeopleOnDuty() {
        val draft = board.config.withPerson(" New ").let { it.copy(groups = listOf(KitchenGroup(50, "Extra", listOf(5))) + it.groups) }
        val plan = SettingsPlan.check(draft, board, today)
        assertEquals(Person(5, "New"), plan.config.people.last())
        val after = board.copy(config = plan.config, overrides = plan.keepOnDuty?.let { mapOf(plan.due to it.id) }.orEmpty())
        assertEquals(board.trashPerson(today), after.trashPerson(today))
        assertEquals(board.config.kitchenTurn(today)?.group?.id, after.config.kitchenTurn(today)?.group?.id)
    }

    @Test fun badSettingsAreRefused() {
        val c = board.config
        listOf(c.copy(people = emptyList()), c.copy(people = c.people.map { it.copy(name = " ") }), c.copy(people = c.people.map { it.copy(name = "same") }),
            c.copy(trashStart = today), c.copy(kitchenStartDate = today), c.withGroup(), c.copy(groups = c.groups.map { it.copy(name = "same") }))
            .forEach { assertThrows(BoardProblem::class.java) { SettingsPlan.check(it, board, today) } }
    }

    @Test fun remindersCoverOnlyYourOpenDuties() {
        val due = today.dueSunday
        val me = board.trashPerson(due)!!.id
        val all = ReminderWorker.plan(board, me, today)
        assertEquals(true, all.any { it.first == due && it.second.startsWith("Trash") })
        assertEquals(false, ReminderWorker.plan(board.copy(trashDone = setOf(due)), me, today).any { it.first == due && it.second.startsWith("Trash") })
        assertEquals(26 / 5, all.count { it.second.startsWith("Trash") }.coerceAtMost(26 / 5))
    }
}
