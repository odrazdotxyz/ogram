package xyz.odraz.ogram

import android.Manifest
import android.app.Activity
import android.content.ClipData
import android.content.ContentUris
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.provider.Settings
import android.util.Size
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.time.Instant
import java.util.concurrent.Executors
import org.json.JSONArray
import org.json.JSONObject

/**
 * The phone's pictures from MediaStore, on the channel "xyz.odraz.ogram/media":
 * access, request (the system dialog), openSettings, assets (with their sizes,
 * which the core needs to match pictures by name and size), folders with
 * counts, thumbnails, export/release of a readable copy, and for the viewer a
 * picture's details, its bytes, and the system's share sheet. The Images and
 * Video tables are queried (they honour a partial selection on Android 14).
 * An asset's id is its MediaStore id.
 */
class MediaBridge(private val context: Context, messenger: BinaryMessenger) : MethodChannel.MethodCallHandler {
    private val channel = MethodChannel(messenger, CHANNEL)
    private val workers = Executors.newFixedThreadPool(4)
    private val main = Handler(Looper.getMainLooper())
    private val exports = File(context.cacheDir, "export")
    private var activity: Activity? = null
    private var pendingRequest: MethodChannel.Result? = null

    init {
        channel.setMethodCallHandler(this)
        // Copies are made for one backup at a time; none is in use at start.
        workers.execute { exports.listFiles()?.forEach { it.delete() } }
    }

    fun attach(a: Activity?) {
        activity = a
    }

    fun close() {
        channel.setMethodCallHandler(null)
        workers.shutdown()
    }

    private fun granted(p: String) = context.checkSelfPermission(p) == PackageManager.PERMISSION_GRANTED

    fun access(): String = when {
        Build.VERSION.SDK_INT >= 33 && granted(Manifest.permission.READ_MEDIA_IMAGES) -> "granted"
        Build.VERSION.SDK_INT >= 34 && granted(Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED) -> "limited"
        Build.VERSION.SDK_INT < 33 && granted(Manifest.permission.READ_EXTERNAL_STORAGE) -> "granted"
        else -> "denied"
    }

