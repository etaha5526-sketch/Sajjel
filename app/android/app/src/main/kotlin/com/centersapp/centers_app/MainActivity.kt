package com.centersapp.centers_app

import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.media.AudioManager
import android.media.ToneGenerator
import android.os.Build
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

// FlutterFragmentActivity: required by local_auth.
class MainActivity : FlutterFragmentActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "centers_app/security")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "setSecure" -> {
                        if (call.arguments == true) {
                            window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        } else {
                            window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        }
                        result.success(null)
                    }
                    "integritySignals" -> result.success(integritySignals())
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "centers_app/feedback")
            .setMethodCallHandler { call, result ->
                if (call.method == "tone") {
                    tone(good = call.arguments == "good")
                    result.success(null)
                } else {
                    result.notImplemented()
                }
            }
    }

    private var tones: ToneGenerator? = null

    /** Follows the media volume. Some phones refuse a tone generator: stay silent. */
    private fun tone(good: Boolean) {
        try {
            val generator = tones ?: ToneGenerator(AudioManager.STREAM_MUSIC, 90).also { tones = it }
            if (good) {
                generator.startTone(ToneGenerator.TONE_PROP_ACK, 150)
            } else {
                generator.startTone(ToneGenerator.TONE_SUP_ERROR, 350)
            }
        } catch (_: RuntimeException) {
            tones = null
        }
    }

    override fun onDestroy() {
        tones?.release()
        tones = null
        super.onDestroy()
    }

    /** Short codes only; see PlatformSecurity in Dart. */
    private fun integritySignals(): List<String> = buildList {
        val suPaths = listOf(
            "/system/bin/su", "/system/xbin/su", "/sbin/su", "/system/sd/xbin/su",
            "/data/local/su", "/data/local/bin/su", "/data/local/xbin/su", "/su/bin/su",
        )
        if (suPaths.any { File(it).exists() }) add("su_binary")
        if (Build.TAGS?.contains("test-keys") == true) add("test_keys")
        if (ROOT_MANAGERS.any(::isInstalled)) add("root_manager")
        if (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0) add("debuggable")
    }

    private fun isInstalled(name: String): Boolean = try {
        packageManager.getPackageInfo(name, 0)
        true
    } catch (_: PackageManager.NameNotFoundException) {
        false
    }

    private companion object {
        // Listed in <queries> in the manifest too.
        val ROOT_MANAGERS = listOf("com.topjohnwu.magisk", "me.weishu.kernelsu", "eu.chainfire.supersu")
    }
}
