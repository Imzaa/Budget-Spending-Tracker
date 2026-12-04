package com.budgettracking.budget_tracking

import android.app.Notification
import android.content.Context
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import org.json.JSONArray
import org.json.JSONObject

class PaymentNotificationListener : NotificationListenerService() {

    companion object {
        const val PREFS_NAME = "budget_tracking_notif_prefs"
        const val KEY_QUEUE = "queue"

        private val WATCHED_PACKAGES = setOf(
            "com.maybank2u.life",
            "com.maybank2u.m2umobile",
            "com.cimbmalaysia.octo",
            "my.com.tngdigital.ewallet",
            "com.grabtaxi.passenger",
            "com.gxbank.my",
            "com.pbebank.pbengage",
            "com.rhbgroup.rhbmobilebanking",
            "my.com.hongleongconnect.mobileconnect",
            "com.shopee.my",
            "com.myboost.app",
            "com.google.android.apps.walletnfcrel",
            "com.ambank.amonline",
            "com.bankislam.bimbmobile"
        )

        private val PAYMENT_PATTERN = Regex(
            """(?i)\b(rm|myr)\s*[\d,]+(\.\d{1,2})?"""
        )
    }

    override fun onNotificationPosted(sbn: StatusBarNotification?) {
        if (sbn == null) return
        if ((sbn.notification.flags and Notification.FLAG_GROUP_SUMMARY) != 0) return

        val pkg = sbn.packageName ?: return
        if (!WATCHED_PACKAGES.contains(pkg)) return

        val extras = sbn.notification.extras ?: return
        val title = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString()?.trim() ?: ""
        val bigText = extras.getCharSequence(Notification.EXTRA_BIG_TEXT)?.toString()?.trim()
        val body = (bigText ?: extras.getCharSequence(Notification.EXTRA_TEXT)?.toString() ?: "").trim()

        val combined = "$title $body".trim()
        if (combined.isEmpty() || !PAYMENT_PATTERN.containsMatchIn(combined)) return

        val prefs = applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val raw = prefs.getString(KEY_QUEUE, "[]") ?: "[]"
        val arr = try {
            JSONArray(raw)
        } catch (_: Exception) {
            JSONArray()
        }

        // Skip back-to-back identical notification
        if (arr.length() > 0) {
            val last = arr.optJSONObject(arr.length() - 1)
            if (last != null &&
                last.optString("package_name") == pkg &&
                last.optString("text") == body &&
                kotlin.math.abs(sbn.postTime - last.optLong("posted_at")) < 5000
            ) {
                return
            }
        }

        val item = JSONObject().apply {
            put("package_name", pkg)
            put("title", title)
            put("text", body)
            put("posted_at", sbn.postTime)
        }
        arr.put(item)

        // Cap queue at 100 entries
        val trimmed = JSONArray()
        val start = kotlin.math.max(0, arr.length() - 100)
        for (i in start until arr.length()) {
            trimmed.put(arr.get(i))
        }
        prefs.edit().putString(KEY_QUEUE, trimmed.toString()).apply()
    }
}
