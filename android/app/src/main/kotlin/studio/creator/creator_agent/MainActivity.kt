package studio.creator.creator_agent

import io.flutter.embedding.android.FlutterActivity

import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        MethodChannel(engine.dartExecutor.binaryMessenger, "studio.creator/storage")
            .setMethodCallHandler { call, result ->
                if (call.method == "root") result.success(noBackupFilesDir.absolutePath)
                else result.notImplemented()
            }
    }
}
