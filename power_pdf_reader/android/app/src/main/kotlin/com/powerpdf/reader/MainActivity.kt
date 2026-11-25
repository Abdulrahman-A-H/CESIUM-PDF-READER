package com.powerpdf.reader

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity: FlutterActivity() {
    private val CHANNEL = "com.powerpdf.reader/intent"
    private var initialUri: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableHighRefreshRate()
        handleIntent(intent)
    }

    /**
     * تمكين أعلى معدل تحديث للشاشة متاح على الجهاز (90Hz / 120Hz / 144Hz)
     * لتوفير سلاسة فائقة تحاكي شاشات ProMotion في iPad
     */
    private fun enableHighRefreshRate() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val display = display
            if (display != null) {
                val modes = display.supportedModes
                if (modes.isNotEmpty()) {
                    var maxRateMode = modes[0]
                    for (mode in modes) {
                        if (mode.refreshRate > maxRateMode.refreshRate) {
                            maxRateMode = mode
                        }
                    }
                    val layoutParams = window.attributes
                    layoutParams.preferredDisplayModeId = maxRateMode.modeId
                    window.attributes = layoutParams
                }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIntent(intent)
        flutterEngine?.let { engine ->
            initialUri?.let { uri ->
                MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
                    .invokeMethod("onPdfOpened", uri)
            }
        }
    }

    private fun handleIntent(intent: Intent?) {
        if (intent == null) return
        val action = intent.action
        val type = intent.type

        if ((Intent.ACTION_VIEW == action || Intent.ACTION_EDIT == action) && type != null) {
            if ("application/pdf" == type || intent.data?.toString()?.endsWith(".pdf", true) == true) {
                val uri: Uri? = intent.data
                initialUri = uri?.toString()
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            if (call.method == "getInitialPdfUri") {
                result.success(initialUri)
                initialUri = null
            } else {
                result.notImplemented()
            }
        }
    }
}
