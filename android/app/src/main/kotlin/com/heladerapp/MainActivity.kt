package com.heladerapp

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // The other side is `DeviceKeyGuard`, in the app.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "heladera/keys")
            .setMethodCallHandler { call, result ->
                val value = call.arguments as? String
                try {
                    when {
                        value == null -> result.error("keys", "Nothing to lock", null)
                        call.method == "wrap" -> result.success(KeyBox.wrap(value))
                        call.method == "unwrap" -> result.success(KeyBox.unwrap(value))
                        else -> result.notImplemented()
                    }
                } catch (error: Exception) {
                    result.error("keys", error.message, null)
                }
            }
    }
}
