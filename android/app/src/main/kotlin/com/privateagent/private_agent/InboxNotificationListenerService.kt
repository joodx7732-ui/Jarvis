package com.privateagent.private_agent

import android.app.Notification
import android.app.RemoteInput
import android.content.Intent
import android.os.Bundle
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import java.util.concurrent.CopyOnWriteArrayList

/**
 * Captures email and SMS notifications from Gmail, Outlook, Yahoo, and native messengers
 * so J.A.R.V.I.S. can triage and read inboxes in real-time.
 */
class InboxNotificationListenerService : NotificationListenerService() {

    companion object {
        @Volatile
        var isConnected: Boolean = false
            private set

        val capturedEmailNotifications = CopyOnWriteArrayList<Map<String, Any>>()
        val capturedSmsNotifications = CopyOnWriteArrayList<Map<String, Any>>()

        private const val MAX_SAVED = 40

        fun getRecentEmails(): List<Map<String, Any>> = capturedEmailNotifications.toList()
        fun getRecentSms(): List<Map<String, Any>> = capturedSmsNotifications.toList()

        /**
         * Sends an inline reply through the RemoteInput action of the newest
         * reply-capable notification, optionally filtered by package name.
         */
        fun replyToLatest(packageHint: String?, replyText: String): Map<String, Any> {
            val service = instance
                ?: return mapOf(
                    "success" to false,
                    "message" to "Notification listener is not connected"
                )
            return service.sendInlineReply(packageHint, replyText)
        }

        @Volatile
        private var instance: InboxNotificationListenerService? = null
    }

    override fun onListenerConnected() {
        super.onListenerConnected()
        instance = this
        isConnected = true
        try {
            val active = activeNotifications
            if (active != null) {
                for (sbn in active) {
                    processNotification(sbn)
                }
            }
        } catch (_: Exception) {}
    }

    override fun onListenerDisconnected() {
        super.onListenerDisconnected()
        isConnected = false
        if (instance === this) instance = null
    }

    override fun onDestroy() {
        if (instance === this) instance = null
        isConnected = false
        super.onDestroy()
    }

    private fun sendInlineReply(
        packageHint: String?,
        replyText: String
    ): Map<String, Any> {
        if (replyText.isBlank()) {
            return mapOf("success" to false, "message" to "Reply text is empty")
        }
        val hint = packageHint?.trim()?.lowercase().orEmpty()
        val active = try {
            activeNotifications?.toList().orEmpty()
        } catch (_: Exception) {
            emptyList()
        }

        val candidates = active
            .filter { it.packageName != packageName }
            .filter { sbn ->
                hint.isEmpty() ||
                    sbn.packageName.lowercase().contains(hint) ||
                    notificationTitle(sbn).lowercase().contains(hint) ||
                    notificationText(sbn).lowercase().contains(hint)
            }
            .sortedByDescending { it.postTime }

        val prioritized = candidates.sortedByDescending { sbn ->
            val pkg = sbn.packageName.lowercase()
            val likelyMessenger = pkg.contains("messaging") ||
                pkg.contains("mms") || pkg.contains("sms") ||
                pkg.contains("whatsapp") || pkg.contains("telegram") ||
                pkg.contains("signal") || pkg.contains("discord") ||
                pkg.contains("slack") || pkg.contains("instagram") ||
                pkg.contains("facebook") || pkg.contains("messenger") ||
                pkg.contains("mail")
            if (likelyMessenger) 1 else 0
        }

        for (sbn in prioritized) {
            val notification = sbn.notification ?: continue
            val actions = notification.actions ?: emptyArray()
            for (action in actions) {
                val inputs = action.remoteInputs ?: continue
                if (inputs.isEmpty()) continue
                val allowsFreeForm = inputs.any { it.allowFreeFormInput }
                if (!allowsFreeForm) continue
                try {
                    val intent = Intent()
                    val results = Bundle()
                    for (input in inputs) {
                        results.putCharSequence(input.resultKey, replyText)
                    }
                    RemoteInput.addResultsToIntent(inputs, intent, results)
                    action.actionIntent.send(applicationContext, 0, intent)
                    return mapOf(
                        "success" to true,
                        "package" to sbn.packageName,
                        "title" to notificationTitle(sbn),
                        "text" to notificationText(sbn),
                        "message" to "Reply sent"
                    )
                } catch (_: Exception) {
                    // Try the next action / notification.
                }
            }
        }
        return mapOf(
            "success" to false,
            "message" to "No reply-capable notification found"
        )
    }

    private fun notificationTitle(sbn: StatusBarNotification): String =
        sbn.notification?.extras
            ?.getCharSequence(Notification.EXTRA_TITLE)?.toString().orEmpty()

    private fun notificationText(sbn: StatusBarNotification): String {
        val extras = sbn.notification?.extras
        return extras?.getCharSequence(Notification.EXTRA_TEXT)?.toString()
            ?: extras?.getCharSequence(Notification.EXTRA_BIG_TEXT)?.toString().orEmpty()
    }

    override fun onNotificationPosted(sbn: StatusBarNotification?) {
        super.onNotificationPosted(sbn)
        if (sbn == null) return
        processNotification(sbn)
    }

    private fun processNotification(sbn: StatusBarNotification) {
        val pkg = sbn.packageName ?: ""
        val extras = sbn.notification?.extras ?: return

        val title = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString() ?: ""
        val text = extras.getCharSequence(Notification.EXTRA_TEXT)?.toString()
            ?: extras.getCharSequence(Notification.EXTRA_BIG_TEXT)?.toString() ?: ""
        val subText = extras.getCharSequence(Notification.EXTRA_SUB_TEXT)?.toString() ?: ""
        val postTime = sbn.postTime

        if (title.isBlank() && text.isBlank()) return

        val item = mapOf(
            "package" to pkg,
            "title" to title,
            "text" to text,
            "subText" to subText,
            "timestamp" to postTime,
            "id" to sbn.id.toString(),
            "key" to sbn.key
        )

        val isEmail = pkg.contains("mail", ignoreCase = true) ||
                pkg.contains("outlook", ignoreCase = true) ||
                pkg == "com.google.android.gm" ||
                pkg == "com.microsoft.office.outlook" ||
                pkg == "com.yahoo.mobile.client.android.mail" ||
                pkg == "com.samsung.android.email.provider"

        val isSms = pkg.contains("messaging", ignoreCase = true) ||
                pkg.contains("mms", ignoreCase = true) ||
                pkg == "com.google.android.apps.messaging" ||
                pkg == "com.samsung.android.messaging"

        if (isEmail) {
            capturedEmailNotifications.removeIf { it["title"] == title && it["text"] == text }
            capturedEmailNotifications.add(0, item)
            if (capturedEmailNotifications.size > MAX_SAVED) {
                capturedEmailNotifications.removeAt(capturedEmailNotifications.size - 1)
            }
        } else if (isSms) {
            capturedSmsNotifications.removeIf { it["title"] == title && it["text"] == text }
            capturedSmsNotifications.add(0, item)
            if (capturedSmsNotifications.size > MAX_SAVED) {
                capturedSmsNotifications.removeAt(capturedSmsNotifications.size - 1)
            }
        }
    }
}

