package xyz.odraz.ogram

import android.Manifest
import android.app.Activity
import android.content.ContentValues
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Color
import android.net.Uri
import android.provider.MediaStore
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.rule.GrantPermissionRule
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.time.Instant
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** Android's trash, with access to the photos (run on its own: tool/android_tests.sh). */
@RunWith(AndroidJUnit4::class)
class MediaTrashTest {
    @get:Rule
    val permissions: GrantPermissionRule =
        GrantPermissionRule.grant(Manifest.permission.READ_MEDIA_IMAGES, Manifest.permission.READ_MEDIA_VIDEO)

    private lateinit var context: Context
    private lateinit var bridge: MediaBridge
    private val mine = mutableListOf<Uri>()
    private var theirs: ShellPicture? = null

    @Before
    fun setUp() {
        context = ApplicationProvider.getApplicationContext()
        bridge = MediaBridge(context, NoMessenger)
    }

    @After
    fun tearDown() {
        mine.forEach { context.contentResolver.delete(it, null, null) }
        theirs?.remove()
        shell("appops set ${context.packageName} MANAGE_MEDIA default")
        bridge.close()
    }

    private fun shell(cmd: String): String =
        InstrumentationRegistry.getInstrumentation().uiAutomation.executeShellCommand(cmd).use { pfd ->
            String(android.os.ParcelFileDescriptor.AutoCloseInputStream(pfd).readBytes())
        }

