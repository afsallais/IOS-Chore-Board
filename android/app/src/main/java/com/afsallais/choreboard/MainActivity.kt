package com.afsallais.choreboard

import android.app.Application
import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.SystemBarStyle
import androidx.activity.viewModels
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.edit
import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import com.google.firebase.FirebaseApp
import com.google.firebase.FirebaseOptions
import com.google.firebase.auth.FirebaseAuth
import com.google.firebase.firestore.FirebaseFirestore

class ChoreBoardApp : Application() {
    /** Push needs the Android app's own settings from google-services.json. */
    var pushAvailable = false; private set

    override fun onCreate() {
        super.onCreate()
        Notifications.createChannels(this)
        pushAvailable = FirebaseApp.getApps(this).isNotEmpty() || FirebaseApp.initializeApp(this) != null
        // Without that file, use the web board's public settings, the same ones as in index4.html.
        if (!pushAvailable) FirebaseApp.initializeApp(this, FirebaseOptions.Builder()
            .setProjectId("trash-removal-27506")
            .setApplicationId("1:826302742550:web:28dad8c55c892661597537")
            .setApiKey("AIzaSyATlbBQsg6u4uLAfkq3vT9BOVpsLxz8wno")
            .build())
    }
}

class MainActivity : ComponentActivity() {
    /** Made-up people, for tests and screenshots. */
    private val demo get() = BuildConfig.DEBUG && intent.getBooleanExtra("demo", false)

    private val model: AppModel by viewModels {
        object : ViewModelProvider.Factory {
            @Suppress("UNCHECKED_CAST")
            override fun <T : ViewModel> create(modelClass: Class<T>): T {
                if (demo) getSharedPreferences("app", MODE_PRIVATE).edit(commit = true) {
                    clear()
                    if (intent.hasExtra("me")) putInt("me", intent.getIntExtra("me", 0))
                }
                val backend = if (demo) DemoBackend(finished = intent.getBooleanExtra("done", false)) else FirebaseBackend(FirebaseFirestore.getInstance(), FirebaseAuth.getInstance())
                return AppModel(application, backend, !demo && (application as ChoreBoardApp).pushAvailable, demo) as T
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        show(intent)
        setContent {
            val dark = when (model.appearance) { Appearance.System -> isSystemInDarkTheme(); Appearance.Light -> false; Appearance.Dark -> true }
            LaunchedEffect(dark) {
                val bars = if (dark) SystemBarStyle.dark(0) else SystemBarStyle.light(0, 0)
                enableEdgeToEdge(bars, bars)
            }
            BoardTheme(dark) { Root(model, page, { page = null }) }
        }
    }

    override fun onResume() {
        super.onResume()
        model.checkForUpdate(asked = false)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        show(intent)
    }

    /** A screen to open: set by notifications, and by the screenshot script in demo builds. */
    private var page by mutableStateOf<String?>(null)
    private fun show(intent: Intent) { page = intent.getStringExtra("page") ?: page }
}
