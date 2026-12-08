package io.github.kevin_the_llm.kevintexts

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.util.Log
import androidx.core.app.NotificationCompat

/**
 * Keeps secure chat connected while the app is closed, so a new message
 * shows as a notification. The phone holds one connection to the home server
 * open. There is no Google push: the server stays private and never talks to
 * Google.
 *
 * Android asks for a notification that stays while this runs. It is quiet
 * and says only that secure chat is on.
 */
class SecureService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(NotificationChannel(
                CHANNEL, "Secure chat is on", NotificationManager.IMPORTANCE_MIN))
        }
        val open = PendingIntent.getActivity(this, 2,
            Intent(this, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val n: Notification = NotificationCompat.Builder(this, CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_text)
            .setContentTitle("Secure chat is on")
            .setContentText("Kevin Texts waits for secure messages from home.")
            .setPriority(NotificationCompat.PRIORITY_MIN)
            .setOngoing(true)
            .setShowWhen(false)
            .setContentIntent(open)
            .build()
        try {
            if (Build.VERSION.SDK_INT >= 34) {
                startForeground(ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_REMOTE_MESSAGING)
            } else {
                startForeground(ID, n)
            }
        } catch (e: RuntimeException) {
            // The phone did not allow it now (for example, started from the
            // background on a strict phone). Secure chat still works while
            // the app is open.
            Log.w("KevinTexts", "secure chat can't stay on: " + e.javaClass.simpleName)
            stopSelf()
            return START_NOT_STICKY
        }
        Secure.start(applicationContext)
        return START_STICKY
    }

    companion object {
        private const val CHANNEL = "secure-on"
        private const val ID = 7001

        /** Start it if secure chat is signed in on this phone; else do nothing. */
        fun startIfSignedIn(context: Context) {
            val app = context.applicationContext
            if (Vault(app).read() == null) return
            try {
                val intent = Intent(app, SecureService::class.java)
                if (Build.VERSION.SDK_INT >= 26) app.startForegroundService(intent)
                else app.startService(intent)
            } catch (e: RuntimeException) {
                Log.w("KevinTexts", "secure chat service not started: " + e.javaClass.simpleName)
            }
        }

        fun stop(context: Context) {
            context.applicationContext.stopService(
                Intent(context.applicationContext, SecureService::class.java))
        }
    }
}

/** The phone has started: connect secure chat again, if it is signed in. */
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == Intent.ACTION_BOOT_COMPLETED) SecureService.startIfSignedIn(context)
    }
}
