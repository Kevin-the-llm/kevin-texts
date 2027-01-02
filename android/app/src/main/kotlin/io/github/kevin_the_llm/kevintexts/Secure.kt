// Secure chat: MLS (RFC 9420) with the post-quantum X-Wing ciphersuite,
// through the app's own Rust engine (native/secure_mls, on OpenMLS). Every
// message is sealed on this phone before it leaves. The home relay only
// passes sealed messages along; this file talks to it and keeps the chats.
package io.github.kevin_the_llm.kevintexts

import android.content.Context
import android.util.Log
import java.io.IOException
import java.util.UUID
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.json.JSONObject
import uniffi.secure_mls.ChatSettings
import uniffi.secure_mls.MlsProblem
import uniffi.secure_mls.Opened
import uniffi.secure_mls.SecureMls

/** Words for the person, when a secure chat job can't be done. */
class SecureError(message: String) : Exception(message)

object Secure {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    /** One job at a time touches the engine, the chats and the relay's place in the inbox. */
    private val gate = Mutex()
    private var app: Context? = null
    @Volatile private var engine: SecureMls? = null
    private var relay: Relay? = null
    private var store: SecureChats? = null
    private var listening: Job? = null

    /** The chat the person looks at now, or null. The screen says so. */
    @Volatile private var front: String? = null

    /** "signedOut", "starting" (not heard from the relay yet), "home" (it answers) or "away". */
    @Volatile var state: String = "signedOut"
        private set

    /** When the relay token ends (Unix seconds), as the relay last said. 0: not known yet. */
    @Volatile private var tokenEndsAt: Long = 0L

    /** The relay is new enough for pictures. Null: it has not said yet. */
    @Volatile private var relayTakesPictures: Boolean? = null

    /** Hears "rooms", or a chat's id when that chat changed. */
    val watch = ChangeWatch()

    /** Start from the saved login, if there is one. Safe to call many times. */
    fun start(context: Context) {
        val appContext = context.applicationContext
        app = appContext
        scope.launch {
            gate.withLock {
                if (engine != null) return@withLock
                val saved = Vault(appContext).read() ?: return@withLock
                try {
                    openEngine(appContext, saved)
                    // Not "away" yet: the screens would warn about the VPN at home.
                    state = "starting"
                    startListening()
                    SecureService.startIfSignedIn(appContext)
                } catch (e: Throwable) {
                    Log.w(TAG, "secure chat did not start: " + e.javaClass.simpleName)
                    ErrorLog(appContext).add("secure chat did not start", e)
                    state = "away"
                }
            }
            watch.changed("rooms")
        }
    }

    /** Load this phone's MLS keys, chats and relay login. */
    private fun openEngine(context: Context, saved: JSONObject) {
        val account = saved.getString("account")
        val savedEngine = SealedFile(context, "mls").read()
        engine = SecureMls.open(account, savedEngine)
        relay = Relay(context, saved.getString("server"), saved.getString("token"))
        store = SecureChats(context)
    }

    /**
     * Sign this phone in with the person's Kevin login. The Kevin token goes
     * to the relay once, which gives this phone its own relay token.
     */
    suspend fun signIn(context: Context, server: String, kevinToken: String) {
        val appContext = context.applicationContext
        app = appContext
        val address = server.trim().trimEnd('/')
        if (!address.startsWith("https://")) throw SecureError("The address must start with https://")
        gate.withLock {
            if (engine != null) throw SecureError("Secure chat is already signed in.")
            try {
                val (token, account) = Relay(appContext, address, null).signIn(kevinToken)
                // A new sign-in starts with new keys: the relay dropped this person's old ones.
                SealedFile(appContext, "mls").write(null)
                SecureChats(appContext).wipe()
                val saved = JSONObject().put("server", address).put("token", token).put("account", account)
                Vault(appContext).write(saved)
                openEngine(appContext, saved)
                saveEngine()
                // The relay just answered the sign-in.
                state = "home"
                startListening()
                SecureService.startIfSignedIn(appContext)
            } catch (e: Throwable) {
                forgetEverything(appContext)
                throw plain(e)
            }
        }
        watch.changed("rooms")
    }

    suspend fun signOut(context: Context) {
        val appContext = context.applicationContext
        gate.withLock {
            try { relay?.signOut() } catch (e: Exception) {}
            forgetEverything(appContext)
        }
        watch.changed("rooms")
    }

