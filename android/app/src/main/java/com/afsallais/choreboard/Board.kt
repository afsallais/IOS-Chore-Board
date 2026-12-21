package com.afsallais.choreboard

import java.time.DayOfWeek
import java.time.LocalDate
import java.time.format.DateTimeParseException

// The rotation rules of the web board (index4.html). Tests compare them with its own code.

data class Person(val id: Int, val name: String)
data class KitchenGroup(val id: Int, val name: String, val members: List<Int>)
/** [skipped]: everyone was away, so there's no cleaning this time. */
data class KitchenTurn(val index: Int, val due: LocalDate, val group: KitchenGroup, val skipped: Boolean = false)

/** Something the person can fix, worded for them. */
class BoardProblem(message: String) : Exception(message)

/** The Sunday that ends this day's Monday–Sunday week. */
val LocalDate.dueSunday: LocalDate get() = plusDays((7 - dayOfWeek.value % 7) % 7L)
val LocalDate.isSunday get() = dayOfWeek == DayOfWeek.SUNDAY
fun daysBetween(from: LocalDate, to: LocalDate) = Math.toIntExact(to.toEpochDay() - from.toEpochDay())
fun parseDay(text: Any?): LocalDate? = try { (text as? String)?.let(LocalDate::parse) } catch (e: DateTimeParseException) { null }

data class HouseConfig(
    val people: List<Person> = emptyList(),
    val nextPersonId: Int = 0,
    val trashStart: LocalDate = LocalDate.of(2026, 9, 13),
    val kitchenWeeks: Int = 1,
    /** Null until the kitchen gets its own first due date; the trash start counts until then. */
    val kitchenStartDate: LocalDate? = null,
    val groups: List<KitchenGroup> = emptyList(),
    val nextGroupId: Int = 1,
) {
    val kitchenStart get() = kitchenStartDate ?: trashStart

    fun nameOf(id: Int) = people.firstOrNull { it.id == id }?.name ?: "Former member"
    fun names(group: KitchenGroup) = group.members.joinToString(" & ", transform = ::nameOf)

    /** Groups with at least one current household member. */
    val activeGroups: List<KitchenGroup> get() {
        val ids = people.map { it.id }.toSet()
        return groups.map { g -> g.copy(members = g.members.filter { it in ids }) }.filter { it.members.isNotEmpty() }
    }

    /** Whose turn the plain rotation gives for the week containing [day]. */
    fun rotationPerson(day: LocalDate): Person? {
        if (people.isEmpty()) return null
        return people[Math.floorMod(Math.floorDiv(daysBetween(trashStart, day) + 6, 7), people.size)]
    }

    fun kitchenTurn(index: Int): KitchenTurn? {
        val active = activeGroups.ifEmpty { return null }
        return KitchenTurn(index, kitchenStart.plusWeeks(index.toLong() * kitchenWeeks), active[Math.floorMod(index, active.size)])
    }

    /** The cleaning turn that contains [day]. Turns end on their due date. */
    fun kitchenTurn(day: LocalDate) = kitchenTurn(-Math.floorDiv(-daysBetween(kitchenStart, day), kitchenWeeks * 7))

    fun withPerson(name: String) = copy(people = people + Person(nextPersonId, name), nextPersonId = nextPersonId + 1)
    fun withGroup(members: List<Int> = emptyList()) =
        copy(groups = groups + KitchenGroup(nextGroupId, "Group ${groups.size + 1}", members), nextGroupId = nextGroupId + 1)

    /** Pairs everyone up in list order; an odd person out joins the last pair. */
    fun withPairs(): HouseConfig {
        val pairs = people.map { it.id }.chunked(2).toMutableList()
        if (pairs.size > 1 && pairs.last().size == 1) {
            val lone = pairs.removeAt(pairs.lastIndex)
            pairs[pairs.lastIndex] = pairs.last() + lone
        }
        return pairs.fold(copy(groups = emptyList())) { config, members -> config.withGroup(members) }
    }

    companion object {
        /** Reads the shared `settings/config` document. */
        fun from(data: Map<String, Any?>): HouseConfig {
            var config = HouseConfig()
            val names = (data["names"] as? List<*>)?.map { it?.toString() ?: "" }.orEmpty()
            if (names.isNotEmpty()) {
                val stored = (data["ids"] as? List<*>)?.mapNotNull { (it as? Number)?.toInt() }.orEmpty()
                val valid = stored.size == names.size && stored.all { it >= 0 } && stored.toSet().size == names.size
                val ids = if (valid) stored else names.indices.toList()   // older data: id = position
                config = config.copy(people = ids.zip(names, ::Person), nextPersonId = maxOf(ids.max() + 1, data.int("nextId")))
            }
            parseDay(data["startDate"])?.let { config = config.copy(trashStart = it) }
            val kitchen = data["kitchen"] as? Map<*, *> ?: return config
            val groups = (kitchen["groups"] as? List<*>).orEmpty().mapNotNull { item ->
                val g = item as? Map<*, *> ?: return@mapNotNull null
                val id = (g["id"] as? Number)?.toInt() ?: return@mapNotNull null
                KitchenGroup(id, (g["name"] as? String).orEmpty().ifEmpty { "Group" },
                    (g["members"] as? List<*>).orEmpty().mapNotNull { (it as? Number)?.toInt() })
            }
            return config.copy(
                kitchenWeeks = kitchen.int("intervalWeeks").takeIf { it in 1..8 } ?: 1,
                kitchenStartDate = parseDay(kitchen["startDate"]),
                groups = groups,
                nextGroupId = maxOf((groups.maxOfOrNull { it.id } ?: 0) + 1, kitchen.int("nextGroupId")),
            )
        }
    }
}

