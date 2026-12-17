package com.afsallais.choreboard

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import androidx.core.content.FileProvider
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.io.File
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest

/**
 * Finds and installs new versions from this project's GitHub releases.
 * Android itself only accepts an update signed with the same key as the installed app.
 */
object Updater {
    const val SOURCE = "https://github.com/afsallais/IOS-Chore-Board/releases/download/android/"
    private const val MAX_BYTES = 100_000_000L

    data class Release(val code: Int, val name: String, val file: String, val sha256: String)

    fun parse(json: String): Release = JSONObject(json).run {
        Release(getInt("code"), getString("name"), getString("file"), getString("sha256")).also {
            if (!Regex("ChoreBoard-[0-9]+\\.apk").matches(it.file) || !Regex("[0-9a-f]{64}").matches(it.sha256)) throw IOException("Unexpected update file.")
        }
    }

    private fun open(url: String): HttpURLConnection = (URL(url).openConnection() as HttpURLConnection).apply {
        connectTimeout = 15_000
        readTimeout = 30_000
        useCaches = false
        if (responseCode != 200) throw IOException("The update server answered with $responseCode.")
    }

    /** The newest version, or null when [current] is already up to date. */
    suspend fun check(current: Int, source: String = SOURCE): Release? = withContext(Dispatchers.IO) {
        parse(open(source + "version.json").inputStream.use { it.readBytes().decodeToString() }).takeIf { it.code > current }
    }

    suspend fun download(context: Context, release: Release, source: String = SOURCE, progress: (Float) -> Unit = {}): File = withContext(Dispatchers.IO) {
        val folder = File(context.cacheDir, "updates").apply { deleteRecursively(); mkdirs() }
        val file = File(folder, release.file)
        val digest = MessageDigest.getInstance("SHA-256")
        val connection = open(source + release.file)
        val total = connection.contentLengthLong
        connection.inputStream.use { input ->
            file.outputStream().use { output ->
                val buffer = ByteArray(64 * 1024)
                var done = 0L
                while (true) {
                    val n = input.read(buffer)
                    if (n < 0) break
                    done += n
                    if (done > MAX_BYTES) throw IOException("The update is too large.")
                    digest.update(buffer, 0, n)
                    output.write(buffer, 0, n)
                    if (total > 0) progress(done.toFloat() / total)
                }
            }
        }
        if (digest.digest().joinToString("") { "%02x".format(it) } != release.sha256) {
            file.delete()
            throw IOException("The download was damaged. Try again.")
        }
        file
    }

    fun allowed(context: Context) = context.packageManager.canRequestPackageInstalls()

    /** Android asks once whether this app may install updates. */
    fun askToAllow(context: Context) = context.startActivity(
        Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${context.packageName}")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))

    /** Opens Android's own "Update this app?" screen. */
    fun install(context: Context, file: File) = context.startActivity(Intent(Intent.ACTION_VIEW)
        .setDataAndType(FileProvider.getUriForFile(context, "${context.packageName}.files", file), "application/vnd.android.package-archive")
        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK))
}
