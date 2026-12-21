package com.afsallais.choreboard

import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.core.app.NotificationCompat
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import androidx.work.workDataOf
import com.google.firebase.auth.FirebaseAuth
import com.google.firebase.firestore.FirebaseFirestore
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.withTimeout
import java.time.LocalDate

/** The "Mark as done" button on duty notifications. Works offline too: it's saved once there's a connection. */
class MarkDoneReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val due = intent.getStringExtra("due") ?: return
        val kitchen = intent.getBooleanExtra("kitchen", false)
        context.getSystemService(NotificationManager::class.java).cancel(intent.getStringExtra("tag"), 1)
        WorkManager.getInstance(context).enqueueUniqueWork("done-$due-$kitchen", ExistingWorkPolicy.KEEP, OneTimeWorkRequestBuilder<MarkDoneWorker>()
            .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
            .setInputData(workDataOf("due" to due, "kitchen" to kitchen)).build())
    }

    companion object {
        fun action(context: Context, tag: String, due: LocalDate, kitchen: Boolean): NotificationCompat.Action {
            // The address makes each notification's button its own, so they can't be mixed up.
            val intent = Intent(context, MarkDoneReceiver::class.java).setData(Uri.parse("chore://done/$due/$kitchen"))
                .putExtra("due", due.toString()).putExtra("kitchen", kitchen).putExtra("tag", tag)
            return NotificationCompat.Action.Builder(0, "Mark as done",
                PendingIntent.getBroadcast(context, 0, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)).build()
        }
    }
}

class MarkDoneWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result = try {
        val due = LocalDate.parse(inputData.getString("due"))
        markDone(FirebaseBackend(FirebaseFirestore.getInstance(), FirebaseAuth.getInstance()), due, inputData.getBoolean("kitchen", false))
        Result.success()
    } catch (e: kotlinx.coroutines.CancellationException) { if (e is kotlinx.coroutines.TimeoutCancellationException) again() else throw e } catch (e: Exception) { again() }

    private fun again(): Result {
        if (runAttemptCount < 5) return Result.retry()
        Notifications.show(applicationContext, "alerts", "failed", "Couldn't mark it as done", "Open Chore Board and try again.")
        return Result.failure()
    }

    companion object {
        suspend fun markDone(backend: BoardBackend, due: LocalDate, kitchen: Boolean) {
            val board = withTimeout(30_000) { backend.board().first { it.live } }
            if (kitchen) board.kitchenTurn(due)?.takeIf { it.due == due && !it.skipped && due !in board.kitchenDone }?.let { backend.setKitchenDone(true, it, board.config) }
            else if (due !in board.trashDone) board.trashPerson(due)?.let { backend.setTrashDone(true, due, it) }
        }
    }
}
