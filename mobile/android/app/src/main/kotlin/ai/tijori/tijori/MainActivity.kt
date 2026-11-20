package ai.tijori.tijori

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/// App lock support (ADR-009) on channel "tijori/screen_security":
/// blocks screenshots on sensitive screens, hides Tijori from the recent-apps
/// snapshot, and tells the app when the screen turns off so it can lock.
class MainActivity : FlutterActivity() {
    private var securityChannel: MethodChannel? = null

    private val screenOff = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            securityChannel?.invokeMethod("screenOff", null)
        }
    }

    // An alarm reminder (flutter_local_notifications full-screen intent)
    // opens Tijori with this action. Only then may it show over the lock
    // screen and turn the screen on (ADR-016); never for ordinary use.
    private fun allowOverLockScreen(intent: Intent?) {
        val alarm = intent?.action == "SELECT_NOTIFICATION"
        setShowWhenLocked(alarm)
        setTurnScreenOn(alarm)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        allowOverLockScreen(intent)
    }

    override fun onStop() {
        // Once Tijori is out of sight, it never shows over the lock screen.
        setShowWhenLocked(false)
        setTurnScreenOn(false)
        super.onStop()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        allowOverLockScreen(intent)
        // Android 13+: no snapshot of Tijori in the recent-apps list.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            setRecentsScreenshotEnabled(false)
        }
        val filter = IntentFilter(Intent.ACTION_SCREEN_OFF)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(screenOff, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            registerReceiver(screenOff, filter)
        }
    }

    override fun onDestroy() {
        unregisterReceiver(screenOff)
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        securityChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "tijori/screen_security",
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "setSecure" -> {
                        if (call.arguments == true) {
                            window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        } else {
                            window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        }
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }
}