    /** Stop listening and take every secure chat file off this phone. */
    private fun forgetEverything(context: Context) {
        listening?.cancel()
        listening = null
        engine?.close()
        engine = null
        relay = null
        store = null
        front = null
        tokenEndsAt = 0L
        relayTakesPictures = null
        state = "signedOut"
        Vault(context).write(null)
        SealedFile(context, "mls").write(null)
        SecureChats(context).wipe()
        Pins(context).dropSecure()
        ChatColors(context).dropSecure()
        Snoozes(context).dropSecure()
        Drafts(context).forgetSecure()
        // A new login may be another relay, or a fresh inbox numbered from 1.
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().remove("after").apply()
        synchronized(told) { told.clear() }
        SecureService.stop(context)
    }

    /**
     * Get a new relay token with a fresh Kevin login, before the old one ends
     * (the relay keeps each for 30 days). The chats and keys stay.
     */
    suspend fun renew(kevinToken: String) {
        val appContext = app ?: throw SecureError("Secure chat is off.")
        gate.withLock {
            val currentRelay = relay ?: throw SecureError("Secure chat is off.")
            val saved = Vault(appContext).read() ?: throw SecureError("Secure chat is off.")
            val (token, account) = try {
                currentRelay.signIn(kevinToken)
            } catch (e: Throwable) {
                throw plain(e)
            }
            if (account != saved.getString("account")) {
                throw SecureError("That Kevin login is someone else's.")
            }
            saved.put("token", token)
            Vault(appContext).write(saved)
            relay = Relay(appContext, saved.getString("server"), token)
            tokenEndsAt = 0L
        }
        startListening()
        watch.changed("rooms")
    }

    /** The relay token ends within [RENEW_BEFORE_SECONDS], or already ended. */
    fun renewDue(): Boolean {
        if (engine == null || tokenEndsAt == 0L) return false
        val now = System.currentTimeMillis() / 1000
        return tokenEndsAt - now < RENEW_BEFORE_SECONDS
    }

    /** The account this phone signed in as, or null. */
    fun me(): String? = try { engine?.account() } catch (e: Exception) { null }

    /** The relay this phone signed in to, or null. */
    fun server(context: Context): String? =
        try { Vault(context.applicationContext).read()?.optString("server")?.ifEmpty { null } } catch (e: Exception) { null }

    private fun startListening() {
        listening?.cancel()
        listening = scope.launch {
            while (isActive) {
                val keepGoing = listenOnce()
                if (!keepGoing) break
            }
        }
    }

    /** One round: top up key packages, send what waits, fetch new mail. False to stop. */
    private suspend fun listenOnce(): Boolean {
        try {
            relayRound(
                send = {
                    gate.withLock {
                        topUpKeyPackages()
                        sendWaiting()
                    }
                    fetchPictures()
                },
                answered = { setState("home") },
                waitForMail = { fetchAndOpen() },
            )
            return true
        } catch (e: RelayRefused) {
            if (e.status == 401) {
                Log.w(TAG, "secure chat login ended")
                // The app renews with a Kevin login the next time it is open.
                tokenEndsAt = 1L
                setState("away")
                return false
            }
            Log.w(TAG, "the relay refused: " + e.status)
        } catch (e: IOException) {
            setState("away")
        } catch (e: Exception) {
            Log.w(TAG, "secure chat round failed: " + e.javaClass.simpleName)
        }
        delay(RETRY_MS)
        return true
    }

    private fun setState(newState: String) {
        if (state == newState) return
        state = newState
        watch.changed("rooms")
    }

    /** Keep enough key packages at the relay that others can add this phone to chats. */
    private fun topUpKeyPackages() {
        val currentRelay = relay ?: return
        val currentEngine = engine ?: return
        val me = currentRelay.me()
        tokenEndsAt = me.tokenEndsAt
        relayTakesPictures = me.takesPictures
        if (me.keyPackagesLeft >= KEY_PACKAGES_LOW) return
        val packages = currentEngine.newKeyPackages(KEY_PACKAGES_BATCH.toUInt())
        // Saved first: the private halves must not be lost once the public ones are out.
        saveEngine()
        currentRelay.uploadKeyPackages(packages)
    }

