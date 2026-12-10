package xyz.odraz.ogram

import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import org.json.JSONObject
import xyz.odraz.ogram.core.mobile.Core
import xyz.odraz.ogram.core.mobile.Mobile

/**
 * The Go core on the channel "xyz.odraz.ogram/core". Every call runs on a worker
 * thread (the core's calls block) and answers on the main thread. A core error
 * (its message is the JSON {"code","message"}) becomes a PlatformException with
 * that code; the message never holds a secret (the core scrubs it).
 */
class CoreBridge(context: Context, messenger: BinaryMessenger) : MethodChannel.MethodCallHandler {
    private val core: Core = Mobile.new_(
        File(context.noBackupFilesDir, "core").path,
        File(context.cacheDir, "core").path,
        KeystoreSecrets(context),
    )
    private val channel = MethodChannel(messenger, "xyz.odraz.ogram/core")
    private val workers: ExecutorService = Executors.newCachedThreadPool()

    // Thumbnails come in floods while the grid scrolls: a few threads, so the
    // other calls are not starved and no thread is parked per tile.
    private val thumbnails: ExecutorService = Executors.newFixedThreadPool(4)
    private val main = Handler(Looper.getMainLooper())

    init {
        channel.setMethodCallHandler(this)
    }

    fun close() {
        channel.setMethodCallHandler(null)
        workers.shutdown()
        thumbnails.shutdown()
        try {
            core.close()
        } catch (_: Exception) {
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val pool = if (call.method == "thumbnail" || call.method == "archiveThumbnail") thumbnails else workers
        pool.execute {
            try {
                val value = dispatch(call)
                main.post { result.success(value) }
            } catch (e: NotImplementedError) {
                main.post { result.notImplemented() }
            } catch (e: Throwable) {
                val (code, message) = codeOf(e)
                main.post { result.error(code, message, null) }
            }
        }
    }

    private fun MethodCall.s(name: String): String = argument<String>(name) ?: ""

    private fun dispatch(c: MethodCall): Any? {
        val op = c.s("op")
        return when (c.method) {
            "server" -> core.server()
            "connectForm" -> core.connectForm(op, c.s("adapter"), c.s("method"), c.s("values"))
            "beginOIDC" -> core.beginOIDC(op, c.s("adapter"), c.s("serverURL"), c.s("clientID"), c.s("redirectURI"))
            "completeOIDC" -> core.completeOIDC(op, c.s("callbackURL"))
            "beginNextcloud" -> core.beginNextcloud(op, c.s("serverURL"), c.s("appName"))
            "pollNextcloud" -> core.pollNextcloud(op)
            "cancelLogin" -> core.cancelLogin().let { null }
            "removeServer" -> core.removeServer(op).let { null }
            "photosFolder" -> core.photosFolder(op)
            "setPhotosFolder" -> core.setPhotosFolder(op, c.s("folder")).let { null }
            "listFolders" -> core.listFolders(op, c.s("path"))
            "timeline" -> core.timeline(op, c.s("assets"))
            "thumbnail" -> core.thumbnail(op, c.s("path"), c.s("etag"), (c.argument<Int>("edge") ?: 256).toLong())
            "archiveThumbnail" -> core.archiveThumbnail(op, c.s("id"))
            "mkdir" -> core.mkdir(op, c.s("parent"), c.s("name"))
            "backup" -> core.backup(op, c.s("asset"), null)
            "deleteServer" -> core.deleteServer(op, c.s("path"), c.s("etag")).let { null }
            "settings" -> core.settings()
            "cancel" -> core.cancel(c.s("op")).let { null }
            else -> throw NotImplementedError(c.method)
        }
    }

    companion object {
        /** The code and message of a core error; anything else is "other". */
        fun codeOf(e: Throwable): Pair<String, String> {
            val msg = e.message ?: ""
            return try {
                val j = JSONObject(msg)
                Pair(j.optString("code", "other"), j.optString("message", ""))
            } catch (_: Exception) {
                Pair("other", e.javaClass.simpleName)
            }
        }
    }
}