fun Map<*, *>.int(key: String) = (this[key] as? Number)?.toInt() ?: 0
/** A counter that is never negative, however it was stored. */
fun Map<*, *>.count(key: String) = maxOf(0, int(key))

data class Score(
    val points: Int = 0, val dutiesCompleted: Int = 0, val extraDuties: Int = 0, val alertsHandled: Int = 0,
    val achievements: List<String> = emptyList(),
) {
    /** The stored badges plus any the counters have already earned. */
    val badges: List<String> get() = BADGES.filter { it.id in achievements || it.earned(this) }.map { it.label }

    private class Badge(val id: String, val label: String, val earned: (Score) -> Boolean)

    companion object {
        private val BADGES = listOf(
            Badge("householdHero", "🏆 Household hero") { it.points >= 100 },
            Badge("onARoll", "🔥 On a roll") { it.dutiesCompleted >= 3 },
            Badge("reliable", "🌟 Reliable") { it.dutiesCompleted >= 5 },
            Badge("extraHands", "💪 Extra hands") { it.extraDuties >= 1 },
            Badge("quickResponder", "⚡ Quick responder") { it.alertsHandled >= 1 },
            Badge("legend", "👑 Legend") { it.points >= 250 },
        )

        fun from(data: Map<String, Any?>) = Score(data.count("points"), data.count("dutiesCompleted"), data.count("extraDuties"),
            data.count("alertsHandled"), (data["achievements"] as? List<*>).orEmpty().filterIsInstance<String>())
    }
}

data class ExtraWork(val id: String, val personId: Int, val note: String, val date: String, val points: Int, val createdAt: Long = 0)

