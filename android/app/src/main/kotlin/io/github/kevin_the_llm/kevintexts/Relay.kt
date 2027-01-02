package io.github.kevin_the_llm.kevintexts

import android.content.Context
import android.util.Base64
import java.net.URL
import javax.net.ssl.HttpsURLConnection
import javax.net.ssl.SSLSocketFactory
import org.json.JSONArray
import org.json.JSONObject

/** The relay said no. [status] is its HTTP answer. */
class RelayRefused(val status: Int, message: String) : Exception(message)

/** [takesPictures]: false for a relay from before pictures in secure chats. */
class RelayMe(val keyPackagesLeft: Int, val tokenEndsAt: Long, val takesPictures: Boolean)

/** One of the server's own agents. [status] is "gpu", "cpu" or "off". */
class RelayAgent(val account: String, val name: String, val status: String)

/** One sealed message waiting at the relay for this phone. */
class RelayMessage(val id: Long, val sender: String, val chatId: String, val kind: String, val body: ByteArray)

/**
 * The secure chat relay (secure-relay/ in this repo). It only ever sees
 * sealed MLS messages. With server CAs (ServerCa) the connection trusts
 * those and nothing else; without any, the phone's public CAs.
 */
class Relay(context: Context, private val server: String, private val token: String?) {
    private val sockets: SSLSocketFactory? = ServerCa.sockets(context)

    /** Swap a Kevin login for this phone's relay token. Gives (token, account). */
    fun signIn(kevinToken: String): Pair<String, String> {
        val answer = call("POST", "/api/devices", JSONObject(), bearer = kevinToken)
        return Pair(answer.getString("token"), answer.getString("account"))
    }

    fun signOut() {
        call("POST", "/api/devices/sign-out", JSONObject())
    }

    /**
     * How many of this phone's key packages still wait at the relay, and when
     * this phone's relay token ends (Unix seconds).
     */
    fun me(): RelayMe {
        val answer = call("GET", "/api/me", null)
        return RelayMe(
            keyPackagesLeft = answer.getInt("key_packages"),
            tokenEndsAt = answer.optLong("expires_at", 0L),
            takesPictures = answer.optBoolean("takes_pictures", false),
        )
    }

    /** The server's agents that this person may chat with. */
    fun agents(): List<RelayAgent> {
        val answer = call("GET", "/api/me", null)
        val listed = answer.optJSONArray("agents")
        if (listed == null) {
            // A server from before the security agent names only its builder.
            val builder = answer.optJSONObject("builder") ?: return emptyList()
            return listOf(agentFrom(builder))
        }
        val agents = mutableListOf<RelayAgent>()
        for (index in 0 until listed.length()) {
            agents.add(agentFrom(listed.getJSONObject(index)))
        }
        return agents
    }

    private fun agentFrom(answer: JSONObject) = RelayAgent(
        account = answer.getString("account"),
        name = answer.getString("name"),
        status = answer.optString("status", "off"),
    )

    fun uploadKeyPackages(packages: List<ByteArray>) {
        val list = JSONArray()
        for (keyPackage in packages) list.put(encode(keyPackage))
        call("POST", "/api/key-packages", JSONObject().put("packages", list))
    }

    /** One key package of [account], or null if their phone has none waiting. */
    fun claimKeyPackage(account: String): ByteArray? = try {
        val answer = call("POST", "/api/key-packages/claim", JSONObject().put("account", account))
        decode(answer.getString("package"))
    } catch (e: RelayRefused) {
        if (e.status != 404) throw e
        null
    }

    /** People who use secure chat, as (account, name). */
    fun people(term: String): List<Pair<String, String>> {
        val query = java.net.URLEncoder.encode(term, "UTF-8")
        val list = call("GET", "/api/people?term=$query", null).getJSONArray("people")
        val people = ArrayList<Pair<String, String>>()
        for (index in 0 until list.length()) {
            val person = list.getJSONObject(index)
            people.add(Pair(person.getString("account"), person.getString("name")))
        }
        return people
    }

    fun sendMessage(chatId: String, recipients: List<String>, sealed: ByteArray, ephemeral: Boolean) {
        val body = JSONObject()
            .put("kind", "message")
            .put("group", chatId)
            .put("to", JSONArray(recipients))
            .put("body", encode(sealed))
            .put("ephemeral", ephemeral)
        call("POST", "/api/messages", body)
    }

