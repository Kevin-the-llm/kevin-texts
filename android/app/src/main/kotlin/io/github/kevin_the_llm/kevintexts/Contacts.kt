package io.github.kevin_the_llm.kevintexts

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.ContactsContract
import android.telephony.PhoneNumberUtils
import android.util.LruCache

/** Names from the phone's contacts. Without the permission, no names. */
class Contacts(private val context: Context) {
    private fun allowed() = context.checkSelfPermission(Manifest.permission.READ_CONTACTS) ==
        PackageManager.PERMISSION_GRANTED

    /**
     * Read every contact's numbers in ONE question, so [nameFor] needs no
     * question of its own for most numbers. Read again after [forget].
     */
    fun load() {
        if (!allowed() || loaded) return
        val map = HashMap<String, MutableList<Pair<String, String>>>()
        try {
            context.contentResolver.query(
                ContactsContract.CommonDataKinds.Phone.CONTENT_URI,
                arrayOf(
                    ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME,
                    ContactsContract.CommonDataKinds.Phone.NUMBER,
                ), null, null, null,
            )?.use { c ->
                while (c.moveToNext()) {
                    val name = c.getString(0) ?: continue
                    val number = c.getString(1) ?: continue
                    val key = Logic.numberKey(number) ?: continue
                    map.getOrPut(key) { ArrayList() }.add(number to name)
                }
            }
        } catch (e: RuntimeException) {
            return
        }
        synchronized(Companion) { byKey = map; loaded = true }
    }

    /** The contact's name for a phone number, or null. */
    fun nameFor(number: String): String? {
        if (number.isBlank() || !allowed()) return null
        cache.get(number)?.let { return it.ifEmpty { null } }
        if (loaded) {
            // The key only finds who MAY match (same last 10 digits). The
            // phone's own rule then checks the whole number, country code
            // included. No sure match: ask the phone below.
            Logic.numberKey(number)?.let { key -> byKey[key] }
                ?.firstOrNull { PhoneNumberUtils.compare(context, it.first, number) }
                ?.let {
                    cache.put(number, it.second)
                    return it.second
                }
        }
        val uri = Uri.withAppendedPath(
            ContactsContract.PhoneLookup.CONTENT_FILTER_URI, Uri.encode(number))
        val name = try {
            context.contentResolver.query(
                uri, arrayOf(ContactsContract.PhoneLookup.DISPLAY_NAME), null, null, null
            )?.use { c -> if (c.moveToFirst()) c.getString(0) else null }
        } catch (e: RuntimeException) {
            null
        }
        cache.put(number, name ?: "")
        return name
    }

    /**
     * True only if the app MAY read the contacts and [number] is in none of
     * them. Without the permission, or on any error, false: the number is
     * treated as known, so spam protection sends nothing to Kevin.
     */
    fun isStranger(number: String): Boolean {
        if (number.isBlank() || !allowed()) return false
        val uri = Uri.withAppendedPath(
            ContactsContract.PhoneLookup.CONTENT_FILTER_URI, Uri.encode(number))
        return try {
            context.contentResolver.query(
                uri, arrayOf(ContactsContract.PhoneLookup._ID), null, null, null
            )?.use { c -> !c.moveToFirst() } ?: false
        } catch (e: RuntimeException) {
            false
        }
    }

    /** Every contact that has a phone number: name, number. */
    fun all(): List<Map<String, Any?>> {
        if (!allowed()) return emptyList()
        val out = ArrayList<Map<String, Any?>>()
        val phone = ContactsContract.CommonDataKinds.Phone.CONTENT_URI
        context.contentResolver.query(
            phone,
            arrayOf(
                ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME,
                ContactsContract.CommonDataKinds.Phone.NUMBER,
            ),
            null, null,
            ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME + " COLLATE NOCASE ASC",
        )?.use { c ->
            val seen = HashSet<String>()
            while (c.moveToNext() && out.size < MAX) {
                val name = c.getString(0) ?: continue
                val number = c.getString(1) ?: continue
                if (seen.add(name + "\n" + number.filter { it.isDigit() })) {
                    out.add(mapOf("name" to name, "number" to number))
                }
            }
        }
        return out
    }

    companion object {
        private const val MAX = 5000
        private val cache = LruCache<String, String>(500)
        @Volatile private var byKey: Map<String, List<Pair<String, String>>> = emptyMap()
        @Volatile private var loaded = false

        fun forget() {
            cache.evictAll()
            loaded = false
        }
    }
}
