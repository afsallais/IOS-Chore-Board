package com.afsallais.choreboard

import android.content.Intent
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.junit4.createEmptyComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onFirst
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
            tap("Mark as done")
            ui.waitUntilAtLeastOneExists(hasText("✓ Done"), 5_000)
            ui.waitUntilDoesNotExist(hasText("Trash is full"), 5_000)

            tap("Schedule")
            tap("Maya")
            ui.waitUntilAtLeastOneExists(hasText("Trash done by Maya"), 5_000)
            it.onActivity { a -> a.onBackPressedDispatcher.onBackPressed() }
        }
        ActivityScenario.launch<MainActivity>(Intent(context, MainActivity::class.java).putExtra("demo", true).putExtra("me", 2).putExtra("tab", 2)).use {
            tap("Add extra work (+5)", scroll = false)
            tap("Cleaned sofa")
            tap("Save")
            ui.waitUntilDoesNotExist(hasText("Save"), 5_000)
            ui.onNodeWithText("Cleaned sofa").assertExists()

            tap("Settings")
            tap("People, dates and kitchen groups", scroll = true)
            ui.onNode(hasSetTextAction() and hasText("Add a person")).performScrollTo().performTextInput("Zoe")
            tap("Add")
            tap("Save")
            ui.waitUntilDoesNotExist(hasText("Household"), 5_000)

            // An empty kitchen group is refused with an explanation.
            tap("People, dates and kitchen groups", scroll = true)
            tap("Add a kitchen group", scroll = true)
            tap("Save")
            ui.waitUntilAtLeastOneExists(hasText("That didn't work"), 5_000)
        }
    }
}
