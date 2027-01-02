package io.github.kevin_the_llm.kevintexts

import android.content.Context
import android.telephony.SmsManager
import android.telephony.SubscriptionInfo
import android.telephony.SubscriptionManager
import android.util.Log

/** A SIM that is on. [id] is Android's "subscription id". */
data class Sim(val id: Int, val name: String)

/** The phone's SIMs, and the one the person chose for each chat. */
class Sims(private val context: Context) {
    private val prefs = context.getSharedPreferences("kevintexts", Context.MODE_PRIVATE)

    /** The SIMs that are on, by slot. Empty if the phone does not tell. */
    fun all(): List<Sim> {
        val active = activeSims()
        val names = Logic.simNames(active.map { info ->
            Logic.SimLabel(info.displayName?.toString() ?: "", info.simSlotIndex + 1)
        })
        return active.mapIndexed { i, info -> Sim(info.subscriptionId, names[i]) }
    }

    private fun activeSims(): List<SubscriptionInfo> = try {
        val manager = context.getSystemService(SubscriptionManager::class.java)
        val active = manager?.activeSubscriptionInfoList ?: emptyList()
        active.sortedBy { it.simSlotIndex }
    } catch (e: RuntimeException) {
        // The person did not allow it, or the phone has no SIM part.
        Log.i(Sender.TAG, "no list of SIMs: " + e.javaClass.simpleName)
        emptyList()
    }

    /** The SIM the phone uses for texts. [PHONE_CHOICE]: it asks every time. */
    fun usual(): Int = SmsManager.getDefaultSmsSubscriptionId()

    /**
     * The SIM the person chose for a chat. [PHONE_CHOICE] if they chose none,
     * or if it is not in the phone now.
     */
    fun ofChat(threadId: Long): Int {
        val chosen = prefs.getInt(key(threadId), PHONE_CHOICE)
        return Logic.simToUse(chosen, all().map { it.id })
    }

    /** Use the SIM [simId] for a chat. [PHONE_CHOICE] forgets the choice. */
    fun choose(threadId: Long, simId: Int) {
        val change = prefs.edit()
        if (simId == PHONE_CHOICE) change.remove(key(threadId)) else change.putInt(key(threadId), simId)
        change.apply()
    }

    companion object {
        /** No SIM is chosen: the phone's own setting decides. */
        const val PHONE_CHOICE = -1

        private fun key(threadId: Long) = "sim_$threadId"
    }
}