data class BoardState(
    val config: HouseConfig = HouseConfig(),
    val trashDone: Set<LocalDate> = emptySet(),
    val kitchenDone: Set<LocalDate> = emptySet(),
    val overrides: Map<LocalDate, Int> = emptyMap(),
    val scores: Map<Int, Score> = emptyMap(),
    /** Pending "trash is full" alerts: due date to document id. */
    val pendingAlerts: Map<LocalDate, String> = emptyMap(),
    val absences: List<Absence> = emptyList(),
    /** Kitchen turns given to another group, by due date. [SKIPPED] means everyone is away. */
    val kitchenAssigned: Map<LocalDate, Int> = emptyMap(),
    /** False while showing what the phone remembers instead of what the server says. */
    val live: Boolean = true,
) {
    /** The override for this day's week, if it names someone who still lives here. */
    fun override(day: LocalDate): Person? = overrides[day.dueSunday]?.let { id -> config.people.firstOrNull { it.id == id } }
    fun trashPerson(day: LocalDate): Person? = override(day) ?: config.rotationPerson(day)

    /** The cleaning turn as it really is, after swaps for people who are away. */
    fun kitchenTurn(index: Int): KitchenTurn? {
        val turn = config.kitchenTurn(index) ?: return null
        val id = kitchenAssigned[turn.due] ?: return turn
        if (id == SKIPPED) return turn.copy(skipped = true)
        return config.activeGroups.firstOrNull { it.id == id }?.let { turn.copy(group = it) } ?: turn
    }
    fun kitchenTurn(day: LocalDate) = config.kitchenTurn(day)?.let { kitchenTurn(it.index) }

    companion object { const val SKIPPED = -1 }
    val leaderboard get() = config.people.map { it to (scores[it.id] ?: Score()) }
        .sortedWith(compareByDescending<Pair<Person, Score>> { it.second.points }.thenBy { it.first.name.lowercase() })
}

/** Edited household settings, checked and ready to save. */
data class SettingsPlan(val config: HouseConfig, /** Set when the new list would hand this week's trash to someone else. */ val keepOnDuty: Person?, val due: LocalDate) {
    companion object {
        fun check(draft: HouseConfig, current: BoardState, today: LocalDate): SettingsPlan {
            fun require(ok: Boolean, problem: String) { if (!ok) throw BoardProblem(problem) }
            val old = current.config
            val people = draft.people.map { it.copy(name = it.name.trim()) }
            require(people.isNotEmpty(), "Add at least one person.")
            require(people.all { it.name.isNotEmpty() } && people.distinctBy { it.name.lowercase() }.size == people.size,
                "Every person needs a name of their own.")
            require(draft.trashStart.isSunday, "The first trash due date must be a Sunday.")
            require(draft.kitchenStart.isSunday, "The first kitchen due date must be a Sunday.")
            val ids = people.map { it.id }.toSet()
            val groups = draft.groups.mapIndexed { i, g ->
                g.copy(name = g.name.trim().ifEmpty { "Group ${i + 1}" }, members = g.members.filter { it in ids })
            }
            require(groups.all { it.members.isNotEmpty() }, "Every kitchen group needs at least one person. Add someone or delete the empty group.")
            require(groups.distinctBy { it.name.lowercase() }.size == groups.size, "Every kitchen group needs a name of its own.")

            var new = draft.copy(people = people, groups = groups, kitchenStartDate = draft.kitchenStart,
                nextPersonId = maxOf(draft.nextPersonId, ids.max() + 1),
                nextGroupId = maxOf(draft.nextGroupId, (groups.maxOfOrNull { it.id } ?: 0) + 1))

            // If the groups changed, keep whoever is cleaning right now in place.
            val due = today.dueSunday
            val rotaChanged = old.kitchenWeeks != new.kitchenWeeks || old.groups.map { it.id to it.members } != groups.map { it.id to it.members }
            val now = old.kitchenTurn(today)
            if (new.kitchenStart == old.kitchenStart && rotaChanged && now != null) {
                val at = new.activeGroups.indexOfFirst { it.id == now.group.id }
                if (at >= 0) new = new.copy(kitchenStartDate = due.minusWeeks(at.toLong() * new.kitchenWeeks))
            }
            val was = current.trashPerson(due)
            val keep = new.people.firstOrNull { it.id == was?.id }
                ?.takeIf { new.trashStart == old.trashStart && current.copy(config = new).trashPerson(due)?.id != it.id }
            return SettingsPlan(new, keep, due)
        }
    }
}
