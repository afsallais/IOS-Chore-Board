package com.afsallais.choreboard

import android.os.ParcelFileDescriptor
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.net.ServerSocket
import java.security.MessageDigest
import kotlin.concurrent.thread

/** Downloads an update from a small web server on the phone itself, and opens Android's installer with it. */
@RunWith(AndroidJUnit4::class)
class UpdaterTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context = instrumentation.targetContext

    private fun shell(command: String) = ParcelFileDescriptor.AutoCloseInputStream(instrumentation.uiAutomation.executeShellCommand(command)).use { it.readBytes().decodeToString() }

    private fun serve(files: Map<String, ByteArray>, test: (String) -> Unit) = ServerSocket(0).use { server ->
        thread(isDaemon = true) {
            while (true) try {
                server.accept().use { socket ->
                    val reader = socket.getInputStream().bufferedReader()
                    val path = reader.readLine().split(" ")[1].removePrefix("/")
                    while (reader.readLine().isNotEmpty()) Unit
                    val body = files[path]
                    val out = socket.getOutputStream()
                    out.write("HTTP/1.1 ${if (body == null) "404 No" else "200 OK"}\r\nContent-Length: ${body?.size ?: 0}\r\nConnection: close\r\n\r\n".toByteArray())
                    if (body != null) out.write(body)
                    out.flush()
                }
            } catch (e: java.net.SocketException) { return@thread }
        }
        test("http://127.0.0.1:${server.localPort}/")
    }

    @Test fun updateIsFoundCheckedAndHandedToAndroid() {
        val apk = File(context.applicationInfo.sourceDir).readBytes()      // this app itself stands in for the new version
        val sha = MessageDigest.getInstance("SHA-256").digest(apk).joinToString("") { "%02x".format(it) }
        val json = """{"code":50,"name":"9.9","file":"ChoreBoard-50.apk","sha256":"$sha"}""".toByteArray()
        serve(mapOf("version.json" to json, "ChoreBoard-50.apk" to apk)) { source ->
            runBlocking {
                assertNull(Updater.check(50, source))
                val release = Updater.check(49, source)!!
                assertTrue(runCatching { Updater.download(context, release.copy(sha256 = "0".repeat(64)), source) }.isFailure)
                var last = 0f
                val file = Updater.download(context, release, source) { last = it }
                assertEquals(1f, last)
                assertEquals(apk.size.toLong(), file.length())

                shell("appops set ${context.packageName} REQUEST_INSTALL_PACKAGES allow")
                assertTrue(Updater.allowed(context))
                shell("am start -W -n ${context.packageName}/.MainActivity --ez demo true --ei me 0")
                instrumentation.runOnMainSync { Updater.install(context, file) }
                val opened = (1..30).any { Thread.sleep(500); "packageinstaller" in shell("dumpsys activity activities").lines().filter { it.contains("ResumedActivity") }.joinToString() }
                shell("input keyevent KEYCODE_HOME")
                assertTrue("Android's installer should open", opened)
            }
        }
        serve(emptyMap()) { source -> assertTrue(runBlocking { runCatching { Updater.check(1, source) } }.isFailure) }
    }
}
