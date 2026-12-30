package com.paiclip.paiclip

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var shared: String? = null
    private var channel: MethodChannel? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) shared = textOf(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        textOf(intent)?.let { channel?.invokeMethod("shared", it) }
    }

    private fun textOf(i: Intent?): String? =
        if (i?.action == Intent.ACTION_SEND) i.getStringExtra(Intent.EXTRA_TEXT) else null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "paiclip/native")
        channel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "takeShared" -> {
                    result.success(shared)
                    shared = null
                }
                "begin" -> {
                    if (Build.VERSION.SDK_INT >= 33 &&
                        checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
                    ) {
                        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 71)
                    }
                    // เริ่มไม่ได้เมื่อแอปอยู่เบื้องหลัง: งานยังทำต่อ แค่ไม่มีการแจ้งเตือน
                    result.success(runCatching { CutService.start(this) }.isSuccess)
                }
                "update" -> {
                    CutService.update(this, call.argument<String>("title") ?: "", call.argument<Int>("progress") ?: 0)
                    result.success(null)
                }
                "background" -> result.success(moveTaskToBack(true))
                "end" -> {
                    CutService.end(this, call.argument<String>("message"))
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }
}