    /** A picture this app owns, which it may trash itself (no dialog). */
    private fun insertJpeg(): String {
        val values = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, "ogram-trash-${System.nanoTime()}.jpg")
            put(MediaStore.Images.Media.MIME_TYPE, "image/jpeg")
            put(MediaStore.Images.Media.RELATIVE_PATH, "Pictures/ogramtest")
            put(MediaStore.Images.Media.IS_PENDING, 1)
        }
        val uri = context.contentResolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)!!
        context.contentResolver.openOutputStream(uri)!!.use { out ->
            Bitmap.createBitmap(64, 48, Bitmap.Config.ARGB_8888).apply { eraseColor(Color.MAGENTA) }
                .compress(Bitmap.CompressFormat.JPEG, 90, out)
        }
        context.contentResolver.update(uri, ContentValues().apply { put(MediaStore.Images.Media.IS_PENDING, 0) }, null, null)
        mine.add(uri)
        return uri.lastPathSegment!!
    }

    private fun trashMine(id: String) {
        val uri = mine.first { it.lastPathSegment == id }
        context.contentResolver.update(uri, ContentValues().apply { put(MediaStore.MediaColumns.IS_TRASHED, 1) }, null, null)
    }

    private fun trashedItem(id: String): JSONObject? {
        val a = JSONArray(bridge.trashed())
        return (0 until a.length()).map { a.getJSONObject(it) }.firstOrNull { it.getString("id") == id }
    }

    private fun ids(json: String): List<String> {
        val a = JSONArray(json)
        return (0 until a.length()).map { a.getJSONObject(it).getString("id") }
    }

    @Test
    fun trashedListsWhatIsInTheTrash() {
        val id = insertJpeg()
        trashMine(id)
        val item = trashedItem(id)
        assertNotNull("not listed: ${bridge.trashed()}", item)
        assertEquals("image", item!!.getString("kind"))
        val expires = Instant.parse(item.getString("expires"))
        val now = Instant.now()
        assertTrue("expires $expires", expires.isAfter(now.plusSeconds(25L * 86400)) && expires.isBefore(now.plusSeconds(31L * 86400)))
    }

    @Test
    fun aTrashedPictureLeavesTheAssets() {
        val id = insertJpeg()
        assertTrue(ids(bridge.assets()).contains(id))
        trashMine(id)
        assertFalse(ids(bridge.assets()).contains(id))
    }

    @Test
    fun aTrashedPicturesThumbnailLoads() {
        val id = insertJpeg()
        trashMine(id)
        assertNotNull(bridge.thumbnail(id, 256))
    }

    @Test
    fun seesWhatAnotherAppTrashed() {
        val p = ShellPicture(context).also { theirs = it }
        val all = JSONArray(bridge.assets())
        val id = (0 until all.length()).map { all.getJSONObject(it) }.first { it.getString("name") == p.name }.getString("id")
        val out = shell("content update --uri content://media/external/images/media/$id --bind is_trashed:i:1")
        assertNotNull("listed after the shell trashed it ($out): ${bridge.trashed()}", trashedItem(id))
        assertNotNull("its thumbnail", bridge.thumbnail(id, 256))
    }

    @Test
    fun anotherAppsTrashedPictureIsCleanedUp() {
        val p = ShellPicture(context).also { theirs = it }
        val all = JSONArray(bridge.assets())
        val id = (0 until all.length()).map { all.getJSONObject(it) }.first { it.getString("name") == p.name }.getString("id")
        shell("content update --uri content://media/external/images/media/$id --bind is_trashed:i:1")
        assertNotNull(trashedItem(id))
        p.remove()
        assertNull("still in the trash after remove(): ${bridge.trashed()}", trashedItem(id))
    }

    @Test
    fun trashRequestSkipsGoneIds() {
        val id = insertJpeg()
        assertNotNull(bridge.trashIntent(listOf(id, "999999999"), true))
        assertNull(bridge.trashIntent(listOf("999999999"), true))
        assertNull(bridge.deleteIntent(listOf("999999999")))
        assertNotNull(bridge.deleteIntent(listOf(id)))
    }

    /** Captures what the bridge answers on the channel. */
    private class Answer : MethodChannel.Result {
        val done = CountDownLatch(1)
        var value: Any? = null
        override fun success(result: Any?) { value = result; done.countDown() }
        override fun error(code: String, msg: String?, details: Any?) { value = "error:$code"; done.countDown() }
        override fun notImplemented() { value = "notImplemented"; done.countDown() }
        fun await(): Any? { assertTrue("no answer", done.await(10, TimeUnit.SECONDS)); return value }
    }

    @Test
    fun aSecondRequestIsBusy() {
        val id = insertJpeg()
        // Shown and not yet answered, as Android's dialog is.
        bridge.launcher = { _ -> true }
        val first = Answer()
        val second = Answer()
        val call = MethodCall("trash", mapOf("ids" to listOf(id), "value" to true))
        bridge.onMethodCall(call, first)
        Thread.sleep(500) // the first request is open
        bridge.onMethodCall(call, second)
        assertEquals("busy", second.await())
        InstrumentationRegistry.getInstrumentation().runOnMainSync {
            bridge.onActivityResult(MediaBridge.TRASH_CODE, Activity.RESULT_OK)
        }
        assertEquals("done", first.await())
    }

    @Test
    fun aDeclinedRequestSaysSo() {
        val id = insertJpeg()
        bridge.launcher = { _ -> true }
        val a = Answer()
        bridge.onMethodCall(MethodCall("deleteForever", mapOf("ids" to listOf(id))), a)
        Thread.sleep(500)
        InstrumentationRegistry.getInstrumentation().runOnMainSync {
            bridge.onActivityResult(MediaBridge.TRASH_CODE, Activity.RESULT_CANCELED)
        }
        assertEquals("declined", a.await())
    }

    @Test
    fun aRequestForNothingIsDoneAtOnce() {
        val a = Answer()
        bridge.onMethodCall(MethodCall("trash", mapOf("ids" to listOf("999999999"), "value" to true)), a)
        assertEquals("done", a.await())
    }

    @Test
    fun aRequestAndroidRefusesToBuildIsDeclined() {
        val a = Answer()
        bridge.request(a) { throw SecurityException("not this one") }
        assertEquals("declined", a.await())
        val b = Answer()
        bridge.onMethodCall(MethodCall("trash", mapOf("ids" to listOf("999999999"), "value" to true)), b)
        assertEquals("not busy afterwards", "done", b.await())
    }

    @Test
    fun mediaManagementIsReported() {
        assertEquals("notAllowed", bridge.mediaManagement())
        shell("appops set ${context.packageName} MANAGE_MEDIA allow")
        assertEquals("allowed", bridge.mediaManagement())
    }
}