    /** Send a chat change. False when someone else changed the chat first. */
    fun sendCommit(
        chatId: String,
        epoch: Long,
        commit: ByteArray,
        recipients: List<String>,
        welcome: ByteArray?,
        welcomeRecipients: List<String>,
    ): Boolean {
        val body = JSONObject()
            .put("kind", "commit")
            .put("group", chatId)
            .put("epoch", epoch)
            .put("body", encode(commit))
            .put("to", JSONArray(recipients))
        if (welcome != null) {
            body.put("welcome", encode(welcome)).put("welcome_to", JSONArray(welcomeRecipients))
        }
        return try {
            call("POST", "/api/messages", body)
            true
        } catch (e: RelayRefused) {
            if (e.status != 409) throw e
            false
        }
    }

    /** Messages newer than [after]. With none, the relay waits up to [waitSeconds]. */
    fun fetch(after: Long, waitSeconds: Int): List<RelayMessage> {
        val list = call("GET", "/api/messages?after=$after&wait=$waitSeconds", null).getJSONArray("messages")
        val messages = ArrayList<RelayMessage>()
        for (index in 0 until list.length()) {
            val item = list.getJSONObject(index)
            messages.add(RelayMessage(
                id = item.getLong("id"),
                sender = item.getString("sender"),
                chatId = item.getString("group"),
                kind = item.getString("kind"),
                body = decode(item.getString("body")),
            ))
        }
        return messages
    }

    /** This phone has saved everything up to [upTo]: the relay can forget it. */
    fun done(upTo: Long) {
        call("POST", "/api/messages/done", JSONObject().put("up_to", upTo))
    }

    /** Leave a sealed picture for [recipients]. Gives the relay's id for it. */
    fun leavePicture(chatId: String, recipients: List<String>, sealed: ByteArray): String {
        val body = JSONObject()
            .put("group", chatId)
            .put("to", JSONArray(recipients))
            .put("body", encode(sealed))
        return call("POST", "/api/files", body).getString("id")
    }

    /** A sealed picture that was left for this phone. Null: the relay no longer has it. */
    fun fetchPicture(id: String): ByteArray? = try {
        val cleanId = java.net.URLEncoder.encode(id, "UTF-8")
        decode(call("GET", "/api/files/$cleanId", null).getString("body"))
    } catch (e: RelayRefused) {
        if (e.status != 404) throw e
        null
    }

    /** This phone has saved the picture: the relay can forget it. */
    fun pictureDone(id: String) {
        call("POST", "/api/files/done", JSONObject().put("id", id))
    }

    /** One request. Throws IOException when home is not in reach, RelayRefused for a "no". */
    private fun call(method: String, path: String, body: JSONObject?, bearer: String? = token): JSONObject {
        val connection = URL(server + path).openConnection() as HttpsURLConnection
        try {
            if (sockets != null) {
                connection.sslSocketFactory = sockets
            }
            connection.requestMethod = method
            connection.connectTimeout = CONNECT_TIMEOUT_MS
            // A long poll waits up to 50 seconds at the relay.
            connection.readTimeout = READ_TIMEOUT_MS
            connection.setRequestProperty("Accept", "application/json")
            connection.setRequestProperty("User-Agent", "KevinTexts")
            if (bearer != null) connection.setRequestProperty("Authorization", "Bearer $bearer")
            if (body != null) {
                connection.doOutput = true
                connection.setRequestProperty("Content-Type", "application/json")
                connection.outputStream.use { it.write(body.toString().toByteArray(Charsets.UTF_8)) }
            }
            val status = connection.responseCode
            val stream = if (status < 400) connection.inputStream else connection.errorStream
            val text = stream?.use { String(it.readBytes(), Charsets.UTF_8) } ?: "{}"
            val answer = try { JSONObject(text) } catch (e: Exception) { JSONObject() }
            if (status >= 400) throw RelayRefused(status, answer.optString("error", "refused"))
            return answer
        } finally {
            connection.disconnect()
        }
    }

    companion object {
        private const val CONNECT_TIMEOUT_MS = 6_000
        private const val READ_TIMEOUT_MS = 70_000

        private fun encode(bytes: ByteArray): String = Base64.encodeToString(bytes, Base64.NO_WRAP)

        private fun decode(text: String): ByteArray = Base64.decode(text, Base64.DEFAULT)
    }
}