    private fun permissions(): Array<String> = when {
        Build.VERSION.SDK_INT >= 34 -> arrayOf(
            Manifest.permission.READ_MEDIA_IMAGES,
            Manifest.permission.READ_MEDIA_VIDEO,
            Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED,
        )
        Build.VERSION.SDK_INT >= 33 -> arrayOf(Manifest.permission.READ_MEDIA_IMAGES, Manifest.permission.READ_MEDIA_VIDEO)
        else -> arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE)
    }

    /**
     * Called by MainActivity with the answer to the permission dialog. Still
     * denied, with no reason to show any more: the system will not ask again
     * ("blocked"), and only the app's settings can allow it.
     */
    fun onPermissionResult(requestCode: Int) {
        if (requestCode != REQUEST_CODE) return
        val a = access()
        val act = activity
        val answer = if (a == "denied" && act != null && !act.shouldShowRequestPermissionRationale(permissions()[0])) "blocked" else a
        pendingRequest?.success(answer)
        pendingRequest = null
    }

    private fun openSettings() {
        val intent = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", context.packageName, null))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        (activity ?: context).startActivity(intent)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "request" -> {
                val a = activity
                if (a == null || pendingRequest != null) {
                    result.success(access())
                    return
                }
                pendingRequest = result
                a.requestPermissions(permissions(), REQUEST_CODE)
                return
            }
            "share" -> {
                result.success(share(call.argument<String>("id") ?: ""))
                return
            }
            "openSettings" -> {
                try {
                    openSettings()
                    result.success(null)
                } catch (e: Exception) {
                    result.error("other", e.javaClass.simpleName, null)
                }
                return
            }
        }
        workers.execute {
            try {
                val v: Any? = when (call.method) {
                    "access" -> access()
                    "assets" -> if (access() == "denied") "[]" else assets()
                    "folders" -> if (access() == "denied") "[]" else folders()
                    "thumbnail" -> thumbnail(call.argument<String>("id") ?: "", call.argument<Int>("edge") ?: 256)
                    "export" -> export(call.argument<String>("id") ?: "")
                    "release" -> release(call.argument<String>("id") ?: "").let { null }
                    "details" -> details(call.argument<String>("id") ?: "")
                    "original" -> original(call.argument<String>("id") ?: "")
                    else -> {
                        main.post { result.notImplemented() }
                        return@execute
                    }
                }
                main.post { result.success(v) }
            } catch (e: Throwable) {
                main.post { result.error("other", e.javaClass.simpleName, null) }
            }
        }
    }

    private val tables = listOf(
        Pair(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, "image"),
        Pair(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, "video"),
    )

    internal fun assets(): String {
        val rows = mutableListOf<Pair<Long, JSONObject>>()
        val cols = arrayOf(
            MediaStore.MediaColumns._ID,
            MediaStore.MediaColumns.DISPLAY_NAME,
            MediaStore.MediaColumns.SIZE,
            MediaStore.Images.ImageColumns.DATE_TAKEN, // the same column name for videos
            MediaStore.MediaColumns.DATE_MODIFIED,
            MediaStore.Images.ImageColumns.BUCKET_DISPLAY_NAME,
        )
        for ((table, kind) in tables) {
            context.contentResolver.query(table, cols, null, null, null)?.use { c ->
                while (c.moveToNext()) {
                    val taken = c.getLong(3).takeIf { it > 0 } ?: (c.getLong(4) * 1000)
                    rows.add(
                        Pair(
                            taken,
                            JSONObject()
                                .put("id", c.getLong(0).toString())
                                .put("name", c.getString(1) ?: "")
                                .put("folder", c.getString(5) ?: "")
                                .put("size", c.getLong(2))
                                .put("taken", if (taken > 0) Instant.ofEpochMilli(taken).toString().replace(Regex("\\.\\d+Z$"), "Z") else "")
                                .put("kind", kind),
                        ),
                    )
                }
            }
        }
        val out = JSONArray()
        rows.sortedByDescending { it.first }.forEach { out.put(it.second) }
        return out.toString()
    }

    internal fun folders(): String {
        val counts = linkedMapOf<String, Pair<String, Int>>()
        val cols = arrayOf(MediaStore.Images.ImageColumns.BUCKET_ID, MediaStore.Images.ImageColumns.BUCKET_DISPLAY_NAME)
        for ((table, _) in tables) {
            context.contentResolver.query(table, cols, null, null, null)?.use { c ->
                while (c.moveToNext()) {
                    val id = c.getString(0) ?: continue
                    val prev = counts[id]
                    counts[id] = Pair(c.getString(1) ?: "", (prev?.second ?: 0) + 1)
                }
            }
        }
        val out = JSONArray()
        counts.forEach { (id, v) -> out.put(JSONObject().put("id", id).put("name", v.first).put("count", v.second)) }
        return out.toString()
    }

    /** The content URI of an asset and its kind. */
    private fun uriOf(id: String): Pair<Uri, String>? {
        val n = id.toLongOrNull() ?: return null
        for ((table, kind) in tables) {
            val uri = ContentUris.withAppendedId(table, n)
            context.contentResolver.query(uri, arrayOf(MediaStore.MediaColumns._ID), null, null, null)?.use { c ->
                if (c.moveToFirst()) return Pair(uri, kind)
            }
        }
        return null
    }

    internal fun thumbnail(id: String, edge: Int): ByteArray? {
        val (uri, kind) = uriOf(id) ?: return null
        val size = edge.coerceIn(64, 1024)
        val bitmap: Bitmap = try {
            if (Build.VERSION.SDK_INT >= 29) {
                context.contentResolver.loadThumbnail(uri, Size(size, size), null)
            } else if (kind == "video") {
                @Suppress("DEPRECATION")
                MediaStore.Video.Thumbnails.getThumbnail(
                    context.contentResolver, id.toLong(), MediaStore.Video.Thumbnails.MINI_KIND, null,
                ) ?: return null
            } else {
                @Suppress("DEPRECATION")
                MediaStore.Images.Thumbnails.getThumbnail(
                    context.contentResolver, id.toLong(), MediaStore.Images.Thumbnails.MINI_KIND, null,
                ) ?: return null
            }
        } catch (_: Exception) {
            return null
        }
        return ByteArrayOutputStream().use { out ->
            bitmap.compress(Bitmap.CompressFormat.JPEG, 85, out)
            out.toByteArray()
        }
    }

    /**
     * Copies the picture to the app's cache (cache/export/<id>) and returns the
     * path; the copy is complete or not there. [release] removes it.
     */
    internal fun export(id: String): String? {
        val (uri, _) = uriOf(id) ?: return null
        exports.mkdirs()
        val target = File(exports, id)
        val part = File(exports, "$id.part")
        try {
            val input = context.contentResolver.openInputStream(uri) ?: return null
            input.use { i -> part.outputStream().use { i.copyTo(it) } }
            if (!part.renameTo(target)) throw IllegalStateException("export: rename")
        } catch (e: Throwable) {
            part.delete()
            throw e
        }
        return target.path
    }

    /**
     * What the viewer needs to know of an asset, as JSON: its content URI,
     * mime type, size in pixels as displayed (swapped for a 90° or 270°
     * orientation), its folder ("DCIM/Camera"), and a video's length. Null
     * when the asset is gone or not readable.
     */
    internal fun details(id: String): String? {
        val (uri, kind) = uriOf(id) ?: return null
        val folderCol = if (Build.VERSION.SDK_INT >= 29) MediaStore.MediaColumns.RELATIVE_PATH else MediaStore.Images.ImageColumns.BUCKET_DISPLAY_NAME
        val extraCol = if (kind == "video") MediaStore.Video.VideoColumns.DURATION else MediaStore.Images.ImageColumns.ORIENTATION
        val cols = arrayOf(MediaStore.MediaColumns.WIDTH, MediaStore.MediaColumns.HEIGHT, MediaStore.MediaColumns.MIME_TYPE, folderCol, extraCol)
        context.contentResolver.query(uri, cols, null, null, null)?.use { c ->
            if (!c.moveToFirst()) return null
            var w = c.getInt(0)
            var h = c.getInt(1)
            val out = JSONObject()
                .put("uri", uri.toString())
                .put("mime", c.getString(2) ?: "")
                .put("folderPath", (c.getString(3) ?: "").trimEnd('/'))
            if (kind == "video") {
                if (!c.isNull(4)) out.put("durationMs", c.getLong(4))
            } else if (c.getInt(4) % 180 == 90) {
                w = h.also { h = w }
            }
            return out.put("width", w).put("height", h).toString()
        }
        return null
    }

    /** The bytes of a picture for the viewer; null for a video, a gone asset or one over [MAX_ORIGINAL]. */
    internal fun original(id: String): ByteArray? {
        val (uri, kind) = uriOf(id) ?: return null
        if (kind != "image") return null
        context.contentResolver.query(uri, arrayOf(MediaStore.MediaColumns.SIZE), null, null, null)?.use { c ->
            if (!c.moveToFirst() || c.getLong(0) > MAX_ORIGINAL) return null
        }
        val input = context.contentResolver.openInputStream(uri) ?: return null
        return input.use { i ->
            val bytes = i.readBytes()
            if (bytes.size > MAX_ORIGINAL) null else bytes
        }
    }

    /** Opens the system's share sheet with the asset; false when it is gone or there is no activity. */
    internal fun share(id: String): Boolean {
        val a = activity ?: return false
        val (uri, _) = uriOf(id) ?: return false
        val mime = context.contentResolver.getType(uri) ?: "*/*"
        val send = Intent(Intent.ACTION_SEND)
            .setType(mime)
            .putExtra(Intent.EXTRA_STREAM, uri)
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        send.clipData = ClipData.newRawUri("", uri)
        return try {
            a.startActivity(Intent.createChooser(send, null))
            true
        } catch (_: Exception) {
            false
        }
    }

    internal fun release(id: String) {
        if (id.toLongOrNull() == null) return // ids are numbers: no path tricks
        File(exports, id).delete()
    }

    companion object {
        const val CHANNEL = "xyz.odraz.ogram/media"
        const val REQUEST_CODE = 4810
        const val MAX_ORIGINAL = 64L * 1024 * 1024
    }
}
