package xyz.odraz.ogram

import android.Manifest
import android.app.Activity
import android.app.PendingIntent
import android.content.ClipData
import android.content.ContentUris
import android.content.Context
import android.content.Intent
import android.content.IntentSender
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.ImageDecoder
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.os.Bundle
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
 * picture's details, the picture itself (upright, at most [MAX_EDGE] pixels),
 * a video's first frame, and the system's share sheet. The Images and
 * Video tables are queried (they honour a partial selection on Android 14).
 * An asset's id is its MediaStore id.
 */
class MediaBridge(private val context: Context, messenger: BinaryMessenger) : MethodChannel.MethodCallHandler {
    private val channel = MethodChannel(messenger, CHANNEL)
    private val workers = Executors.newFixedThreadPool(4)

    // The viewer's pictures and first frames, one at a time, beside the grid's thumbnails.
    private val pictures = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val exports = File(context.cacheDir, "export")
    private var activity: Activity? = null
    private var pendingRequest: MethodChannel.Result? = null
    private var pendingTrash: MethodChannel.Result? = null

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
        pictures.shutdown()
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
                val id = call.argument<String>("id") ?: ""
                workers.execute {
                    val intent = try { shareIntent(id) } catch (_: Throwable) { null }
                    main.post { result.success(intent != null && startShare(intent)) }
                }
                return
            }
            "picture", "frame" -> {
                val id = call.argument<String>("id") ?: ""
                val edge = call.argument<Int>("edge") ?: MAX_EDGE
                val video = call.method == "frame"
                pictures.execute {
                    val v = try { if (video) frame(id, edge) else picture(id, edge) } catch (_: Throwable) { null }
                    main.post { result.success(v) }
                }
                return
            }
            "trash" -> {
                val ids = call.argument<List<String>>("ids") ?: emptyList()
                val value = call.argument<Boolean>("value") ?: true
                request(result) { trashIntent(ids, value) }
                return
            }
            "deleteForever" -> {
                val ids = call.argument<List<String>>("ids") ?: emptyList()
                request(result) { deleteIntent(ids) }
                return
            }
            "openMediaManagement" -> {
                try {
                    openMediaManagement()
                    result.success(null)
                } catch (e: Exception) {
                    result.error("other", e.javaClass.simpleName, null)
                }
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
                    "trashed" -> if (access() == "denied") "[]" else trashed()
                    "mediaManagement" -> mediaManagement()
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
        val (uri, _) = uriOf(id) ?: return null
        val size = edge.coerceIn(64, 1024)
        val bitmap: Bitmap = try {
            context.contentResolver.loadThumbnail(uri, Size(size, size), null)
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
        // A portrait recording is stored landscape, with its orientation.
        val cols = listOfNotNull(
            MediaStore.MediaColumns.WIDTH, MediaStore.MediaColumns.HEIGHT, MediaStore.MediaColumns.MIME_TYPE,
            MediaStore.MediaColumns.RELATIVE_PATH,
            if (kind == "video") MediaStore.Video.VideoColumns.DURATION else null,
            MediaStore.MediaColumns.ORIENTATION,
        ).toTypedArray()
        context.contentResolver.query(uri, cols, null, null, null)?.use { c ->
            if (!c.moveToFirst()) return null
            var w = c.getInt(0)
            var h = c.getInt(1)
            val folder = c.getString(3) ?: ""
            val out = JSONObject()
                .put("uri", uri.toString())
                .put("mime", c.getString(2) ?: "")
                .put("folderPath", folder.trimEnd('/'))
            var next = 4
            if (kind == "video") {
                if (!c.isNull(next)) out.put("durationMs", c.getLong(next))
                next++
            }
            if (c.getInt(next) % 180 == 90) {
                w = h.also { h = w }
            }
            return out.put("width", w).put("height", h).toString()
        }
        return null
    }

    /**
     * The picture for the viewer: decoded upright, at most [edge] pixels on
     * its longer side (the screen's, or [MAX_EDGE] once zoomed in, never
     * more), as a JPEG. Null when it is gone, a video, or cannot
     * be decoded. Never more than one full-size picture's worth of memory, and
     * the pixels live outside the Java heap.
     */
    internal fun picture(id: String, edge: Int = MAX_EDGE): ByteArray? {
        val (uri, kind) = uriOf(id) ?: return null
        if (kind != "image") return null
        val most = edge.coerceIn(1, MAX_EDGE)
        val bitmap = try {
            decode(uri, most)
        } catch (_: Exception) {
            return null
        } ?: return null
        return try {
            ByteArrayOutputStream().use { out ->
                bitmap.compress(Bitmap.CompressFormat.JPEG, 95, out)
                out.toByteArray()
            }
        } finally {
            bitmap.recycle()
        }
    }

    /**
     * A video's first frame for the viewer, shown while its player starts:
     * upright, at most [edge] pixels on its longer side (never more than the
     * video, nor [MAX_EDGE]), as a JPEG. The phone's thumbnail will not do:
     * it is a frame from the middle. Null when it is gone, a picture, or
     * cannot be read.
     */
    internal fun frame(id: String, edge: Int): ByteArray? {
        val (uri, kind) = uriOf(id) ?: return null
        if (kind != "video") return null
        val most = edge.coerceIn(1, MAX_EDGE)
        val r = MediaMetadataRetriever()
        val bitmap = try {
            r.setDataSource(context, uri)
            val w = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull() ?: 0
            val h = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull() ?: 0
            // The first frame is a sync frame: the closest one to 0 is it.
            val option = MediaMetadataRetriever.OPTION_CLOSEST_SYNC
            val b = if (maxOf(w, h) > most) {
                // Fits the box, keeping its shape, whichever way it is turned.
                r.getScaledFrameAtTime(0, option, most, most)
            } else {
                r.getFrameAtTime(0, option)
            } ?: return null
            val f = scaleFor(b.width, b.height, most)
            if (f < 1.0) {
                val small = Bitmap.createScaledBitmap(
                    b, maxOf(1, Math.round(b.width * f).toInt()), maxOf(1, Math.round(b.height * f).toInt()), true,
                )
                if (small != b) b.recycle()
                small
            } else {
                b
            }
        } catch (_: Exception) {
            return null
        } finally {
            r.release()
        }
        return try {
            ByteArrayOutputStream().use { out ->
                bitmap.compress(Bitmap.CompressFormat.JPEG, 90, out)
                out.toByteArray()
            }
        } finally {
            bitmap.recycle()
        }
    }

    /**
     * What is in Android's trash, as JSON: id, name, kind and when Android
     * removes it for good (expires, RFC 3339 UTC), latest deletion first (the
     * latest to expire). Trashed by any app the read access covers.
     */
    internal fun trashed(): String {
        val out = mutableListOf<Pair<Long, JSONObject>>()
        val cols = arrayOf(MediaStore.MediaColumns._ID, MediaStore.MediaColumns.DISPLAY_NAME, MediaStore.MediaColumns.DATE_EXPIRES)
        val args = Bundle().apply { putInt(MediaStore.QUERY_ARG_MATCH_TRASHED, MediaStore.MATCH_ONLY) }
        for ((table, kind) in tables) {
            context.contentResolver.query(table, cols, args, null)?.use { c ->
                while (c.moveToNext()) {
                    val expires = c.getLong(2) // seconds
                    out.add(
                        Pair(
                            expires,
                            JSONObject()
                                .put("id", c.getLong(0).toString())
                                .put("name", c.getString(1) ?: "")
                                .put("kind", kind)
                                .put("expires", Instant.ofEpochSecond(expires).toString()),
                        ),
                    )
                }
            }
        }
        return JSONArray(out.sortedByDescending { it.first }.map { it.second }).toString()
    }

    /** The URIs of the ids still in MediaStore, trashed or not. */
    private fun urisOf(ids: List<String>): List<Uri> = ids.mapNotNull { uriOf(it)?.first }

    /** Android's request to trash ([value]) or restore the ids; null when none is left. */
    internal fun trashIntent(ids: List<String>, value: Boolean): PendingIntent? =
        urisOf(ids).takeIf { it.isNotEmpty() }?.let { MediaStore.createTrashRequest(context.contentResolver, it, value) }

    /** Android's request to delete the ids for good; null when none is left. */
    internal fun deleteIntent(ids: List<String>): PendingIntent? =
        urisOf(ids).takeIf { it.isNotEmpty() }?.let { MediaStore.createDeleteRequest(context.contentResolver, it) }

    /** Whether the user let the app trash and delete without Android's dialog (Android 12+). */
    internal fun mediaManagement(): String = when {
        Build.VERSION.SDK_INT < 31 -> "unavailable"
        MediaStore.canManageMedia(context) -> "allowed"
        else -> "notAllowed"
    }

    private fun openMediaManagement() {
        val intent = Intent(Settings.ACTION_REQUEST_MANAGE_MEDIA, Uri.fromParts("package", context.packageName, null))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        (activity ?: context).startActivity(intent)
    }

    /** Shows Android's dialog; false when it cannot (no activity). Tests replace it. */
    internal var launcher: ((IntentSender) -> Boolean)? = null

    private fun launch(sender: IntentSender): Boolean {
        launcher?.let { return it(sender) }
        val a = activity ?: return false
        return try {
            a.startIntentSenderForResult(sender, TRASH_CODE, null, 0, 0, 0)
            true
        } catch (_: Exception) {
            false
        }
    }

    /**
     * Runs a trash, restore or delete request: "done" once Android (or the
     * user) allowed it, "declined" otherwise, "busy" while another one's
     * dialog is open. Answers on the main thread.
     */
    internal fun request(result: MethodChannel.Result, build: () -> PendingIntent?) {
        if (pendingTrash != null) {
            result.success("busy")
            return
        }
        pendingTrash = result
        workers.execute {
            // null: nothing left to do; a throw: Android refused to ask.
            val built = runCatching { build() }
            main.post {
                val pi = built.getOrNull()
                when {
                    built.isFailure -> answerTrash("declined")
                    pi == null -> answerTrash("done")
                    !launch(pi.intentSender) -> answerTrash("declined")
                }
            }
        }
    }

    private fun answerTrash(answer: String) {
        val r = pendingTrash ?: return
        pendingTrash = null
        r.success(answer)
    }

    /** Called by MainActivity with the answer to Android's dialog. */
    fun onActivityResult(requestCode: Int, resultCode: Int) {
        if (requestCode != TRASH_CODE) return
        answerTrash(if (resultCode == Activity.RESULT_OK) "done" else "declined")
    }

    private fun scaleFor(w: Int, h: Int, most: Int): Double = maxOf(w, h).let { if (it > most) most.toDouble() / it else 1.0 }

    private fun decode(uri: Uri, most: Int): Bitmap {
        val source = ImageDecoder.createSource(context.contentResolver, uri)
        // ImageDecoder applies the EXIF orientation; scaling both sides alike
        // keeps the longer one at [most] whichever way the picture is turned.
        return ImageDecoder.decodeBitmap(source) { decoder, info, _ ->
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            val f = scaleFor(info.size.width, info.size.height, most)
            if (f < 1.0) {
                decoder.setTargetSize(
                    maxOf(1, Math.round(info.size.width * f).toInt()),
                    maxOf(1, Math.round(info.size.height * f).toInt()),
                )
            }
        }
    }

    /** The share intent for an asset (content queries: off the main thread); null when it is gone. */
    private fun shareIntent(id: String): Intent? {
        val (uri, _) = uriOf(id) ?: return null
        val mime = context.contentResolver.getType(uri) ?: "*/*"
        val send = Intent(Intent.ACTION_SEND)
            .setType(mime)
            .putExtra(Intent.EXTRA_STREAM, uri)
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        send.clipData = ClipData.newRawUri("", uri)
        return Intent.createChooser(send, null)
    }

    /** Opens the share sheet (main thread); false when there is no activity. */
    private fun startShare(chooser: Intent): Boolean {
        val a = activity ?: return false
        return try {
            a.startActivity(chooser)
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
        const val TRASH_CODE = 4811
        const val MAX_EDGE = 4096
    }
}
