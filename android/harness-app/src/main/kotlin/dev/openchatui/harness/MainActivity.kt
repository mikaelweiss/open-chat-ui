package dev.openchatui.harness

import android.content.ComponentName
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Color
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.runtime.LaunchedEffect
import dev.openchatui.transports.MockScenario
import dev.openchatui.ui.foundation.RuntimePermissionRequester
import dev.openchatui.ui.foundation.prefersDarkAppearance
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

/**
 * Launches straight into a scenario from intent extras:
 *
 * ```
 * adb shell am start -n dev.openchatui.harness/.MainActivity --es scenario all-cards --es appearance dark
 * ```
 *
 * Each screenshot scenario also has an `<activity-alias>` whose `openchat.scenario` and
 * `openchat.appearance` meta-data stand in for missing extras:
 *
 * ```
 * adb shell am start -n dev.openchatui.harness/.AllCardsActivity
 * ```
 *
 * The activity is `singleTop`, so sending another intent switches scenarios without a relaunch.
 */
class MainActivity : ComponentActivity() {
    private val permissions = ActivityPermissionRequester(this)
    private lateinit var model: HarnessModel

    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        val options = launchOptions(intent)
        model = HarnessModel(
            scenario = options?.scenario ?: HarnessScenario.Mock(MockScenario.Empty),
            appearanceOverride = options?.appearance,
            permissions = permissions,
        )
        setContent {
            val isDark = model.theme(isSystemInDarkTheme()).prefersDarkAppearance
            // Status and navigation bar icons follow the active theme, including an `appearance` override.
            LaunchedEffect(isDark) {
                val style = if (isDark) {
                    SystemBarStyle.dark(Color.TRANSPARENT)
                } else {
                    SystemBarStyle.light(Color.TRANSPARENT, DARK_SCRIM)
                }
                enableEdgeToEdge(statusBarStyle = style, navigationBarStyle = style)
            }
            HarnessRoot(model)
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        launchOptions(intent)?.let(model::apply)
    }

    /** Intent extras win; otherwise the launching alias's meta-data supplies the scenario and appearance. */
    private fun launchOptions(intent: Intent?): HarnessLaunchOptions? {
        val metaData = aliasMetaData(intent?.component ?: componentName)
        return HarnessLaunchOptions.from { name ->
            intent?.getStringExtra(name) ?: metaData?.getString(META_DATA_PREFIX + name)
        }
    }

    private fun aliasMetaData(component: ComponentName): Bundle? = try {
        val info = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            packageManager.getActivityInfo(
                component,
                PackageManager.ComponentInfoFlags.of(PackageManager.GET_META_DATA.toLong()),
            )
        } else {
            @Suppress("DEPRECATION")
            packageManager.getActivityInfo(component, PackageManager.GET_META_DATA)
        }
        info.metaData
    } catch (_: PackageManager.NameNotFoundException) {
        null
    }

    private companion object {
        /** Behind light bar icons on Android versions that can't draw dark ones. */
        val DARK_SCRIM: Int = Color.argb(0x80, 0x1B, 0x1B, 0x1B)

        /** `openchat.scenario` and `openchat.appearance` on the `<activity-alias>` entries. */
        const val META_DATA_PREFIX = "openchat."
    }
}

/** Shows the system permission prompt through an activity result launcher, one request at a time. */
private class ActivityPermissionRequester(activity: ComponentActivity) : RuntimePermissionRequester {
    private val mutex = Mutex()
    private var pending: CompletableDeferred<Map<String, Boolean>>? = null
    private val launcher = activity.registerForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { result ->
        pending?.complete(result)
        pending = null
    }

    // Capabilities may ask from a background dispatcher; the launcher only works on the main thread.
    override suspend fun request(permissions: List<String>): Boolean = withContext(Dispatchers.Main.immediate) {
        mutex.withLock {
            val result = CompletableDeferred<Map<String, Boolean>>()
            pending = result
            launcher.launch(permissions.toTypedArray())
            val granted = result.await()
            permissions.all { granted[it] == true }
        }
    }
}