    /** Wait at the relay for new mail, then open and keep it. */
    private suspend fun fetchAndOpen() {
        val currentRelay = relay ?: return
        val after = lastInboxId()
        val messages = currentRelay.fetch(after, LONG_POLL_SECONDS)
        if (messages.isEmpty()) return
        val changedChats = HashSet<String>()
        gate.withLock {
            for (message in messages) {
                val chatId = openOne(message)
                if (chatId != null) changedChats.add(chatId)
            }
            saveEngine()
            store?.save()
            setLastInboxId(messages.last().id)
        }
        // Only after both are saved, so a crash can't lose a message.
        currentRelay.done(messages.last().id)
        learnNames(changedChats)
        for (chatId in changedChats) {
            watch.changed(chatId)
            tellIfNew(chatId)
        }
        watch.changed("rooms")
    }

    /**
     * Ask the relay for the name of anyone in [chatIds] this phone has no name
     * for, such as the person who started a chat with us. Best effort.
     */
    private fun learnNames(chatIds: Set<String>) {
        val currentRelay = relay ?: return
        val currentStore = store ?: return
        var learned = false
        for (chatId in chatIds) {
            val others = try { othersIn(chatId) } catch (e: Exception) { continue }
            for (account in others) {
                if (currentStore.nameOf(account) != null) continue
                val found = try { currentRelay.people(account) } catch (e: Exception) { continue }
                for ((foundAccount, name) in found) {
                    if (foundAccount == account) {
                        currentStore.rememberName(account, name)
                        learned = true
                    }
                }
            }
        }
        if (learned) currentStore.save()
    }

    /** Open one relay message. Gives the chat it changed, or null. */
    private fun openOne(message: RelayMessage): String? {
        val currentEngine = engine ?: return null
        val opened = try {
            currentEngine.openMessage(message.body)
        } catch (e: MlsProblem) {
            Log.w(TAG, "a secure message did not open: " + e.javaClass.simpleName)
            return null
        }
        return when (opened) {
            is Opened.Text -> keepText(opened, message.sender)
            is Opened.Joined -> keepJoin(currentEngine, opened.chatId, message.sender)
            is Opened.Changed -> opened.chatId
            is Opened.Removed -> {
                store?.forget(opened.chatId)
                app?.let { Drafts(it).forget("s:" + opened.chatId) }
                opened.chatId
            }
            is Opened.Ignored -> null
        }
    }

    /**
     * Keep a chat this phone was added to, if the one who sent the welcome is
     * in it. Otherwise anyone could make a chat that lists people who are not there.
     */
    private fun keepJoin(currentEngine: SecureMls, chatId: String, relaySender: String): String? {
        val members = try {
            currentEngine.chat(chatId).members
        } catch (e: MlsProblem) {
            return null
        }
        if (relaySender in members) return chatId
        Log.w(TAG, "a welcome did not come from a member of its chat")
        try {
            currentEngine.forgetChat(chatId)
        } catch (e: MlsProblem) {
            Log.w(TAG, "a forged chat could not be dropped: " + e.javaClass.simpleName)
        }
        return null
    }

    /** Keep a chat message, or show typing. The MLS sender must be who the relay says sent it. */
    private fun keepText(text: Opened.Text, relaySender: String): String? {
        if (text.sender != relaySender) {
            Log.w(TAG, "a secure message's sender did not match")
            return null
        }
        val json = try { JSONObject(String(text.body, Charsets.UTF_8)) } catch (e: Exception) { return null }
        when (json.optString("type")) {
            "typing" -> {
                val typingNow = if (json.optBoolean("on")) listOf(text.sender) else emptyList()
                watch.typing(text.chatId, typingNow)
                return null
            }
            "text" -> {
                val picture = pictureFrom(json)
                val message = StoredMessage(
                    id = json.optString("id").ifEmpty { UUID.randomUUID().toString() },
                    sender = text.sender,
                    body = json.optString(if (picture == null) "body" else "words"),
                    date = json.optLong("sent", System.currentTimeMillis()),
                    mine = false,
                    state = "done",
                    picture = picture,
                )
                val onScreen = front == text.chatId
                store?.add(text.chatId, message, countUnread = !onScreen)
                watch.typing(text.chatId, emptyList())
                return text.chatId
            }
            else -> return null
        }
    }

    /** The picture a message came with, still to be fetched. Null for a message with words only. */
    private fun pictureFrom(json: JSONObject): StoredPicture? {
        val currentStore = store ?: return null
        val described = json.optJSONObject("picture") ?: return null
        val onRelay = PictureOnRelay.fromJson(described)
        val state = if (onRelay == null) "gone" else "waiting"
        return StoredPicture(currentStore.newPictureName(), state, onRelay)
    }

