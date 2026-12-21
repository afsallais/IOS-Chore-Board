package com.afsallais.choreboard

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import androidx.work.CoroutineWorker
import androidx.work.ExistingWorkPolicy
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import androidx.work.workDataOf
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import java.time.Duration
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId
import java.time.ZonedDateTime

object Notifications {
    fun createChannels(context: Context) {
        val manager = context.getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(NotificationChannel("alerts", "Alerts from the household", NotificationManager.IMPORTANCE_HIGH))
        manager.createNotificationChannel(NotificationChannel("reminders", "Duty reminders", NotificationManager.IMPORTANCE_DEFAULT))
    }

    fun allowed(context: Context) = NotificationManagerCompat.from(context).areNotificationsEnabled() &&
        (Build.VERSION.SDK_INT < 33 || ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED)

    fun show(context: Context, channel: String, id: String, title: String, text: String, due: LocalDate? = null, kitchen: Boolean = false, page: String? = null) {
        if (!allowed(context)) return
        val open = PendingIntent.getActivity(context, if (page == null) 0 else 2, Intent(context, MainActivity::class.java).putExtra("page", page), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val notification = NotificationCompat.Builder(context, channel)
            .setSmallIcon(R.drawable.ic_bin).setColor(context.getColor(R.color.signal))
            .setContentTitle(title).setContentText(text).setStyle(NotificationCompat.BigTextStyle().bigText(text))
            .setPriority(if (channel == "alerts") NotificationCompat.PRIORITY_HIGH else NotificationCompat.PRIORITY_DEFAULT)
            .setContentIntent(open).setAutoCancel(true)
            .apply { if (due != null) addAction(MarkDoneReceiver.action(context, id, due, kitchen)) }.build()
        try { context.getSystemService(NotificationManager::class.java).notify(id, 1, notification) } catch (e: SecurityException) { /* just switched off */ }
    }
}

/** Receives alerts from the household as plain data and draws them here, so they can have a button. */
class AlertService : FirebaseMessagingService() {
    override fun onMessageReceived(message: RemoteMessage) {
        val data = message.data
        val title = data["title"] ?: message.notification?.title ?: return
        val trash = data["type"] == "trash_full"
        Notifications.show(this, "alerts", data["eventId"] ?: "alert", title, data["body"] ?: message.notification?.body.orEmpty(),
            due = if (trash) parseDay(data["dueDate"]) else null, page = if (data["type"] == "cost_reminder") "costs" else null)
    }
    // A changed token is picked up by AppModel, which asks for the current one whenever the app opens.
}

/** Reminders for your own duty days, planned ahead each time the board changes. WorkManager keeps them across restarts. */
class ReminderWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result {
        Notifications.show(applicationContext, "reminders", id.toString(), inputData.getString("title").orEmpty(), inputData.getString("text").orEmpty(),
            parseDay(inputData.getString("due")), inputData.getBoolean("kitchen", false))
        return Result.success()
    }

    companion object {
        private const val TAG = "reminder"

        fun cancel(context: Context) { WorkManager.getInstance(context).cancelAllWorkByTag(TAG) }

        /** Title and text per due date, for the next half year. */
        fun plan(board: BoardState, me: Int, today: LocalDate): List<Triple<LocalDate, String, String>> = (0L until 26).flatMap { week ->
            val due = today.dueSunday.plusWeeks(week)
            listOfNotNull(
                Triple(due, "Trash is due today", "It's your week. Take it out, then mark it done.")
                    .takeIf { board.trashPerson(due)?.id == me && due !in board.trashDone },
                board.kitchenTurn(due)?.takeIf { it.due == due && !it.skipped && me in it.group.members && due !in board.kitchenDone && !board.isAway(me, due) }
                    ?.let { Triple(due, "Kitchen cleaning is due today", "${it.group.name} is on duty.") })
        }

        fun schedule(context: Context, plan: List<Triple<LocalDate, String, String>>, time: LocalTime) {
            val manager = WorkManager.getInstance(context)
            manager.cancelAllWorkByTag(TAG)
            val now = ZonedDateTime.now()
            for ((due, title, text) in plan) {
                val wait = Duration.between(now, due.atTime(time).atZone(ZoneId.systemDefault()))
                if (wait.isNegative) continue
                manager.enqueueUniqueWork("$TAG-$due-$title", ExistingWorkPolicy.REPLACE, OneTimeWorkRequestBuilder<ReminderWorker>()
                    .setInitialDelay(wait).addTag(TAG).setInputData(workDataOf("title" to title, "text" to text, "due" to due.toString(), "kitchen" to title.startsWith("Kitchen"))).build())
            }
        }
    }
}
