package com.lightcontrol.light_control

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // lib/ble/background_clock.dart: turn on the background clock sync
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "lightcontrol/timesync").setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> result.success(TimeSync.start(applicationContext))
                else -> result.notImplemented()
            }
        }
    }
}
