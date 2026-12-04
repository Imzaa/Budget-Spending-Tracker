package com.budgettracking.budget_tracking

import android.content.Context
import android.content.Intent
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {

    private val channelName = "com.budgettracking/notifications"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "isNotificationAccessEnabled" -> {
                        val enabled = Settings.Secure.getString(
                            contentResolver,
                            "enabled_notification_listeners"
                        ) ?: ""
                        result.success(enabled.contains(packageName))
                    }
                    "openNotificationAccessSettings" -> {
                        val intent = Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(intent)
                        result.success(true)
                    }
                    "drainCapturedNotifications" -> {
                        val prefs = applicationContext.getSharedPreferences(
                            PaymentNotificationListener.PREFS_NAME,
                            Context.MODE_PRIVATE
                        )
                        val json = prefs.getString(PaymentNotificationListener.KEY_QUEUE, "[]") ?: "[]"
                        prefs.edit().remove(PaymentNotificationListener.KEY_QUEUE).apply()
                        result.success(json)
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