    /**
     * Fetch the pictures of messages that came in. One that can't be fetched
     * now stays for the next round: new messages must not wait behind it.
     */
    private suspend fun fetchPictures() {
        val currentRelay = relay ?: return
        val currentStore = store ?: return
        for ((chatId, message) in currentStore.picturesToFetch()) {
            val stored = message.picture ?: continue
            val onRelay = stored.onRelay ?: continue
            // Not under the gate: a slow download must not hold up a send.
            val sealed = try {
                currentRelay.fetchPicture(onRelay.id)
            } catch (e: IOException) {
                Log.w(TAG, "home went out of reach during a secure picture")
                return
            } catch (e: Exception) {
                Log.w(TAG, "a secure picture was not fetched: " + e.javaClass.simpleName)
                continue
            }
            val opened = sealed?.let { PictureSeal.open(it, onRelay.key, onRelay.hash) }
            val kept = gate.withLock { keepPicture(currentStore, chatId, message, opened) }
            if (kept && sealed != null) tellPictureDone(currentRelay, onRelay.id)
            watch.changed(chatId)
        }
    }

    /** Save a fetched picture, or note that it is gone. False if it could not be saved now. */
    private fun keepPicture(
        currentStore: SecureChats, chatId: String, message: StoredMessage, opened: ByteArray?,
    ): Boolean {
        val stored = message.picture ?: return false
        // Signed out, or the chat was deleted, during the download.
        if (store !== currentStore || !currentStore.has(chatId, message.id)) return false
        try {
            if (opened == null) {
                currentStore.setPicture(stored, "gone", null)
            } else {
                currentStore.writePicture(stored.fileName, opened)
                currentStore.setPicture(stored, "here", null)
            }
            currentStore.save()
            return true
        } catch (e: Exception) {
            Log.w(TAG, "a secure picture was not saved: " + e.javaClass.simpleName)
            return false
        }
    }

    /** Best effort: without it, the relay forgets the picture after a month. */
    private fun tellPictureDone(currentRelay: Relay, id: String) {
        try {
            currentRelay.pictureDone(id)
        } catch (e: Exception) {
            Log.w(TAG, "the relay still has a picture: " + e.javaClass.simpleName)
        }
    }

    /** Seal and send every message still waiting on this phone. */
    private fun sendWaiting() {
        val currentStore = store ?: return
        for ((chatId, message) in currentStore.waitingToSend()) {
            if (sendOne(chatId, message)) {
                currentStore.setState(chatId, message.id, "done")
            } else {
                currentStore.setState(chatId, message.id, "failed")
            }
            currentStore.save()
            watch.changed(chatId)
        }
    }

    /**
     * Send one waiting message. False if it can never go, so it is marked
     * failed and the round goes on to fetch new mail. A problem that may pass
     * is thrown, so the round handles it as before and tries again later.
     */
    private fun sendOne(chatId: String, message: StoredMessage): Boolean {
        try {
            val body = JSONObject()
                .put("type", "text")
                .put("id", message.id)
                .put("body", message.body)
                .put("sent", message.date)
            if (message.picture != null) addPicture(body, chatId, message, message.picture)
            sealAndSend(chatId, body, ephemeral = false)
            if (message.picture != null) store?.setPicture(message.picture, "here", null)
            return true
        } catch (e: IOException) {
            throw e
        } catch (e: RelayRefused) {
            // A lost login, a busy relay or a relay fault may pass: try again later.
            if (e.status == 401 || e.status == 429 || e.status >= 500) throw e
            Log.w(TAG, "the relay refused a message: " + e.status)
            return false
        } catch (e: Exception) {
            Log.w(TAG, "a message could not be sealed: " + e.javaClass.simpleName)
            return false
        }
    }

    /**
     * Leave the message's picture at the relay, and say in [body] where it
     * is. An app from before pictures shows only "body", so that says to update.
     */
    private fun addPicture(body: JSONObject, chatId: String, message: StoredMessage, picture: StoredPicture) {
        val onRelay = picture.onRelay ?: leaveAtRelay(chatId, message.id, picture)
        body.put("picture", onRelay.toJson())
            .put("words", message.body)
            .put("body", Logic.pictureForOldApps(message.body))
    }

