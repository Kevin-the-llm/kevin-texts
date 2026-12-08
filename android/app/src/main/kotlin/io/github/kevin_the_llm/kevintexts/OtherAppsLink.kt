// A link to a file that another app gave this app: a share, or the answer
// of a picture picker. That app can name any link, also one to this app's
// own files, texts or contacts, which it can't read itself.
package io.github.kevin_the_llm.kevintexts

import android.content.Context
import android.content.pm.PackageManager
import android.content.pm.ProviderInfo
import android.net.Uri

class OtherAppsLink(private val context: Context) {
    /** See Logic.mayReadShared. A link whose provider can't be found is refused. */
    fun mayRead(uri: Uri): Boolean {
        val authority = uri.authority ?: return false
        val provider = try {
            context.packageManager.resolveContentProvider(authority, 0)
        } catch (e: RuntimeException) {
            null
        } ?: return false
        return Logic.mayReadShared(
            uri.scheme, provider.packageName, context.packageName, holds(provider))
    }

    /** True if this app holds a permission that opens [provider] for reading. */
    private fun holds(provider: ProviderInfo): Boolean {
        val needed = listOfNotNull(provider.readPermission, provider.writePermission)
        for (permission in needed) {
            if (context.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED) return true
        }
        val paths = provider.pathPermissions ?: return false
        for (path in paths) {
            val pathRead = path.readPermission ?: continue
            if (context.checkSelfPermission(pathRead) == PackageManager.PERMISSION_GRANTED) return true
        }
        return false
    }
}
