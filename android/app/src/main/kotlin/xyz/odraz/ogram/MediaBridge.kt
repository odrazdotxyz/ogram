package xyz.odraz.ogram

import android.Manifest
import android.app.Activity
import android.content.ContentUris
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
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
 * access, request, assets (with their sizes, which the core needs to match
 * pictures by name and size), folders with counts, thumbnails, and an export
 * of one picture to a readable file. An asset's id is its MediaStore id.
 */
class MediaBridge(private val context: Context, messenger: BinaryMessenger) : MethodChannel.MethodCallHandler {
    private val channel = MethodChannel(messenger, CHANNEL)
    private val workers = Executors.newFixedThreadPool(4)
    private val main = Handler(Looper.getMainLooper())
    private var activity: Activity? = null
    private var pendingRequest: MethodChannel.Result? = null

    init {
        channel.setMethodCallHandler(this)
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

    /** Called by MainActivity with the answer to the permission dialog. */
    fun onPermissionResult(requestCode: Int) {
        if (requestCode != REQUEST_CODE) return
        pendingRequest?.success(access())
        pendingRequest = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method == "request") {
            val a = activity
            if (a == null || pendingRequest != null) {
                result.success(access())
                return
            }
            pendingRequest = result
            a.requestPermissions(permissions(), REQUEST_CODE)
            return
        }
        workers.execute {
            try {
                val v: Any? = when (call.method) {
                    "access" -> access()
                    "assets" -> if (access() == "denied") "[]" else assets()
                    "folders" -> if (access() == "denied") "[]" else folders()
                    "thumbnail" -> thumbnail(call.argument<String>("id") ?: "", call.argument<Int>("edge") ?: 256)
                    "export" -> export(call.argument<String>("id") ?: "")
                    else -> {
                        main.post { result.notImplemented() }
                        return@execute
                    }
                }
                main.post { result.success(v) }
            } catch (e: Exception) {
                main.post { result.error("other", e.javaClass.simpleName, null) }
            }
        }
    }

    private val files: Uri = MediaStore.Files.getContentUri("external")
    private val mediaFilter = "${MediaStore.Files.FileColumns.MEDIA_TYPE} IN (" +
        "${MediaStore.Files.FileColumns.MEDIA_TYPE_IMAGE}, ${MediaStore.Files.FileColumns.MEDIA_TYPE_VIDEO})"

    internal fun assets(): String {
        val out = JSONArray()
        val cols = arrayOf(
            MediaStore.Files.FileColumns._ID,
            MediaStore.Files.FileColumns.DISPLAY_NAME,
            MediaStore.Files.FileColumns.SIZE,
            MediaStore.MediaColumns.DATE_TAKEN,
            MediaStore.Files.FileColumns.DATE_MODIFIED,
            MediaStore.MediaColumns.BUCKET_DISPLAY_NAME,
            MediaStore.Files.FileColumns.MEDIA_TYPE,
        )
        context.contentResolver.query(files, cols, mediaFilter, null, "${MediaStore.MediaColumns.DATE_TAKEN} DESC")?.use { c ->
            while (c.moveToNext()) {
                val taken = c.getLong(3).takeIf { it > 0 } ?: (c.getLong(4) * 1000)
                out.put(
                    JSONObject()
                        .put("id", c.getLong(0).toString())
                        .put("name", c.getString(1) ?: "")
                        .put("folder", c.getString(5) ?: "")
                        .put("size", c.getLong(2))
                        .put("taken", if (taken > 0) Instant.ofEpochMilli(taken).toString().replace(Regex("\\.\\d+Z$"), "Z") else "")
                        .put("kind", if (c.getInt(6) == MediaStore.Files.FileColumns.MEDIA_TYPE_VIDEO) "video" else "image"),
                )
            }
        }
        return out.toString()
    }

    internal fun folders(): String {
        val counts = linkedMapOf<String, Pair<String, Int>>()
        val cols = arrayOf(MediaStore.MediaColumns.BUCKET_ID, MediaStore.MediaColumns.BUCKET_DISPLAY_NAME)
        context.contentResolver.query(files, cols, mediaFilter, null, null)?.use { c ->
            while (c.moveToNext()) {
                val id = c.getString(0) ?: continue
                val prev = counts[id]
                counts[id] = Pair(c.getString(1) ?: "", (prev?.second ?: 0) + 1)
            }
        }
        val out = JSONArray()
        counts.forEach { (id, v) -> out.put(JSONObject().put("id", id).put("name", v.first).put("count", v.second)) }
        return out.toString()
    }

    /** The content URI of an asset, with its media type. */
    private fun uriOf(id: String): Uri? {
        val n = id.toLongOrNull() ?: return null
        context.contentResolver.query(
            ContentUris.withAppendedId(files, n), arrayOf(MediaStore.Files.FileColumns.MEDIA_TYPE), null, null, null,
        )?.use { c ->
            if (!c.moveToFirst()) return null
            val base = if (c.getInt(0) == MediaStore.Files.FileColumns.MEDIA_TYPE_VIDEO) {
                MediaStore.Video.Media.EXTERNAL_CONTENT_URI
            } else {
                MediaStore.Images.Media.EXTERNAL_CONTENT_URI
            }
            return ContentUris.withAppendedId(base, n)
        }
        return null
    }

    internal fun thumbnail(id: String, edge: Int): ByteArray? {
        val uri = uriOf(id) ?: return null
        val size = edge.coerceIn(64, 1024)
        val bitmap: Bitmap = try {
            if (Build.VERSION.SDK_INT >= 29) {
                context.contentResolver.loadThumbnail(uri, Size(size, size), null)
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

    /** Copies the picture to the app's cache (cache/export/<id>) and returns the path. */
    internal fun export(id: String): String? {
        val uri = uriOf(id) ?: return null
        val dir = File(context.cacheDir, "export").apply { mkdirs() }
        val target = File(dir, id)
        context.contentResolver.openInputStream(uri)?.use { input ->
            target.outputStream().use { input.copyTo(it) }
        } ?: return null
        return target.path
    }

    companion object {
        const val CHANNEL = "xyz.odraz.ogram/media"
        const val REQUEST_CODE = 4810
    }
}
