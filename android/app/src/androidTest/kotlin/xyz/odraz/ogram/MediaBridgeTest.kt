package xyz.odraz.ogram

import android.Manifest
import android.content.ContentValues
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Color
import android.os.Build
import android.provider.MediaStore
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.rule.GrantPermissionRule
import io.flutter.plugin.common.BinaryMessenger
import java.io.File
import java.nio.ByteBuffer
import org.json.JSONArray
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class MediaBridgeTest {
    @get:Rule
    val permissions: GrantPermissionRule = if (Build.VERSION.SDK_INT >= 33) {
        GrantPermissionRule.grant(Manifest.permission.READ_MEDIA_IMAGES, Manifest.permission.READ_MEDIA_VIDEO)
    } else {
        GrantPermissionRule.grant(Manifest.permission.READ_EXTERNAL_STORAGE)
    }

    private object NoMessenger : BinaryMessenger {
        override fun send(channel: String, message: ByteBuffer?) {}
        override fun send(channel: String, message: ByteBuffer?, callback: BinaryMessenger.BinaryReply?) {}
        override fun setMessageHandler(channel: String, handler: BinaryMessenger.BinaryMessageHandler?) {}
    }

    private lateinit var context: Context
    private lateinit var bridge: MediaBridge
    private var inserted: android.net.Uri? = null

    @Before
    fun setUp() {
        context = ApplicationProvider.getApplicationContext()
        bridge = MediaBridge(context, NoMessenger)
        val values = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, "ogram-test-${System.nanoTime()}.jpg")
            put(MediaStore.Images.Media.MIME_TYPE, "image/jpeg")
            put(MediaStore.Images.Media.RELATIVE_PATH, "Pictures/ogramtest")
            put(MediaStore.Images.Media.IS_PENDING, 1)
        }
        val uri = context.contentResolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)!!
        context.contentResolver.openOutputStream(uri)!!.use { out ->
            Bitmap.createBitmap(64, 48, Bitmap.Config.ARGB_8888).apply { eraseColor(Color.MAGENTA) }
                .compress(Bitmap.CompressFormat.JPEG, 90, out)
        }
        // As a camera app does: done writing, MediaStore records the size.
        context.contentResolver.update(uri, ContentValues().apply { put(MediaStore.Images.Media.IS_PENDING, 0) }, null, null)
        inserted = uri
    }

    @After
    fun tearDown() {
        inserted?.let { context.contentResolver.delete(it, null, null) }
        bridge.close()
    }

    @Test
    fun listsThumbnailsAndExports() {
        assertEquals("granted", bridge.access())
        val id = inserted!!.lastPathSegment!!
        val all = JSONArray(bridge.assets())
        val mine = (0 until all.length()).map { all.getJSONObject(it) }.first { it.getString("id") == id }
        assertTrue("size", mine.getLong("size") > 0)
        assertEquals("ogramtest", mine.getString("folder"))
        assertEquals("image", mine.getString("kind"))
        assertTrue("taken is RFC 3339 UTC: " + mine.getString("taken"), mine.getString("taken").matches(Regex("\\d{4}-\\d\\d-\\d\\dT\\d\\d:\\d\\d:\\d\\dZ")))
        val folders = JSONArray(bridge.folders())
        assertTrue((0 until folders.length()).any { folders.getJSONObject(it).getString("name") == "ogramtest" })
        assertNotNull("thumbnail", bridge.thumbnail(id, 256))
        val path = bridge.export(id)!!
        assertEquals(mine.getLong("size"), File(path).length())
        File(path).delete()
    }
}
