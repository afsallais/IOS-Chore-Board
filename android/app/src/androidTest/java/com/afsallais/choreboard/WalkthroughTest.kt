package com.afsallais.choreboard

import android.content.Intent
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isEnabled
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.junit4.createEmptyComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onFirst
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextInput
import androidx.test.core.app.ActivityScenario
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Rule
import org.junit.Test

/** Taps through the app with made-up people. */
@OptIn(ExperimentalTestApi::class)
class WalkthroughTest {
    @get:Rule val ui = createEmptyComposeRule()

    private fun tap(text: String, scroll: Boolean = false) {
        ui.waitUntilAtLeastOneExists(hasText(text), 10_000)
        ui.onAllNodesWithText(text).onFirst().apply { if (scroll) performScrollTo() }.performClick()
        ui.waitForIdle()
    }

    @Test fun walkthrough() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        ActivityScenario.launch<MainActivity>(Intent(context, MainActivity::class.java).putExtra("demo", true)).use {
            tap("Priya")
            // Both duties fit on one screen, without scrolling.
            ui.waitUntilAtLeastOneExists(hasText("Mark as done"), 5_000)
            ui.onAllNodesWithText("Mark as done").assertCountEquals(2)[1].assertIsDisplayed()
            tap("Trash is full")
            tap("Send alert")
            tap("Cancel the alert")
            ui.waitUntilAtLeastOneExists(hasText("Trash is full"), 5_000)
            tap("Mark as done")
            ui.waitUntilAtLeastOneExists(hasText("Done by", substring = true), 5_000)
            ui.onNodeWithContentDescription("Undo Trash").performClick()
            ui.waitUntilAtLeastOneExists(hasText("Trash is full"), 5_000)
            tap("Mark as done")
            ui.waitUntilDoesNotExist(hasText("Trash is full"), 5_000)

            tap("Schedule")
            tap("Maya")
            ui.waitUntilAtLeastOneExists(hasText("Trash done by Maya"), 5_000)
            it.onActivity { a -> a.onBackPressedDispatcher.onBackPressed() }
        }
        ActivityScenario.launch<MainActivity>(Intent(context, MainActivity::class.java).putExtra("demo", true).putExtra("me", 2).putExtra("page", "points")).use {
            tap("Add extra work (+5)", scroll = false)
            tap("Cleaned sofa")
            tap("Save")
            ui.waitUntilDoesNotExist(hasText("Save"), 5_000)
            ui.onNodeWithText("Cleaned sofa").assertExists()

            // Shopping: add, remove, undo, tick off.
            tap("Shared")
            ui.onNode(hasSetTextAction() and hasText("Add an item")).performTextInput("Coffee")
            ui.onNodeWithContentDescription("Add").performClick()
            ui.waitUntilAtLeastOneExists(hasText("Coffee"), 5_000)
            ui.onNodeWithContentDescription("Remove Coffee").performClick()
            ui.waitUntilDoesNotExist(hasText("Coffee"), 5_000)
            tap("Undo")
            ui.waitUntilAtLeastOneExists(hasText("Coffee"), 5_000)
            ui.onNodeWithContentDescription("Coffee bought").performClick()

            // Costs: remind once, mark as paid, find something in the history.
            tap("Costs")
            tap("Add a cost", scroll = true)
            ui.onNode(hasSetTextAction() and hasText("What was it for?")).performTextInput("Taxi")
            ui.onNode(hasSetTextAction() and hasText("Amount")).performTextInput("30.00")
            tap("Save")
            ui.waitUntilDoesNotExist(hasText("Save"), 5_000)
            val owing = hasText("owes you", substring = true)
            ui.waitUntilAtLeastOneExists(owing, 5_000)
            val before = ui.onAllNodes(owing).fetchSemanticsNodes().size
            ui.onAllNodes(owing).onFirst().performClick()
            ui.onAllNodes(hasText("Remind ", substring = true) and !hasText("Remind all")).onFirst().performClick()
            ui.waitUntilAtLeastOneExists(hasText("Reminded today", substring = true), 5_000)
            ui.onAllNodes(owing).onFirst().performClick()
            tap("Mark as paid")
            tap("Confirm")
            ui.waitUntil(5_000) { ui.onAllNodes(owing).fetchSemanticsNodes().size == before - 1 }
            ui.onNode(hasText("All costs and payments", substring = true)).performScrollTo().performClick()
            ui.onNode(hasSetTextAction() and hasText("Search costs")).performTextInput("vacuum")
            ui.waitUntilAtLeastOneExists(hasText("Vacuum cleaner", substring = true), 5_000)
            ui.waitUntilDoesNotExist(hasText("Pizza night", substring = true), 5_000)
            tap("Back")

            // Away dates can be saved.
            tap("Schedule")
            tap("Away")
            tap("Save dates", scroll = true)
            ui.waitUntilDoesNotExist(hasText("Save dates"), 5_000)

            tap("Settings")
            ui.waitUntilAtLeastOneExists(hasText("Check for updates"), 5_000)
            tap("People, dates and kitchen groups", scroll = true)
            ui.onNode(hasSetTextAction() and hasText("Add a person")).performScrollTo().performTextInput("Zoe")
            // The keyboard can swallow the first tap while it slides in, so try Add until Save comes on.
            val saveReady = hasText("Save") and isEnabled()
            for (attempt in 1..3) {
                tap("Add")
                if (runCatching { ui.waitUntilAtLeastOneExists(saveReady, 2_000) }.isSuccess) break
            }
            ui.onNode(saveReady).performClick()
            ui.waitUntilDoesNotExist(hasText("Household"), 5_000)

            // An empty kitchen group is refused with an explanation.
            tap("People, dates and kitchen groups", scroll = true)
            tap("Add a kitchen group", scroll = true)
            tap("Save")
            ui.waitUntilAtLeastOneExists(hasText("That didn't work"), 5_000)
        }
    }
}
