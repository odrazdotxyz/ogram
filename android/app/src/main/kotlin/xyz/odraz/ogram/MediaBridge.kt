package xyz.odraz.ogram

import android.Manifest
import android.app.Activity
import android.content.ClipData
import android.content.ContentUris
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Environment
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageDecoder
import android.graphics.Matrix
import android.media.ExifInterface
import android.media.MediaMetadataRetriever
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
        val folderCol = if (Build.VERSION.SDK_INT >= 29) MediaStore.MediaColumns.RELATIVE_PATH else MediaStore.MediaColumns.DATA
        // Videos have an orientation column from Android 10 (a portrait recording is stored landscape).
        val orientationCol = if (kind == "image" || Build.VERSION.SDK_INT >= 29) MediaStore.MediaColumns.ORIENTATION else null
        val cols = listOfNotNull(
            MediaStore.MediaColumns.WIDTH, MediaStore.MediaColumns.HEIGHT, MediaStore.MediaColumns.MIME_TYPE, folderCol,
            if (kind == "video") MediaStore.Video.VideoColumns.DURATION else null,
            orientationCol,
        ).toTypedArray()
        context.contentResolver.query(uri, cols, null, null, null)?.use { c ->
            if (!c.moveToFirst()) return null
            var w = c.getInt(0)
            var h = c.getInt(1)
            val folder = c.getString(3) ?: ""
            val out = JSONObject()
                .put("uri", uri.toString())
                .put("mime", c.getString(2) ?: "")
                .put("folderPath", if (Build.VERSION.SDK_INT >= 29) folder.trimEnd('/') else folderOf(folder))
            var next = 4
            if (kind == "video") {
                if (!c.isNull(next)) out.put("durationMs", c.getLong(next))
                next++
            }
            if (orientationCol != null && c.getInt(next) % 180 == 90) {
                w = h.also { h = w }
            }
            return out.put("width", w).put("height", h).toString()
        }
        return null
    }

    /** "DCIM/Camera" of a file path under the shared storage (before Android 10). */
    private fun folderOf(path: String): String {
        @Suppress("DEPRECATION")
        val root = Environment.getExternalStorageDirectory().path.trimEnd('/') + "/"
        val dir = File(path).parent ?: return ""
        return if (dir.startsWith(root)) dir.removePrefix(root) else File(dir).name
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
            if (Build.VERSION.SDK_INT >= 28) decodeNew(uri, most) else decodeOld(uri, most)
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
            val b = if (maxOf(w, h) > most && Build.VERSION.SDK_INT >= 27) {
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

    private fun scaleFor(w: Int, h: Int, most: Int): Double = maxOf(w, h).let { if (it > most) most.toDouble() / it else 1.0 }

    @androidx.annotation.RequiresApi(28)
    private fun decodeNew(uri: Uri, most: Int): Bitmap {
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

    private fun decodeOld(uri: Uri, most: Int): Bitmap? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        context.contentResolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, bounds) } ?: return null
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
        var sample = 1
        while (maxOf(bounds.outWidth, bounds.outHeight) / (sample * 2) >= most) sample *= 2
        val opts = BitmapFactory.Options().apply { inSampleSize = sample }
        var b = context.contentResolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, opts) } ?: return null
        val f = scaleFor(b.width, b.height, most)
        val m = Matrix()
        if (f < 1.0) m.postScale(f.toFloat(), f.toFloat())
        val orientation = context.contentResolver.openInputStream(uri)?.use {
            ExifInterface(it).getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)
        } ?: ExifInterface.ORIENTATION_NORMAL
        when (orientation) {
            ExifInterface.ORIENTATION_ROTATE_90 -> m.postRotate(90f)
            ExifInterface.ORIENTATION_ROTATE_180 -> m.postRotate(180f)
            ExifInterface.ORIENTATION_ROTATE_270 -> m.postRotate(270f)
        }
        if (!m.isIdentity) {
            val turned = Bitmap.createBitmap(b, 0, 0, b.width, b.height, m, true)
            if (turned != b) b.recycle()
            b = turned
        }
        return b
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
        const val MAX_EDGE = 4096
    }
}