    /** Seal the picture and leave it at the relay for the chat's other members. */
    private fun leaveAtRelay(chatId: String, messageId: String, picture: StoredPicture): PictureOnRelay {
        val currentRelay = relay ?: throw SecureError("Sign in to secure chat first.")
        val currentStore = store ?: throw SecureError("Sign in to secure chat first.")
        val bytes = currentStore.readPicture(chatId, messageId) ?: throw SecureError("The picture is gone.")
        val made = PictureSeal.seal(bytes)
        val id = currentRelay.leavePicture(chatId, othersIn(chatId), made.sealed)
        val onRelay = PictureOnRelay(id, made.key, made.hash)
        // Kept, so a message that fails after this does not leave the picture there twice.
        currentStore.setPicture(picture, picture.state, onRelay)
        currentStore.save()
        return onRelay
    }

    /** Seal [body] for a chat's other members and hand it to the relay. */
    private fun sealAndSend(chatId: String, body: JSONObject, ephemeral: Boolean) {
        val currentEngine = engine ?: throw SecureError("Sign in to secure chat first.")
        val currentRelay = relay ?: throw SecureError("Sign in to secure chat first.")
        val recipients = othersIn(chatId)
        if (recipients.isEmpty()) return
        val sealed = currentEngine.seal(chatId, body.toString().toByteArray(Charsets.UTF_8))
        // Saved before it leaves: a sealing key must never be used twice.
        saveEngine()
        currentRelay.sendMessage(chatId, recipients, sealed, ephemeral)
    }

    /** Everyone in a chat but this phone. */
    private fun othersIn(chatId: String): List<String> {
        val currentEngine = engine ?: return emptyList()
        val mine = currentEngine.account()
        val others = ArrayList<String>()
        for (member in currentEngine.chat(chatId).members) {
            if (member != mine) others.add(member)
        }
        return others
    }

    private fun saveEngine() {
        val context = app ?: return
        val currentEngine = engine ?: return
        SealedFile(context, "mls").write(currentEngine.save())
    }

    private fun lastInboxId(): Long {
        val context = app ?: return 0
        return context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getLong("after", 0)
    }

    private fun setLastInboxId(id: Long) {
        val context = app ?: return
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putLong("after", id).apply()
    }

    /** How many unread messages each chat had when it was last looked at. */
    private val told = HashMap<String, Int>()

    /**
     * A notification when a chat has more unread messages than before and is
     * not on the screen. It never has the words of a message in it: a
     * notification can be read on a locked phone and by other apps.
     */
    private fun tellIfNew(chatId: String) {
        val context = app ?: return
        val currentStore = store ?: return
        val unread = currentStore.unread(chatId)
        val before = synchronized(told) { told.put(chatId, unread) }
        val private = isPrivate(chatId)
        when (Logic.secureNotice(before, unread, front == chatId)) {
            Logic.Notice.CANCEL -> Notifier(context).cancelSecure(chatId)
            Logic.Notice.SHOW -> Notifier(context).showSecure(chatId, peopleIn(chatId), private)
            Logic.Notice.NONE -> {}
        }
    }

    /** Private unless this phone can show otherwise: when in doubt, the chat stays hidden. */
    private fun isPrivate(chatId: String): Boolean =
        try { engine?.chat(chatId)?.settings?.private ?: true } catch (e: Exception) { true }

    /**
     * The chats with [words] in any message. Never a private chat: finding
     * one would tell what is in it while it is locked.
     */
    fun chatsWithWords(words: String): List<String> {
        val currentEngine = engine ?: return emptyList()
        val currentStore = store ?: return emptyList()
        if (words.isEmpty()) return emptyList()
        val found = ArrayList<String>()
        for (chatId in currentEngine.chatIds()) {
            if (isPrivate(chatId)) continue
            val messages = currentStore.messages(chatId)
            if (messages.any { it.body.contains(words, ignoreCase = true) }) found.add(chatId)
        }
        return found
    }

    private fun nameOf(account: String): String = store?.nameOf(account) ?: account

    private fun peopleIn(chatId: String): String {
        val others = try { othersIn(chatId) } catch (e: Exception) { emptyList() }
        return others.joinToString(", ") { nameOf(it) }
    }

