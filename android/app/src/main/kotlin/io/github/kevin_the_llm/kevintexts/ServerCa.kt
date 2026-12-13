package io.github.kevin_the_llm.kevintexts

import android.content.Context
import java.io.ByteArrayInputStream
import java.io.IOException
import java.security.KeyStore
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate
import java.util.Base64
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLSocketFactory
import javax.net.ssl.TrustManagerFactory

/**
 * The CAs of the person's own server, for Kevin's connection and the relay.
 * A CA bundled in the build (assets/server_ca.crt) wins. Else, when the
 * person turned it on, the CA certificates they installed on the phone.
 * Else none, and the public CAs are trusted.
 */
object ServerCa {
    private const val BUNDLED = "flutter_assets/assets/server_ca.crt"
    private const val PREFS = "server_ca"
    private const val USE_PHONE_CAS = "use_phone_cas"

    /** Android lists the certificates a person installed with this prefix. */
    private const val USER_ALIAS = "user:"

    fun bundled(context: Context): X509Certificate? {
        val bytes = try {
            context.assets.open(BUNDLED).use { it.readBytes() }
        } catch (missing: IOException) {
            return null
        }
        return parse(bytes)
    }

    fun usesPhoneCas(context: Context): Boolean =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getBoolean(USE_PHONE_CAS, false)

    fun setUsesPhoneCas(context: Context, on: Boolean) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putBoolean(USE_PHONE_CAS, on).apply()
    }

    /** The CA certificates the person installed in Android's settings. */
    fun phoneCas(): List<X509Certificate> {
        val store = KeyStore.getInstance("AndroidCAStore")
        store.load(null)
        val installed = ArrayList<X509Certificate>()
        for (alias in store.aliases()) {
            if (!alias.startsWith(USER_ALIAS)) continue
            val certificate = store.getCertificate(alias)
            if (certificate is X509Certificate) installed.add(certificate)
        }
        return installed
    }

    /** The CAs to trust, or an empty list for the public CAs. */
    fun trusted(context: Context): List<X509Certificate> {
        val bundled = bundled(context)
        if (bundled != null) return listOf(bundled)
        if (usesPhoneCas(context)) return phoneCas()
        return emptyList()
    }

    /** TLS that trusts only the server's CAs, or null for the public CAs. */
    fun sockets(context: Context): SSLSocketFactory? {
        val certificates = trusted(context)
        if (certificates.isEmpty()) return null
        val store = KeyStore.getInstance(KeyStore.getDefaultType())
        store.load(null)
        for ((index, certificate) in certificates.withIndex()) {
            store.setCertificateEntry("server-$index", certificate)
        }
        val trustManagers = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm())
        trustManagers.init(store)
        val tls = SSLContext.getInstance("TLS")
        tls.init(null, trustManagers.trustManagers, null)
        return tls.socketFactory
    }

    /** One X.509 certificate, PEM or DER. */
    fun parse(bytes: ByteArray): X509Certificate {
        val factory = CertificateFactory.getInstance("X.509")
        return factory.generateCertificate(ByteArrayInputStream(bytes)) as X509Certificate
    }

    /** The certificate as PEM text, the form Dart's SecurityContext reads. */
    fun toPem(certificate: X509Certificate): String {
        val body = Base64.getEncoder().encodeToString(certificate.encoded)
        val lines = StringBuilder("-----BEGIN CERTIFICATE-----\n")
        for (start in body.indices step 64) {
            lines.append(body, start, minOf(start + 64, body.length)).append('\n')
        }
        return lines.append("-----END CERTIFICATE-----\n").toString()
    }
}
