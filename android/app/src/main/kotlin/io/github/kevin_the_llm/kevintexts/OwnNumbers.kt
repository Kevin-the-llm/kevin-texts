package io.github.kevin_the_llm.kevintexts

import android.content.Context
import android.os.Build
import android.telephony.SubscriptionManager
import android.telephony.TelephonyManager

/**
 * This phone's own numbers. A group text lists every member, this phone too.
 * The app must know which number is "me", or it treats the person as one more
 * member of their own group. Many SIMs do not tell the phone their number,
 * so the person can also type it in; that one is kept in the app's own
 * settings, on this phone only.
 */
class OwnNumbers(private val context: Context) {
    private val prefs get() = context.getSharedPreferences("kevintexts", Context.MODE_PRIVATE)

    fun saved(): String? = prefs.getString(KEY, null)?.takeIf { it.isNotBlank() }

    fun save(number: String?) {
        prefs.edit().apply {
            if (number.isNullOrBlank()) remove(KEY) else putString(KEY, number.trim())
        }.apply()
    }

    /** Every number the phone or the person gave for this phone. */
    @Suppress("DEPRECATION")
    fun all(): Set<String> {
        val out = LinkedHashSet<String>()
        saved()?.let { out.add(it) }
        try {
            val subs = context.getSystemService(SubscriptionManager::class.java)
            for (info in subs?.activeSubscriptionInfoList ?: emptyList()) {
                val n = if (Build.VERSION.SDK_INT >= 33) subs.getPhoneNumber(info.subscriptionId)
                else info.number
                if (!n.isNullOrBlank()) out.add(n)
            }
            context.getSystemService(TelephonyManager::class.java)?.line1Number
                ?.takeIf { it.isNotBlank() }?.let { out.add(it) }
        } catch (e: SecurityException) {
            // The person did not allow it. The typed number is all there is.
        } catch (e: RuntimeException) {
            // A phone with no SIM part.
        }
        return out
    }

    fun isMine(number: String, own: Set<String> = all()): Boolean =
        own.any { Logic.sameNumber(it, number) }

    companion object {
        private const val KEY = "own_number"
    }
}
