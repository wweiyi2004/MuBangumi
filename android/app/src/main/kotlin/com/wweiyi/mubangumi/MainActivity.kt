package com.wweiyi.mubangumi

import android.content.Intent
import android.os.Bundle
import android.webkit.CookieManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val COOKIE_CHANNEL = "com.wweiyi.mubangumi/cookies"
        private const val DEEPLINK_CHANNEL = "com.wweiyi.mubangumi/deeplink"
        private const val HOME_WIDGET_LAUNCH_ACTION = "es.antonborri.home_widget.action.LAUNCH"
    }

    private var deepLinkChannel: MethodChannel? = null
    private var pendingLink: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        extractLinkFromIntent(intent)?.let { pendingLink = it }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        extractLinkFromIntent(intent)?.let { link ->
            val ch = deepLinkChannel
            if (ch != null) {
                ch.invokeMethod("onLink", link)
            } else {
                pendingLink = link
            }
        }
    }

    private fun extractLinkFromIntent(intent: Intent?): String? {
        if (intent == null) return null
        return when (intent.action) {
            Intent.ACTION_VIEW, HOME_WIDGET_LAUNCH_ACTION ->
                intent.dataString?.takeIf { it.isNotBlank() }
            Intent.ACTION_SEND -> intent.getStringExtra(Intent.EXTRA_TEXT)?.takeIf { it.isNotBlank() }
            else -> null
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        deepLinkChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            DEEPLINK_CHANNEL
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "getInitialLink" -> {
                        val out = pendingLink
                        pendingLink = null
                        result.success(out)
                    }
                    else -> result.notImplemented()
                }
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            COOKIE_CHANNEL
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getCookies" -> {
                    try {
                        val urls = call.argument<List<String>>("urls") ?: listOf(
                            "https://bgm.tv",
                            "https://bangumi.tv",
                            "https://next.bgm.tv"
                        )
                        val cm = CookieManager.getInstance()
                        cm.flush()
                        val merged = LinkedHashMap<String, String>()
                        for (url in urls) {
                            val raw = cm.getCookie(url) ?: continue
                            for (part in raw.split(";")) {
                                val trimmed = part.trim()
                                val eq = trimmed.indexOf('=')
                                if (eq > 0) {
                                    val k = trimmed.substring(0, eq).trim()
                                    val v = trimmed.substring(eq + 1).trim()
                                    if (k.isNotEmpty() && v.isNotEmpty()) {
                                        merged[k] = v
                                    }
                                }
                            }
                        }
                        val header = merged.entries.joinToString("; ") { "${it.key}=${it.value}" }
                        result.success(header)
                    } catch (e: Exception) {
                        result.error("COOKIE_ERR", e.message, null)
                    }
                }

                "clearCookies" -> {
                    try {
                        val cm = CookieManager.getInstance()
                        cm.removeAllCookies {
                            cm.flush()
                            result.success(true)
                        }
                    } catch (e: Exception) {
                        result.error("COOKIE_CLEAR_ERR", e.message, null)
                    }
                }

                else -> result.notImplemented()
            }
        }
    }
}
