package xyz.odraz.ogram

import android.Manifest
import android.content.ContentValues
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import android.media.ExifInterface
import android.os.Build
import android.provider.MediaStore
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.rule.GrantPermissionRule
import io.flutter.plugin.common.BinaryMessenger
import java.io.File
import java.nio.ByteBuffer
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

object NoMessenger : BinaryMessenger {
    override fun send(channel: String, message: ByteBuffer?) {}
    override fun send(channel: String, message: ByteBuffer?, callback: BinaryMessenger.BinaryReply?) {}
    override fun setMessageHandler(channel: String, handler: BinaryMessenger.BinaryMessageHandler?) {}
}

fun names(json: String): List<String> {
    val a = JSONArray(json)
    return (0 until a.length()).map { a.getJSONObject(it).getString("name") }
}

/** With access to the photos (run on its own: tool/android_tests.sh). */
@RunWith(AndroidJUnit4::class)
class MediaBridgeTest {
    @get:Rule
    val permissions: GrantPermissionRule = if (Build.VERSION.SDK_INT >= 33) {
        GrantPermissionRule.grant(Manifest.permission.READ_MEDIA_IMAGES, Manifest.permission.READ_MEDIA_VIDEO)
    } else {
        GrantPermissionRule.grant(Manifest.permission.READ_EXTERNAL_STORAGE)
    }

    private lateinit var context: Context
    private lateinit var bridge: MediaBridge
    private var inserted: android.net.Uri? = null
    private lateinit var theirs: ShellPicture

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
        theirs = ShellPicture(context)
    }

    private val extra = mutableListOf<android.net.Uri>()

    /** A [w] × [h] JPEG in Pictures/ogramtest, with an EXIF orientation when [orientation] is set. */
    private fun insertJpeg(w: Int, h: Int, orientation: Int? = null): Pair<String, ByteArray> {
        // RELATIVE_PATH and IS_PENDING exist from Android 10: older systems skip these tests.
        assumeTrue(Build.VERSION.SDK_INT >= 29)
        val tmp = File.createTempFile("ogram", ".jpg", context.cacheDir)
        tmp.outputStream().use { out ->
            Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888).apply { eraseColor(Color.CYAN) }
                .compress(Bitmap.CompressFormat.JPEG, 90, out)
        }
        if (orientation != null) {
            ExifInterface(tmp.path).apply {
                setAttribute(ExifInterface.TAG_ORIENTATION, orientation.toString())
                saveAttributes()
            }
        }
        val bytes = tmp.readBytes()
        tmp.delete()
        val values = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, "ogram-test-${System.nanoTime()}.jpg")
            put(MediaStore.Images.Media.MIME_TYPE, "image/jpeg")
            put(MediaStore.Images.Media.RELATIVE_PATH, "Pictures/ogramtest")
            put(MediaStore.Images.Media.IS_PENDING, 1)
        }
        val uri = context.contentResolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)!!
        context.contentResolver.openOutputStream(uri)!!.use { it.write(bytes) }
        context.contentResolver.update(uri, ContentValues().apply { put(MediaStore.Images.Media.IS_PENDING, 0) }, null, null)
        extra.add(uri)
        return Pair(uri.lastPathSegment!!, bytes)
    }

    /**
     * A clip from the test's assets in Movies/ogramtest: red for its first
     * second, then green (a thumbnail would show the green, from the middle).
     */
    private fun insertVideo(asset: String): String {
        assumeTrue(Build.VERSION.SDK_INT >= 29)
        val bytes = InstrumentationRegistry.getInstrumentation().context.assets.open(asset).use { it.readBytes() }
        val values = ContentValues().apply {
            put(MediaStore.Video.Media.DISPLAY_NAME, "ogram-test-${System.nanoTime()}.mp4")
            put(MediaStore.Video.Media.MIME_TYPE, "video/mp4")
            put(MediaStore.Video.Media.RELATIVE_PATH, "Movies/ogramtest")
            put(MediaStore.Video.Media.IS_PENDING, 1)
        }
        val uri = context.contentResolver.insert(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, values)!!
        context.contentResolver.openOutputStream(uri)!!.use { it.write(bytes) }
        context.contentResolver.update(uri, ContentValues().apply { put(MediaStore.Video.Media.IS_PENDING, 0) }, null, null)
        extra.add(uri)
        return uri.lastPathSegment!!
    }

    @After
    fun tearDown() {
        extra.forEach { context.contentResolver.delete(it, null, null) }
        inserted?.let { context.contentResolver.delete(it, null, null) }
        theirs.remove()
        bridge.close()
    }

    @Test
    fun listsThumbnailsExportsAndReleases() {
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
        bridge.release(id)
        assertFalse("the export stayed", File(path).exists())
    }

    @Test
    fun detailsOfAPicture() {
        val (id, _) = insertJpeg(40, 30)
        val d = JSONObject(bridge.details(id)!!)
        assertEquals(40, d.getInt("width"))
        assertEquals(30, d.getInt("height"))
        assertEquals("image/jpeg", d.getString("mime"))
        assertEquals("Pictures/ogramtest", d.getString("folderPath"))
        assertTrue(d.getString("uri"), d.getString("uri").startsWith("content://media/"))
        assertFalse(d.has("durationMs"))
    }

    @Test
    fun detailsSwapsForOrientation() {
        val (id, _) = insertJpeg(40, 30, ExifInterface.ORIENTATION_ROTATE_90)
        val d = JSONObject(bridge.details(id)!!)
        assertEquals(30, d.getInt("width"))
        assertEquals(40, d.getInt("height"))
    }

    private fun sides(jpeg: ByteArray): Pair<Int, Int> {
        val o = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(jpeg, 0, jpeg.size, o)
        return Pair(o.outWidth, o.outHeight)
    }

    @Test
    fun pictureIsAtMost4096() {
        val (id, _) = insertJpeg(5000, 1000)
        val (w, h) = sides(bridge.picture(id)!!)
        assertEquals(4096, w)
        assertTrue("height $h", h in 818..820)
    }

    @Test
    fun pictureAtTheScreensSize() {
        val (id, _) = insertJpeg(5000, 1000)
        val (w, h) = sides(bridge.picture(id, 1000)!!)
        assertEquals(1000, w)
        assertEquals(200, h)
        // Never larger than the picture, nor than 4096.
        val (bw, bh) = sides(bridge.picture(id, 9000)!!)
        assertEquals(4096, bw)
        assertTrue("height $bh", bh in 818..820)
        assertEquals(Pair(40, 30), sides(bridge.picture(insertJpeg(40, 30).first, 1000)!!))
    }

    @Test
    fun pictureIsUpright() {
        val (id, _) = insertJpeg(40, 30, ExifInterface.ORIENTATION_ROTATE_90)
        assertEquals(Pair(30, 40), sides(bridge.picture(id)!!))
    }

    @Test
    fun pictureOfAGoneAssetIsNull() {
        assertNull(bridge.picture("999999999"))
        assertNull(bridge.details("999999999"))
    }

    @Test
    fun frameIsTheVideosFirst() {
        val jpeg = bridge.frame(insertVideo("red-then-green.mp4"), 1000)!!
        assertEquals(Pair(320, 240), sides(jpeg))
        val px = BitmapFactory.decodeByteArray(jpeg, 0, jpeg.size).getPixel(160, 120)
        assertTrue("red: ${Integer.toHexString(px)}", Color.red(px) > 200 && Color.green(px) < 60)
    }

    @Test
    fun frameAtTheScreensSize() {
        assertEquals(Pair(160, 120), sides(bridge.frame(insertVideo("red-then-green.mp4"), 160)!!))
    }

    @Test
    fun frameIsUpright() {
        assertEquals(Pair(240, 320), sides(bridge.frame(insertVideo("red-then-green-turned.mp4"), 1000)!!))
    }

    @Test
    fun frameOfAPictureOrAGoneVideoIsNull() {
        assertNull(bridge.frame(inserted!!.lastPathSegment!!, 1000))
        assertNull(bridge.frame("999999999", 1000))
    }

    @Test
    fun seesAPictureItDoesNotOwn() {
        assertTrue("${theirs.name} missing", names(bridge.assets()).contains(theirs.name))
    }
}

