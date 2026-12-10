package xyz.odraz.ogram

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Color
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File

/**
 * A picture the app does not own: made here, copied into the camera folder by
 * the shell and scanned. An app always sees its own media, so only such a
 * picture tells whether a permission really works.
 */
class ShellPicture(context: Context) {
    val name = "ogram-it-${System.nanoTime()}.jpg"
    private val path = "/sdcard/DCIM/Camera/$name"

    init {
        val tmp = File(context.externalCacheDir, name)
        tmp.outputStream().use { out ->
            Bitmap.createBitmap(64, 48, Bitmap.Config.ARGB_8888).apply { eraseColor(Color.CYAN) }
                .compress(Bitmap.CompressFormat.JPEG, 90, out)
        }
        shell("mkdir -p /sdcard/DCIM/Camera")
        shell("cp ${tmp.path} $path")
        tmp.delete()
        scan()
    }

    /** Removes it, also once trashed: Android then renames the file
     * ".trashed-<time>-<name>". (No shell runs the command: the pattern goes
     * to find as written.) */
    fun remove() {
        shell("find /sdcard/DCIM/Camera -name *$name -delete")
        scan()
    }

    private fun scan() = shell("content call --method scan_volume --uri content://media --arg external_primary")

    private fun shell(cmd: String) {
        InstrumentationRegistry.getInstrumentation().uiAutomation.executeShellCommand(cmd).use { pfd ->
            android.os.ParcelFileDescriptor.AutoCloseInputStream(pfd).readBytes() // waits for the command
        }
    }
}
