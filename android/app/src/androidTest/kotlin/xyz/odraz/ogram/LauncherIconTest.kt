package xyz.odraz.ogram

import android.content.Context
import android.graphics.drawable.AdaptiveIconDrawable
import android.graphics.drawable.GradientDrawable
import android.os.Build
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/** The launcher shows the whole logo: an adaptive icon, not a square picture on a white tile. */
@RunWith(AndroidJUnit4::class)
class LauncherIconTest {
    @Test
    fun launcherIconIsAdaptive() {
        val context: Context = ApplicationProvider.getApplicationContext()
        val icon = context.packageManager.getApplicationIcon(context.packageName)
        assertTrue("icon is ${icon.javaClass.simpleName}", icon is AdaptiveIconDrawable)
        icon as AdaptiveIconDrawable
        assertTrue("background is ${icon.background?.javaClass?.simpleName}", icon.background is GradientDrawable)
        assertNotNull("foreground", icon.foreground)
        if (Build.VERSION.SDK_INT >= 33) assertNotNull("monochrome (themed icons)", icon.monochrome)
    }
}