/** Without any access (run on its own, after a fresh install). */
@RunWith(AndroidJUnit4::class)
class MediaDeniedTest {
    @Test
    fun deniedSeesNothingOfOthers() {
        val context: Context = ApplicationProvider.getApplicationContext()
        val bridge = MediaBridge(context, NoMessenger)
        val theirs = ShellPicture(context)
        try {
            assertEquals("denied", bridge.access())
            assertFalse(names(bridge.assets()).contains(theirs.name))
        } finally {
            theirs.remove()
            bridge.close()
        }
    }
}

/** With access to the selected photos only (Android 14+; run on its own). */
@RunWith(AndroidJUnit4::class)
class MediaLimitedTest {
    @get:Rule
    val permissions: GrantPermissionRule = if (Build.VERSION.SDK_INT >= 34) {
        GrantPermissionRule.grant(Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED)
    } else {
        GrantPermissionRule.grant()
    }

    @Test
    fun limitedIsLimitedAndQueriesWork() {
        if (Build.VERSION.SDK_INT < 34) return
        val context: Context = ApplicationProvider.getApplicationContext()
        val bridge = MediaBridge(context, NoMessenger)
        val theirs = ShellPicture(context)
        try {
            assertEquals("limited", bridge.access())
            // Nothing was selected: the picture is not shown, and nothing throws.
            assertFalse(names(bridge.assets()).contains(theirs.name))
            JSONArray(bridge.folders())
        } finally {
            theirs.remove()
            bridge.close()
        }
    }
}