    /** The list of chats, newest first, for the screens. */
    fun chats(): List<Map<String, Any?>> {
        val currentEngine = engine ?: return emptyList()
        val currentStore = store ?: return emptyList()
        val list = ArrayList<Map<String, Any?>>()
        for (chatId in currentEngine.chatIds()) {
            try {
                val info = currentEngine.chat(chatId)
                val others = othersIn(chatId)
                val messages = currentStore.messages(chatId)
                val last = messages.lastOrNull()
                val private = info.settings.private
                list.add(mapOf(
                    "id" to chatId,
                    "members" to others,
                    "names" to others.map { nameOf(it) },
                    "name" to info.settings.name,
                    "date" to (last?.date ?: 0L),
                    // The chat list is not hidden from screen recorders, so
                    // it never shows words of a private chat.
                    "snippet" to Logic.secureSnippet(private, last?.body ?: "", last?.picture != null),
                    "unread" to currentStore.unread(chatId),
                    "private" to private,
                    // "Ask Kevin" works here: someone turned it on, and the chat is not private.
                    "kevin" to (info.settings.kevinCanHelp && !private),
                    // People whose key is not the one this phone knows them by.
                    "changedKeys" to info.changedKeys,
                ))
            } catch (e: Exception) {
                Log.w(TAG, "a secure chat was not listed: " + e.javaClass.simpleName)
            }
        }
        return list.sortedByDescending { it["date"] as Long }
    }

    /** The person looks at this chat now ([chatId]), or at none (null). */
    fun setFront(chatId: String?) {
        front = chatId
        if (chatId != null) app?.let { Notifier(it).cancelSecure(chatId) }
    }

    /** The messages of a chat, oldest first, for the screen. */
    fun messages(chatId: String): List<Map<String, Any?>> {
        val currentStore = store ?: throw SecureError("Sign in to secure chat first.")
        val list = ArrayList<Map<String, Any?>>()
        for (message in currentStore.messages(chatId)) {
            list.add(mapOf(
                "id" to message.id,
                "sender" to message.sender,
                "senderName" to nameOf(message.sender),
                "body" to message.body,
                "date" to message.date,
                "mine" to message.mine,
                "state" to message.state,
                "unreadable" to false,
                "local" to (message.state != "done"),
                "picture" to message.picture?.state,
            ))
        }
        return list
    }

    /** The picture of a message, or null when it is not on this phone. */
    fun picture(chatId: String, messageId: String): ByteArray? = store?.readPicture(chatId, messageId)

    /**
     * Keep the message on this phone and send it when the relay is in reach.
     * Each of [pictures] is a message of its own, and the last has the words.
     */
    suspend fun send(chatId: String, body: String, pictures: List<ByteArray>) {
        if (body.isBlank() && pictures.isEmpty()) return
        if (pictures.isNotEmpty() && relayTakesPictures == false) {
            throw SecureError("Your home server needs an update before it can pass on pictures.")
        }
        gate.withLock {
            val currentStore = store ?: throw SecureError("Sign in to secure chat first.")
            val messages = ArrayList<StoredMessage>()
            if (pictures.isEmpty()) messages.add(newMessage(body, null))
            for ((index, picture) in pictures.withIndex()) {
                val fileName = currentStore.newPictureName()
                currentStore.writePicture(fileName, picture)
                val words = if (index == pictures.lastIndex) body else ""
                messages.add(newMessage(words, StoredPicture(fileName, "here")))
            }
            // Only now, so a full phone does not send half of the pictures.
            for (message in messages) currentStore.add(chatId, message, countUnread = false)
            currentStore.save()
            // A picture takes a moment to go out: show it as "Sending" until then.
            watch.changed(chatId)
            try {
                sendWaiting()
            } catch (e: IOException) {
                // Not home now: it goes in the next round.
            } catch (e: RelayRefused) {
                // Kept on this phone too. An error here would make the person send it twice.
                Log.w(TAG, "the relay refused for now: " + e.status)
            }
        }
        watch.changed(chatId)
    }

    /** A message of this phone that still has to go out. */
    private fun newMessage(body: String, picture: StoredPicture?) = StoredMessage(
        id = UUID.randomUUID().toString(),
        sender = me() ?: "",
        body = body,
        date = System.currentTimeMillis(),
        mine = true,
        state = "sending",
        picture = picture,
    )

    /** Take back a message that did not go out yet. */
    suspend fun cancel(chatId: String, messageId: String) {
        gate.withLock {
            val currentStore = store ?: return@withLock
            if (!currentStore.cancel(chatId, messageId)) throw SecureError("That message already went out.")
            currentStore.save()
        }
        watch.changed(chatId)
    }

    suspend fun markRead(chatId: String) {
        gate.withLock {
            store?.markRead(chatId)
            store?.save()
        }
        tellIfNew(chatId)
    }

    /** The person marks a chat as unread. That is no news, so no notification. */
    suspend fun markUnread(chatId: String) {
        gate.withLock {
            val currentStore = store ?: return@withLock
            currentStore.markUnread(chatId)
            currentStore.save()
            synchronized(told) { told[chatId] = currentStore.unread(chatId) }
        }
    }

