package com.afsallais.choreboard

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.view.View
import android.widget.RemoteViews
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import com.google.firebase.auth.FirebaseAuth
import com.google.firebase.firestore.FirebaseFirestore
import java.time.LocalDate

/** Whose turn it is, on the home screen. Widened, it shows the kitchen too. */
class ChoreWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        WorkManager.getInstance(context).enqueueUniqueWork("widget", ExistingWorkPolicy.REPLACE, OneTimeWorkRequestBuilder<WidgetWorker>()
            .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build()).build())
    }

    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, options: Bundle) = onUpdate(context, manager, intArrayOf(id))

    companion object {
        private fun ids(context: Context) = AppWidgetManager.getInstance(context).getAppWidgetIds(ComponentName(context, ChoreWidget::class.java))

        fun status(due: LocalDate, today: LocalDate, done: Boolean): String {
            val days = daysBetween(today, due)
            return when { done -> "✓ Done"; days <= 0 -> "Due today"; days == 1 -> "Due tomorrow"; else -> "Due in $days days" }
        }

        fun draw(context: Context, board: BoardState, today: LocalDate = LocalDate.now()) {
            val manager = AppWidgetManager.getInstance(context)
            for (id in ids(context)) {
                val wide = manager.getAppWidgetOptions(id).getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH) >= 220
                manager.updateAppWidget(id, views(context, board, today, wide))
            }
        }

        fun views(context: Context, board: BoardState, today: LocalDate, wide: Boolean) = RemoteViews(context.packageName, R.layout.widget).apply {
            val due = today.dueSunday
            setTextViewText(R.id.trash_name, board.trashPerson(due)?.name ?: "—")
            setTextViewText(R.id.trash_status, status(due, today, due in board.trashDone))
            setTextViewText(R.id.trash_next, "Next: ${board.trashPerson(due.plusWeeks(1))?.name ?: "—"}")
            val turn = board.kitchenTurn(today)
            setViewVisibility(R.id.kitchen, if (wide && turn != null) View.VISIBLE else View.GONE)
            if (turn != null) {
                setTextViewText(R.id.kitchen_name, if (turn.skipped) "Everyone's away" else board.config.names(turn.group))
                setTextViewText(R.id.kitchen_status, if (turn.skipped) "No cleaning" else status(turn.due, today, turn.due in board.kitchenDone))
            }
            setOnClickPendingIntent(R.id.root, PendingIntent.getActivity(context, 1, Intent(context, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE))
        }
    }
}

class WidgetWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result = try {
        val today = LocalDate.now()
        ChoreWidget.draw(applicationContext, FirebaseBackend(FirebaseFirestore.getInstance(), FirebaseAuth.getInstance()).week(today), today)
        Result.success()
    } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) {
        if (runAttemptCount < 3) Result.retry() else Result.failure()      // Android asks again in half an hour anyway
    }
}
