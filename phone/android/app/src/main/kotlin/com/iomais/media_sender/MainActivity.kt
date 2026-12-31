package com.iomais.media_sender

import android.media.RingtoneManager
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // الشاشة تفضل صاحية طول ما في ملفات بتتبعت.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "media_sender/screen")
            .setMethodCallHandler { call, result ->
                if (call.method == "keepOn") {
                    if (call.arguments == true) {
                        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    } else {
                        window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    }
                    result.success(null)
                } else if (call.method == "storageDir") {
                    // مكان حفظ قوائم الإرسال، عشان ترجع لو التطبيق اتقفل.
                    result.success(filesDir.absolutePath)
                } else if (call.method == "chime") {
                    playChime()
                    result.success(null)
                } else {
                    result.notImplemented()
                }
            }
    }

    /// صوت قصير لما النقل يخلص.
    private fun playChime() {
        try {
            val uri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
            RingtoneManager.getRingtone(applicationContext, uri)?.play()
        } catch (_: Exception) {
        }
    }
}