    private fun receiptsOff(): Boolean =
        app?.let { AppSettings(it).get(AppSettings.SECURE_RECEIPTS) == "off" } ?: false

    suspend fun typing(chatId: String, on: Boolean) {
        // Settings: typing dots off, so "I am typing" is never sent.
        if (on && receiptsOff()) return
        try {
            gate.withLock {
                sealAndSend(chatId, JSONObject().put("type", "typing").put("on", on), ephemeral = true)
            }
        } catch (e: Exception) {
            // A typing note that does not go is fine.
        }
    }

    /** The chat left the screen. */
    fun close(chatId: String) {
        if (front == chatId) front = null
    }

    /**
     * A new chat with [accounts]. Kevin starts off; in a [private] chat he
     * stays off for good. Each person's phone must have turned secure chat on.
     */
    suspend fun create(accounts: List<String>, name: String?, private: Boolean): String {
        if (accounts.isEmpty()) throw SecureError("Choose a person first.")
        val chatId = gate.withLock {
            val currentEngine = engine ?: throw SecureError("Sign in to secure chat first.")
            val currentRelay = relay ?: throw SecureError("Sign in to secure chat first.")
            try {
                val keyPackages = ArrayList<ByteArray>()
                for (account in accounts) {
                    val keyPackage = currentRelay.claimKeyPackage(account)
                        ?: throw SecureError(nameOf(account) + " has not turned on secure chat yet.")
                    // The relay must not hand over another person's key package.
                    if (currentEngine.keyPackageAccount(keyPackage) != account) {
                        throw SecureError("That did not work. Try again.")
                    }
                    keyPackages.add(keyPackage)
                }
                val cleanName = name?.let { Logic.cleanChatName(it) }?.ifEmpty { null }
                val settings = ChatSettings(name = cleanName, kevinCanHelp = false, private = private)
                val change = currentEngine.startChat(keyPackages, settings)
                val accepted = sendCommitOrDrop(currentEngine, change.chatId) {
                    currentRelay.sendCommit(
                        change.chatId, change.epoch.toLong(), change.commit, emptyList(), change.welcome, accounts)
                }
                if (!accepted) {
                    currentEngine.changeRefused(change.chatId)
                    throw SecureError("That did not work. Try again.")
                }
                currentEngine.changeAccepted(change.chatId)
                saveEngine()
                change.chatId
            } catch (e: Exception) {
                throw plain(e)
            }
        }
        watch.changed("rooms")
        return chatId
    }

    /**
     * Send a staged chat change. If sending fails with an error, drop the
     * change before passing the error on, so the chat is not stuck with it
     * (and a new chat nobody saw is forgotten). False: someone else was first.
     */
    private fun sendCommitOrDrop(currentEngine: SecureMls, chatId: String, send: () -> Boolean): Boolean {
        try {
            return send()
        } catch (e: Exception) {
            try { currentEngine.changeRefused(chatId) } catch (ignored: Exception) {}
            saveEngine()
            throw e
        }
    }

    /** Turn "Ask Kevin" on or off in a chat, for everyone in it. Never in a private chat. */
    suspend fun setKevin(chatId: String, on: Boolean) {
        if (on && isPrivate(chatId)) throw SecureError("Kevin stays off in a private chat.")
        changeChat(chatId) { settings -> ChatSettings(settings.name, on && !settings.private, settings.private) }
    }

    /**
     * Give a chat a new name, for everyone in it. Null or blank takes the
     * name away, so the chat shows its people. Gives the name as saved.
     */
    suspend fun setName(chatId: String, name: String?): String? {
        val cleanName = name?.let { Logic.cleanChatName(it) }?.ifEmpty { null }
        changeChat(chatId) { settings -> ChatSettings(cleanName, settings.kevinCanHelp, settings.private) }
        return cleanName
    }

    /**
     * Change a chat's settings. If someone else changed the chat first, read
     * their change and try once more.
     */
    private suspend fun changeChat(chatId: String, change: (ChatSettings) -> ChatSettings) {
        for (attempt in 1..2) {
            val accepted = gate.withLock {
                val currentEngine = engine ?: throw SecureError("Sign in to secure chat first.")
                val currentRelay = relay ?: throw SecureError("Sign in to secure chat first.")
                try {
                    val settings = change(currentEngine.chat(chatId).settings)
                    val staged = currentEngine.changeSettings(chatId, settings)
                    val recipients = othersIn(chatId)
                    val sent = sendCommitOrDrop(currentEngine, chatId) {
                        currentRelay.sendCommit(
                            chatId, staged.epoch.toLong(), staged.commit, recipients, null, emptyList())
                    }
                    if (sent) currentEngine.changeAccepted(chatId) else currentEngine.changeRefused(chatId)
                    saveEngine()
                    sent
                } catch (e: Exception) {
                    throw plain(e)
                }
            }
            if (accepted) {
                watch.changed(chatId)
                watch.changed("rooms")
                return
            }
            fetchAndOpen()
        }
        throw SecureError("Someone else changed this chat. Try again.")
    }

