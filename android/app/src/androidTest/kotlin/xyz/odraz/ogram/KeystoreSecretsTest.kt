package xyz.odraz.ogram

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class KeystoreSecretsTest {
    private lateinit var context: Context
    private lateinit var secrets: KeystoreSecrets

    @Before
    fun setUp() {
        context = ApplicationProvider.getApplicationContext()
        context.getSharedPreferences(KeystoreSecrets.FILE, Context.MODE_PRIVATE).edit().clear().commit()
        secrets = KeystoreSecrets(context)
    }

    @Test
    fun putGetDelete() {
        secrets.put("server", "password", "s3cret-value".toByteArray())
        secrets.put("server", "username", "alice".toByteArray())
        secrets.put("archive", "password", "other".toByteArray())
        assertArrayEquals("s3cret-value".toByteArray(), secrets.get("server", "password"))
        assertNull(secrets.get("server", "missing"))
        secrets.delete("server")
        assertNull(secrets.get("server", "password"))
        assertNull(secrets.get("server", "username"))
        assertNotNull("another account's secret was deleted", secrets.get("archive", "password"))
    }

    @Test
    fun notReadableInThePreferencesFile() {
        secrets.put("server", "password", "s3cret-value".toByteArray())
        val file = java.io.File(context.dataDir, "shared_prefs/${KeystoreSecrets.FILE}.xml").readText()
        assertFalse("the value is in plain text", file.contains("s3cret-value"))
    }
}
