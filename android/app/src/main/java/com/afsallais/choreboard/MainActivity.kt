package com.afsallais.choreboard

import android.app.Application
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.SystemBarStyle
import androidx.activity.viewModels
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
                val backend = if (demo) DemoBackend() else FirebaseBackend(FirebaseFirestore.getInstance(), FirebaseAuth.getInstance())
                return AppModel(application, backend, !demo && (application as ChoreBoardApp).pushAvailable) as T
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge(SystemBarStyle.dark(0), SystemBarStyle.dark(0))
        super.onCreate(savedInstanceState)
        setContent { BoardTheme { Root(model, if (demo) intent.getIntExtra("tab", 0) else 0) } }
    }
}
