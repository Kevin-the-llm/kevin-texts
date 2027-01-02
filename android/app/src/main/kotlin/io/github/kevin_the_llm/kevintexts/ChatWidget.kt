// The chat widget: one square on the home screen for one chat. A tap opens
// that chat. It shows the chat's name and its round letter, and no text
// of any message.
package io.github.kevin_the_llm.kevintexts

import android.app.Activity
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.TypedValue
import android.view.Gravity
import android.view.ViewGroup
import android.widget.ArrayAdapter
import android.widget.LinearLayout
import android.widget.ListView
import android.widget.RemoteViews
import android.widget.TextView

/** Chats the person pinned, and which chat each widget opens. */
class Pins(context: Context) {
    private val prefs = context.getSharedPreferences("kevintexts", Context.MODE_PRIVATE)

    /**
     * The pinned chats' keys, in the order the person put them. The keys are
     * the archive's: "t:<thread id>" for a text chat, "s:<room id>" for a
     * secure chat.
     */
    fun order(): List<String> = synchronized(lock) {
        Logic.pinOrder(prefs.getString(ORDER, null), prefs.getStringSet(PINNED, null))
    }

    fun setPinned(key: String, on: Boolean) = synchronized(lock) {
        if (Logic.pinKey(key) == key) save(Logic.pinChange(order(), key, on))
    }

    /** Unpin every secure chat: they are gone from this phone. */
    fun dropSecure() = synchronized(lock) {
        save(order().filter { Logic.archivedThread(it) != null })
    }

    /** Put the pins in the order of [wanted] (keys, top first). */
    fun setOrder(wanted: List<String>) = synchronized(lock) {
        save(Logic.reorderPins(order(), wanted))
    }

    private fun save(order: List<String>) {
        prefs.edit().putString(ORDER, order.joinToString(",")).remove(PINNED).apply()
    }

    /**
     * [numbers]: the chat's phone numbers. The phone gives a chat a new id
     * when the chat is deleted and starts again, so the id alone would leave
     * the widget pointing at nothing for good. With the numbers, a tap finds
     * (or starts) the chat with the same people.
     */
    data class WidgetChat(
        val threadId: Long, val title: String, val seed: String,
        val numbers: List<String> = emptyList(),
    )

    fun widget(id: Int): WidgetChat? {
        val thread = prefs.getLong("widget_${id}_thread", -1)
        if (thread < 0) return null
        return WidgetChat(thread, prefs.getString("widget_${id}_title", "") ?: "",
            prefs.getString("widget_${id}_seed", "") ?: "",
            (prefs.getString("widget_${id}_numbers", "") ?: "").split('\n').filter { it.isNotBlank() })
    }

    fun setWidget(id: Int, chat: WidgetChat?) {
        prefs.edit().apply {
            if (chat == null) {
                remove("widget_${id}_thread"); remove("widget_${id}_title"); remove("widget_${id}_seed")
                remove("widget_${id}_numbers")
            } else {
                putLong("widget_${id}_thread", chat.threadId)
                putString("widget_${id}_title", chat.title)
                putString("widget_${id}_seed", chat.seed)
                putString("widget_${id}_numbers", chat.numbers.joinToString("\n"))
            }
        }.apply()
    }

    companion object {
        private const val PINNED = "pinned_threads"
        private const val ORDER = "pin_order"
        private val lock = Any()
    }
}

class ChatWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        for (id in ids) show(context, manager, id)
    }

    override fun onDeleted(context: Context, ids: IntArray) {
        val pins = Pins(context)
        for (id in ids) pins.setWidget(id, null)
    }

    companion object {
        fun show(context: Context, manager: AppWidgetManager, id: Int) {
            val chat = Pins(context).widget(id)
            val views = RemoteViews(context.packageName, R.layout.chat_widget)
            val open = Intent(context, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            if (chat != null) {
                // The same intent a notification uses to open its chat.
                open.setAction(Notifier.OPEN_THREAD)
                    .setData(Uri.parse("kevintexts://thread/${chat.threadId}"))
                    .putExtra(Notifier.THREAD, chat.threadId)
                    .putExtra(Notifier.NUMBERS, chat.numbers.toTypedArray())
                views.setTextViewText(R.id.chat_widget_name, chat.title)
                views.setImageViewBitmap(R.id.chat_widget_face, Faces.round(context, chat.title,
                    chat.seed, ChatColors(context).fillOf(chat.threadId)))
                views.setContentDescription(R.id.chat_widget_root, "Open the chat with " + chat.title)
            } else {
                views.setTextViewText(R.id.chat_widget_name, "Kevin Texts")
            }
            views.setOnClickPendingIntent(R.id.chat_widget_root,
                PendingIntent.getActivity(context, id, open,
                    PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT))
            manager.updateAppWidget(id, views)
        }

        /** A chat got another name or color: show it on that chat's widgets. */
        fun rename(context: Context, threadId: Long, title: String) {
            val manager = AppWidgetManager.getInstance(context) ?: return
            val pins = Pins(context)
            val ids = manager.getAppWidgetIds(ComponentName(context, ChatWidget::class.java))
            for (id in ids) {
                val chat = pins.widget(id) ?: continue
                if (chat.threadId != threadId) continue
                pins.setWidget(id, chat.copy(title = title))
                show(context, manager, id)
            }
        }
    }
}

/** The phone opens this when the person adds the widget: choose the chat. */
class ChatWidgetChoose : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val id = intent.getIntExtra(AppWidgetManager.EXTRA_APPWIDGET_ID,
            AppWidgetManager.INVALID_APPWIDGET_ID)
        val answer = Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id)
        // If the person goes back, the phone adds no widget.
        setResult(RESULT_CANCELED, answer)
        if (id == AppWidgetManager.INVALID_APPWIDGET_ID) {
            finish()
            return
        }
        title = "Which chat?"
        val pad = TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, 20f,
            resources.displayMetrics).toInt()
        val note = TextView(this).apply {
            text = "Looking for your chats"
            textSize = 16f
            setPadding(pad, pad, pad, pad)
        }
        val list = ListView(this)
        setContentView(LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            fitsSystemWindows = true
            addView(note, ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
            addView(list, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f))
        })
        val app = applicationContext
        val main = Handler(Looper.getMainLooper())
        Work.thread.execute {
            val chats = try {
                TextStore(app).threads().mapNotNull { t ->
                    val thread = (t["id"] as? Long) ?: return@mapNotNull null
                    val names = (t["names"] as? List<*>)?.filterIsInstance<String>() ?: emptyList()
                    val numbers = (t["addresses"] as? List<*>)?.filterIsInstance<String>() ?: emptyList()
                    Pins.WidgetChat(thread,
                        Logic.chatTitle(t["groupName"] as? String, names).ifEmpty { "No number" },
                        numbers.firstOrNull() ?: "", numbers)
                }
            } catch (e: Exception) {
                null
            }
            main.post {
                if (isFinishing || isDestroyed) return@post
                if (chats.isNullOrEmpty()) {
                    note.text = if (chats == null)
                        "Open Kevin Texts first and make it your texting app."
                    else "There are no chats yet."
                    note.gravity = Gravity.CENTER
                    return@post
                }
                note.text = "Choose the chat that this square opens."
                list.adapter = ArrayAdapter(this, android.R.layout.simple_list_item_1,
                    chats.map { it.title })
                list.setOnItemClickListener { _, _, at, _ ->
                    Pins(app).setWidget(id, chats[at])
                    ChatWidget.show(app, AppWidgetManager.getInstance(app), id)
                    setResult(RESULT_OK, answer)
                    finish()
                }
            }
        }
    }
}
