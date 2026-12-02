package xyz.odraz.ogram

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import xyz.odraz.ogram.core.mobile.SecretStore

/**
 * The core's secret store on Android: each value is encrypted with an AES-GCM key
 * that never leaves the Android Keystore, and kept in the app's private
 * preferences file "ogram_secrets" (the app is excluded from backups). The
 * preference name is the account and key, which is also the cipher's associated
 * data, so a value cannot be moved to another name.
 */
class KeystoreSecrets(context: Context) : SecretStore {
    private val prefs = context.getSharedPreferences(FILE, Context.MODE_PRIVATE)

    private fun name(account: String, key: String) = account + SEP + key

    private fun secretKey(): SecretKey {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (ks.getKey(ALIAS, null) as? SecretKey)?.let { return it }
        val gen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        gen.init(
            KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build(),
        )
        return gen.generateKey()
    }

    @Synchronized
    override fun put(account: String, key: String, value: ByteArray) {
        val n = name(account, key)
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, secretKey())
        cipher.updateAAD(n.toByteArray())
        val sealed = cipher.iv + cipher.doFinal(value)
        if (!prefs.edit().putString(n, Base64.encodeToString(sealed, Base64.NO_WRAP)).commit()) {
            throw IllegalStateException("secrets: could not save")
        }
    }

    /** A missing secret is null, as the core expects. */
    @Synchronized
    override fun get(account: String, key: String): ByteArray? {
        val n = name(account, key)
        val stored = prefs.getString(n, null) ?: return null
        val sealed = Base64.decode(stored, Base64.NO_WRAP)
        if (sealed.size <= IV_BYTES) return null
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.DECRYPT_MODE, secretKey(), GCMParameterSpec(128, sealed, 0, IV_BYTES))
        cipher.updateAAD(n.toByteArray())
        return cipher.doFinal(sealed, IV_BYTES, sealed.size - IV_BYTES)
    }

    @Synchronized
    override fun delete(account: String) {
        val prefix = account + SEP
        val edit = prefs.edit()
        prefs.all.keys.filter { it.startsWith(prefix) }.forEach { edit.remove(it) }
        if (!edit.commit()) throw IllegalStateException("secrets: could not delete")
    }

    companion object {
        const val FILE = "ogram_secrets"
        private const val ALIAS = "ogram-secrets"
        private const val TRANSFORMATION = "AES/GCM/NoPadding"
        private const val IV_BYTES = 12
        private const val SEP = "\u0000"
    }
}