    /** The safety number with [account] in a chat: its digits, and the same as a QR code. */
    suspend fun safetyNumber(chatId: String, account: String): Map<String, Any?> {
        val digits = gate.withLock {
            val currentEngine = engine ?: throw SecureError("Sign in to secure chat first.")
            try {
                currentEngine.safetyNumber(chatId, account)
            } catch (e: Exception) {
                throw plain(e)
            }
        }
        return mapOf("digits" to digits, "code" to SafetyCode.rows(digits))
    }

    /**
     * The person compared [comparedNumber] with [account]'s phone: accept the key that gives
     * that number. Refused when the key in the chat has changed since.
     */
    suspend fun trustKey(chatId: String, account: String, comparedNumber: String) {
        gate.withLock {
            val currentEngine = engine ?: throw SecureError("Sign in to secure chat first.")
            try {
                currentEngine.trustKey(chatId, account, comparedNumber)
                saveEngine()
            } catch (e: Exception) {
                throw plain(e)
            }
        }
        watch.changed(chatId)
        watch.changed("rooms")
    }

    /** The server's accounts with secure chat on, whose name has [term] in it. */
    suspend fun people(term: String): List<Map<String, Any?>> {
        val currentRelay = relay ?: throw SecureError("Sign in to secure chat first.")
        val found = try { currentRelay.people(term) } catch (e: Exception) { throw plain(e) }
        val people = ArrayList<Map<String, Any?>>()
        for ((account, name) in found) {
            store?.rememberName(account, name)
            people.add(mapOf("id" to account, "name" to name))
        }
        store?.save()
        return people
    }

    /**
     * The server's agents that this person may chat with, and how each is doing.
     * The people search leaves them out, so their names are kept here.
     */
    fun agents(): List<Map<String, Any?>> {
        val currentRelay = relay ?: throw SecureError("Sign in to secure chat first.")
        val agents = try { currentRelay.agents() } catch (e: Exception) { throw plain(e) }
        val currentStore = store
        val shown = mutableListOf<Map<String, Any?>>()
        for (agent in agents) {
            if (currentStore != null && currentStore.nameOf(agent.account) != agent.name) {
                currentStore.rememberName(agent.account, agent.name)
                currentStore.save()
            }
            shown.add(mapOf("account" to agent.account, "status" to agent.status))
        }
        return shown
    }

    /** Take a chat and its messages off this phone. The others keep theirs. */
    suspend fun forget(chatId: String) {
        gate.withLock {
            val currentEngine = engine ?: throw SecureError("Sign in to secure chat first.")
            try {
                currentEngine.forgetChat(chatId)
            } catch (e: Exception) {
                throw plain(e)
            }
            saveEngine()
            store?.forget(chatId)
            store?.save()
        }
        app?.let {
            Drafts(it).forget("s:$chatId")
            Notifier(it).cancelSecure(chatId)
            Pins(it).setPinned(Logic.secureKey(chatId), false)
            ChatColors(it).set(Logic.secureKey(chatId), null)
            Snoozes(it).set(Logic.secureKey(chatId), null)
        }
        synchronized(told) { told.remove(chatId) }
        watch.changed("rooms")
    }

    private fun plain(e: Throwable): SecureError = when {
        e is SecureError -> e
        e is RelayRefused && e.status == 401 -> SecureError("Sign in to Kevin again, then try again.")
        e is IOException -> SecureError("The home server is not in reach.")
        else -> SecureError("That did not work. Try again.")
    }

    private const val TAG = "KevinTexts"
    private const val PREFS = "kevintexts-secure"
    private const val RETRY_MS = 15_000L
    private const val LONG_POLL_SECONDS = 45
    private const val KEY_PACKAGES_LOW = 5
    private const val KEY_PACKAGES_BATCH = 20
    private const val RENEW_BEFORE_SECONDS = 10L * 24 * 3600
}
