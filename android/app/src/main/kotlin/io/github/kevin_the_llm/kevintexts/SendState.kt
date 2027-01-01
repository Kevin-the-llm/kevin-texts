// What decides if a text can go out, for finding bugs and the send
// history. No numbers, words, names or places.
package io.github.kevin_the_llm.kevintexts

import android.Manifest
import android.app.AppOpsManager
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.Process
import android.provider.Settings
import android.telephony.SmsManager
import android.telephony.TelephonyManager

object SendState {
    /**
     * What decides if a text can go out. Each line is asked on its own, so
     * one the phone refuses does not hide the others. [sub]: the SIM to ask
     * about (-1: no SIM is chosen for texts).
     */
    fun now(app: Context, sub: Int = SmsManager.getDefaultSmsSubscriptionId()): Map<String, Any?> = mapOf(
        "airplane" to safe {
            Settings.Global.getInt(app.contentResolver, Settings.Global.AIRPLANE_MODE_ON, 0) != 0
        },
        "granted" to safe {
            app.checkSelfPermission(Manifest.permission.SEND_SMS) == PackageManager.PERMISSION_GRANTED
        },
        // Android can refuse a text here with no error (0: allowed).
        "op" to safe { sendOp(app) },
        "sub" to sub,
        "sim" to safe { phone(app, sub)?.simState },
        // 0: in service, 1: no service, 2: emergency calls only, 3: radio off.
        "service" to safe { service(app, sub) },
    )

    @Suppress("DEPRECATION")
    private fun sendOp(app: Context): Int? {
        val ops = app.getSystemService(AppOpsManager::class.java) ?: return null
        return if (Build.VERSION.SDK_INT >= 29) {
            ops.unsafeCheckOpNoThrow(AppOpsManager.OPSTR_SEND_SMS, Process.myUid(), app.packageName)
        } else {
            ops.checkOpNoThrow(AppOpsManager.OPSTR_SEND_SMS, Process.myUid(), app.packageName)
        }
    }

    /** The phone part for the SIM [sub]. */
    private fun phone(app: Context, sub: Int): TelephonyManager? {
        val phone = app.getSystemService(TelephonyManager::class.java) ?: return null
        return if (sub >= 0) phone.createForSubscriptionId(sub) else phone
    }

    /** The signal only. Android is asked to leave out where the phone is. */
    private fun service(app: Context, sub: Int): Int? = if (Build.VERSION.SDK_INT >= 33) {
        phone(app, sub)?.getServiceState(TelephonyManager.INCLUDE_LOCATION_DATA_NONE)?.state
    } else {
        phone(app, sub)?.serviceState?.state
    }

    fun appVersion(app: Context): String? = try {
        app.packageManager.getPackageInfo(app.packageName, 0).versionName
    } catch (e: Exception) {
        null
    }

    /** A part that fails gives its error's name, not a stopped report. */
    fun safe(job: () -> Any?): Any? = try {
        job()
    } catch (e: Exception) {
        mapOf("error" to e.javaClass.simpleName)
    }
}
