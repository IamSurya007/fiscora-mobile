package com.surya.fiscora

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.telephony.SmsMessage
import androidx.core.app.NotificationCompat
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

class SmsReceiver : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == "android.provider.Telephony.SMS_RECEIVED") {
            val bundle = intent.extras
            if (bundle != null) {
                try {
                    val pdus = bundle.get("pdus") as Array<*>?
                    if (pdus != null) {
                        val format = bundle.getString("format")
                        val messages = pdus.map { pdu ->
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                                SmsMessage.createFromPdu(pdu as ByteArray, format)
                            } else {
                                @Suppress("DEPRECATION")
                                SmsMessage.createFromPdu(pdu as ByteArray)
                            }
                        }

                        // A long SMS arrives as several PDUs. Join the parts per sender so the
                        // body matches what the inbox stores (and what the scan dedup key uses).
                        val receivedAtMs = System.currentTimeMillis()
                        messages.groupBy { it.originatingAddress ?: "" }.forEach { (sender, parts) ->
                            if (!isLikelyTransactionalSender(sender)) return@forEach

                            val body = parts.joinToString("") { it.messageBody ?: "" }
                            val sentAtMs = parts.first().timestampMillis

                            if (!mayBeTransaction(body)) return@forEach
                            val parsed = parseSms(body, sentAtMs, receivedAtMs)
                            saveAndNotifyTransaction(context, parsed, sender)
                        }
                    }
                } catch (e: Exception) {
                    e.printStackTrace()
                }
            }
        }
    }

    /**
     * Banks text from a DLT header ("VM-HDFCBK", "AX-SBIINB-S"), never from a phone
     * number. "-P" marks promotional headers. Which headers belong to a bank is decided
     * by SmsParserService: a list here silently dropped every bank it did not know.
     */
    private fun isLikelyTransactionalSender(sender: String): Boolean {
        val s = sender.uppercase(Locale.ROOT).trim()
        if (s.isEmpty() || s.endsWith("-P")) return false
        return !s.matches(Regex("^\\+?\\d{4,}$"))
    }

    /**
     * Cheap filter for what is worth handing to the Dart parser, which has the real rules
     * and rejects what is not a transaction. OTPs are never stored.
     */
    private fun mayBeTransaction(body: String): Boolean {
        val lower = body.lowercase(Locale.ROOT)
        if (OTP_PATTERN.containsMatchIn(lower)) return false
        return MOVEMENT.containsMatchIn(lower) && lower.any { it.isDigit() }
    }

    private class ParsedTxn(
        /** 0 when only the Dart parser can tell; no notification is shown then. */
        val amount: Double,
        val merchant: String,
        val isDebit: Boolean,
        val date: String,
        val body: String,
        val sentAtMs: Long,
        val receivedAtMs: Long
    )

    /**
     * Quick reading of the SMS for the notification text only. What gets saved is what
     * SmsParserService makes of the body.
     */
    private fun parseSms(body: String, sentAtMs: Long, receivedAtMs: Long): ParsedTxn {
        val settled = body.lowercase(Locale.ROOT).replace(HYPOTHETICAL, " ")
        val isNotice = NON_TRANSACTION_PHRASES.any { settled.contains(it) }
        val debit = if (isNotice) null else detectDirection(settled)
        val amount = if (debit == null) null else extractTransactionAmount(body)

        val dateStr = SimpleDateFormat("yyyy-MM-dd HH:mm:ss", Locale.ROOT).format(Date(receivedAtMs))
        return ParsedTxn(
            amount ?: 0.0,
            if (amount == null) UNKNOWN_MERCHANT else findMerchant(body, debit == true),
            debit ?: true, dateStr, body, sentAtMs, receivedAtMs
        )
    }

    private fun findMerchant(body: String, isDebit: Boolean): String {
        val pattern = if (isDebit) PAYEE else PAYER
        for (m in pattern.findAll(body)) {
            val name = m.groupValues[1].trim()
            if (name.length !in 2..30 || NOT_A_NAME.containsMatchIn(name) || !name.any { it.isLetter() }) continue
            return cleanMerchantName(name)
        }
        return UNKNOWN_MERCHANT
    }

    /** true = debit, false = credit, null = not a transaction. Mirrors SmsParserService.detectDirection. */
    private fun detectDirection(lower: String): Boolean? {
        if (REVERSED.containsMatchIn(lower)) return false
        val d = STRONG_DEBIT.find(lower)
        val c = STRONG_CREDIT.find(lower)
        if (d != null && c != null) return d.range.first < c.range.first
        if (d != null) return true
        if (c != null) return false
        // Weaker verbs: refunds/receipts win over "payment of", so "payment of Rs X received"
        // (a card bill payment) and "refund for your payment" are credits.
        if (CREDIT_HINTS.containsMatchIn(lower)) return false
        if (DEBIT_HINTS.containsMatchIn(lower)) return true
        return null
    }

    /** First rupee amount that is not labelled as a balance or limit. */
    private fun extractTransactionAmount(body: String): Double? {
        for (m in AMOUNT_PATTERN.findAll(body)) {
            val before = body.substring(maxOf(0, m.range.first - 20), m.range.first)
            if (BALANCE_LABEL.containsMatchIn(before)) continue
            val value = m.groupValues[1].replace(",", "").toDoubleOrNull() ?: continue
            if (value > 0) return value
        }
        return null
    }

    private companion object {
        const val UNKNOWN_MERCHANT = "Unknown Merchant"
        val MOVEMENT = Regex("\\b(?:debited|credited|deducted|debit|credit|dr\\.?|cr\\.?|sent|received|paid|spent|charged|withdrawn|withdrawal|deposited|transferred|transfer|refund|refunded|reversed|txn|transaction|payment|purchase)\\b")
        val HYPOTHETICAL = Regex("\\b(?:will|shall|would|may|can|to) (?:be|get) (?:auto[ -]?)?(?:debited|deducted|charged|credited|reversed|refunded|paid)\\b|\\bnot (?:been )?(?:debited|deducted|credited)\\b")
        val PAYEE = Regex("\\b(?:to|at|towards)\\s+(?:vpa\\s+)?([^\\n;,(]+?)(?=\\s+(?:on|ref|refno|via|from|using|upi|avl|bal|for)\\b|\\.(?:\\s|$)|[\\n;,(]|$)", RegexOption.IGNORE_CASE)
        val PAYER = Regex("\\b(?:from|by)\\s+(?:vpa\\s+)?([^\\n;,(]+?)(?=\\s+(?:on|ref|refno|via|to|using|upi|avl|bal|for)\\b|\\.(?:\\s|$)|[\\n;,(]|$)", RegexOption.IGNORE_CASE)
        val NOT_A_NAME = Regex("^(?:rs|inr|the|your|you|call|sms|block|upi)\\b|₹|\\b(?:a/c|acct|account|ac|card)\\b|https?:", RegexOption.IGNORE_CASE)

        val NON_TRANSACTION_PHRASES = arrayOf(
            "pre-approved", "preapproved", "pre approved", "instant loan", "apply now",
            "loan offer", "credit limit enhance", "win up to", "you have won", "claim your reward",
            "click to apply", "download the app to claim", "buy now pay later", "shop now",
            "exclusive offer", "limited period offer", "unsubscribe",
            "declined", "has failed", "transaction failed", "unsuccessful",
            "could not be processed", "is due on", "statement is generated", "total due", "eligible for",
            "payment due", "minimum amount due", "total amount due", "has requested",
            "collect request", "is scheduled"
        )
        val OTP_PATTERN = Regex("\\b(?:otp|one[ -]time password|verification code)\\b")

        fun words(vararg w: String) = Regex("\\b(?:" + w.joinToString("|") { Regex.escape(it) } + ")\\b")
        val REVERSED = words("reversed", "refunded", "credited back")
        val STRONG_DEBIT = words("debited", "debit of", "debit by", "deducted")
        val STRONG_CREDIT = words("credited", "credit of", "credit by")
        val CREDIT_HINTS = words("refund", "refunded", "reversed", "reversal", "received", "deposited")
        val DEBIT_HINTS = Regex("\\b(?:sent|paid|spent|charged|withdrawn|withdrawal|purchase|txn of|payment of|used at)\\b|\\b(?:txn|transaction)\\s+(?:of\\s+)?(?:rs|inr|₹)")

        val AMOUNT_PATTERN = Regex("(?:\\b(?:rs|inr|rupees?)|₹)\\.?\\s*:?\\s*([0-9][0-9,]*(?:\\.[0-9]+)?)", RegexOption.IGNORE_CASE)
        val BALANCE_LABEL = Regex("(?:bal(?:ance)?|limit|lmt)[^0-9]{0,12}$", RegexOption.IGNORE_CASE)
    }

    private fun cleanMerchantName(name: String): String {
        var cleaned = name.replace(Regex("\\s+"), " ").trim()
        if (cleaned.contains("@")) {
            cleaned = cleaned.split("@")[0]
        }

        // Capitalize words
        val words = cleaned.split(" ")
        val capitalized = StringBuilder()
        for (w in words) {
            if (w.isNotEmpty()) {
                capitalized.append(w.substring(0, 1).uppercase(Locale.ROOT))
                if (w.length > 1) {
                    capitalized.append(w.substring(1).lowercase(Locale.ROOT))
                }
                capitalized.append(" ")
            }
        }
        return capitalized.toString().trim()
    }

    private fun saveAndNotifyTransaction(context: Context, txn: ParsedTxn, sender: String) {
        val txnMap = hashMapOf<String, Any>(
            "amount" to txn.amount,
            "merchant" to txn.merchant,
            "isDebit" to txn.isDebit,
            "date" to txn.date,
            "body" to txn.body,
            "source" to "sms",
            "sender" to sender,
            "sentAtMs" to txn.sentAtMs,
            "receivedAtMs" to txn.receivedAtMs
        )

        // 1. Queue it so Flutter saves it even if the app is not running
        val id = java.util.UUID.randomUUID().toString()
        txnMap["id"] = id
        try {
            PendingSmsStore.add(context, JSONObject().apply {
                put("id", id)
                put("amount", txn.amount)
                put("merchant", txn.merchant)
                put("isDebit", txn.isDebit)
                put("date", txn.date)
                put("body", txn.body)
                put("source", "sms")
                put("sender", sender)
                put("sentAtMs", txn.sentAtMs)
                put("receivedAtMs", txn.receivedAtMs)
            })
        } catch (e: Exception) {
            e.printStackTrace()
        }

        // 2. Notify live MainActivity if open
        MainActivity.onLiveTransactionCaptured(txnMap)

        // 3. Tell the user, when this quick reading is sure enough to quote the amount
        if (txn.amount > 0) showNotification(context, txn, sender)
    }

    private fun showNotification(context: Context, txn: ParsedTxn, sender: String) {
        val channelId = "fiscora_sms_capture"
        val notificationId = System.currentTimeMillis().toInt()

        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                channelId,
                "Fiscora Auto-Capture",
                NotificationManager.IMPORTANCE_HIGH
            ).apply {
                description = "Alerts for incoming transaction SMS"
            }
            manager.createNotificationChannel(channel)
        }

        // Tap opens MainActivity
        val intent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra("amount", txn.amount)
            putExtra("merchant", txn.merchant)
            putExtra("isDebit", txn.isDebit)
            putExtra("date", txn.date)
            putExtra("body", txn.body)
            putExtra("source", "sms")
            putExtra("sender", sender)
            putExtra("sentAtMs", txn.sentAtMs)
            putExtra("receivedAtMs", txn.receivedAtMs)
        }

        val pendingIntentFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }

        val pendingIntent = PendingIntent.getActivity(
            context,
            notificationId,
            intent,
            pendingIntentFlags
        )

        val direction = if (txn.isDebit) "debited" else "credited"
        val message = String.format(
            Locale.ROOT,
            "₹%.2f %s at %s. Open Fiscora to review.",
            txn.amount,
            direction,
            txn.merchant
        )

        val builder = NotificationCompat.Builder(context, channelId)
            .setSmallIcon(android.R.drawable.ic_menu_my_calendar)
            .setContentTitle("Transaction captured")
            .setContentText(message)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(true)
            .setContentIntent(pendingIntent)

        manager.notify(notificationId, builder.build())
    }
}
