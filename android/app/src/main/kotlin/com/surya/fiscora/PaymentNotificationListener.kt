package com.surya.fiscora

import android.app.Notification
import android.content.ComponentName
import android.content.Context
import android.provider.Settings
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import org.json.JSONObject
import java.util.Locale
import java.util.UUID

/**
 * Captures payment notifications from UPI apps, for payments banks no longer
 * send an SMS for (₹500 and below from 2027).
 *
 * Runs only after the user grants Notification access in system settings.
 * Notifications from any other app are ignored, and nothing leaves the
 * device: the text is queued for the Flutter side, which parses it and
 * stores only the transaction fields.
 */
class PaymentNotificationListener : NotificationListenerService() {

    override fun onNotificationPosted(sbn: StatusBarNotification?) {
        if (sbn == null) return
        try {
            val pkg = sbn.packageName ?: return
            if (pkg !in UPI_APPS) return

            val n = sbn.notification ?: return
            if (n.flags and Notification.FLAG_GROUP_SUMMARY != 0) return
            if (n.flags and Notification.FLAG_ONGOING_EVENT != 0) return

            val extras = n.extras ?: return
            val title = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString()?.trim() ?: ""
            val text = (extras.getCharSequence(Notification.EXTRA_BIG_TEXT)
                ?: extras.getCharSequence(Notification.EXTRA_TEXT))?.toString()?.trim() ?: ""
            if (!mentionsRupees("$title $text")) return

            // `when` is the time of the event and stays the same when the app
            // updates the notification; postTime changes on every update.
            val eventAtMs = if (n.`when` > 0) n.`when` else sbn.postTime
            if (isRepeat("$pkg|${sbn.key}|$title|$text")) return

            val body = listOf(title, text).filter { it.isNotEmpty() }.joinToString("\n")
            val id = UUID.randomUUID().toString()
            PendingSmsStore.add(this, JSONObject().apply {
                put("id", id)
                put("source", "notification")
                put("packageName", pkg)
                put("sender", "app:$pkg")
                put("title", title)
                put("text", text)
                put("body", body)
                put("sentAtMs", eventAtMs)
                put("receivedAtMs", eventAtMs)
                // Placeholders: the Dart parser decides amount and direction.
                put("amount", 1.0)
                put("merchant", "")
                put("isDebit", true)
                put("date", "")
            })

            MainActivity.onLiveTransactionCaptured(hashMapOf(
                "id" to id,
                "source" to "notification",
                "packageName" to pkg,
                "sender" to "app:$pkg",
                "title" to title,
                "text" to text,
                "body" to body,
                "sentAtMs" to eventAtMs,
                "receivedAtMs" to eventAtMs,
                "amount" to 1.0,
                "merchant" to "",
                "isDebit" to true,
                "date" to ""
            ))
        } catch (e: Exception) {
            e.printStackTrace()
        }
    }

    companion object {
        /** Keep in sync with PaymentNotificationParser.apps on the Dart side. */
        val UPI_APPS = setOf(
            "com.google.android.apps.nbu.paisa.user", // Google Pay
            "com.phonepe.app",
            "net.one97.paytm",
            "in.org.npci.upiapp", // BHIM
            "com.dreamplug.androidapp", // CRED
            "com.naviapp",
            "com.mobikwik_new"
        )

        private val RUPEES = Regex("(?:₹|\\brs\\.?|\\binr)\\s*[0-9]", RegexOption.IGNORE_CASE)

        fun mentionsRupees(s: String) = RUPEES.containsMatchIn(s.lowercase(Locale.ROOT))

        // Apps re-post the same notification (progress, then success). Remember
        // what was queued recently so one payment is queued once.
        private const val REPEAT_WINDOW_MS = 10 * 60 * 1000L
        private val recent = LinkedHashMap<String, Long>()

        @Synchronized
        private fun isRepeat(key: String): Boolean {
            val now = System.currentTimeMillis()
            recent.entries.removeAll { now - it.value > REPEAT_WINDOW_MS }
            if (recent.containsKey(key)) return true
            recent[key] = now
            return false
        }

        fun isAccessGranted(context: Context): Boolean {
            val enabled = Settings.Secure.getString(context.contentResolver, "enabled_notification_listeners") ?: return false
            val me = ComponentName(context, PaymentNotificationListener::class.java)
            return enabled.split(":").any { ComponentName.unflattenFromString(it) == me }
        }
    }
}
