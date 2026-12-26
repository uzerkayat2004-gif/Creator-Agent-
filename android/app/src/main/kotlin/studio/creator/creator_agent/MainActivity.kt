package studio.creator.creator_agent

import android.Manifest
import android.app.Activity
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.speech.RecognizerIntent
import android.util.Base64
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

class MainActivity : FlutterActivity() {
    private val pickRequest = 7142
    private val speechRequest = 7143
    private val notifyPermission = 7144
    private var pickResult: MethodChannel.Result? = null
    private var speechResult: MethodChannel.Result? = null
    private var launchLink: String? = null

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        captureLink(intent)
        MethodChannel(engine.dartExecutor.binaryMessenger, "studio.creator/storage")
            .setMethodCallHandler { call, result ->
                if (call.method == "root") result.success(noBackupFilesDir.absolutePath)
                else result.notImplemented()
            }
        MethodChannel(engine.dartExecutor.binaryMessenger, "studio.creator/files")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "pick" -> {
                        pickResult = result
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "*/*"
                        }
                        startActivityForResult(intent, pickRequest)
                    }
                    "open" -> {
                        val path = call.argument<String>("path") ?: ""
                        val file = File(path)
                        if (!file.exists()) {
                            result.error("missing", "File not found", null)
                        } else {
                            val uri = Uri.fromFile(file)
                            val intent = Intent(Intent.ACTION_VIEW).apply {
                                setDataAndType(uri, contentResolver.getType(uri) ?: "*/*")
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            }
                            startActivity(intent)
                            result.success(true)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(engine.dartExecutor.binaryMessenger, "studio.creator/keystore")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "protect" -> result.success(protect(call.argument<String>("plain") ?: ""))
                        "unprotect" -> result.success(unprotect(call.argument<String>("cipher") ?: ""))
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error("keystore", e.message, null)
                }
            }
        MethodChannel(engine.dartExecutor.binaryMessenger, "studio.creator/speech")
            .setMethodCallHandler { call, result ->
                if (call.method != "listenOnce") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                if (ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO)
                    != PackageManager.PERMISSION_GRANTED
                ) {
                    ActivityCompat.requestPermissions(
                        this,
                        arrayOf(Manifest.permission.RECORD_AUDIO),
                        notifyPermission,
                    )
                }
                speechResult = result
                val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                    putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                    putExtra(RecognizerIntent.EXTRA_PROMPT, "Speak a note for Creator Agent")
                }
                try {
                    startActivityForResult(intent, speechRequest)
                } catch (e: Exception) {
                    speechResult = null
                    result.error("speech", e.message, null)
                }
            }
        MethodChannel(engine.dartExecutor.binaryMessenger, "studio.creator/notify")
            .setMethodCallHandler { call, result ->
                if (call.method != "show") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                showNotice(
                    call.argument<String>("title") ?: "Creator Agent",
                    call.argument<String>("body") ?: "",
                    call.argument<String>("deepLink") ?: "",
                )
                result.success(true)
            }
        MethodChannel(engine.dartExecutor.binaryMessenger, "studio.creator/links")
            .setMethodCallHandler { call, result ->
                if (call.method == "consume") {
                    val link = launchLink
                    launchLink = null
                    result.success(link)
                } else {
                    result.notImplemented()
                }
            }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        captureLink(intent)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == speechRequest) {
            val pending = speechResult
            speechResult = null
            val heard = data?.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS)?.firstOrNull()
            pending?.success(if (resultCode == Activity.RESULT_OK) heard else null)
            return
        }
        if (requestCode != pickRequest) return
        val pending = pickResult
        pickResult = null
        if (resultCode != Activity.RESULT_OK || data?.data == null) {
            pending?.success(null)
            return
        }
        val uri = data.data!!
        val name = uri.lastPathSegment?.substringAfterLast('/') ?: "attachment"
        val dest = File(noBackupFilesDir, "pick-$name")
        contentResolver.openInputStream(uri)?.use { input ->
            dest.outputStream().use { output -> input.copyTo(output) }
        }
        pending?.success(dest.absolutePath)
    }

    private fun captureLink(intent: Intent?) {
        val extra = intent?.getStringExtra("deepLink")
        val data = intent?.data?.toString()
        launchLink = extra ?: data
    }

    private fun showNotice(title: String, body: String, deepLink: String) {
        val manager = getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            manager.createNotificationChannel(
                NotificationChannel("creator-agent", "Creator Agent", NotificationManager.IMPORTANCE_DEFAULT),
            )
        }
        if (Build.VERSION.SDK_INT >= 33 &&
            ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS)
            != PackageManager.PERMISSION_GRANTED
        ) {
            ActivityCompat.requestPermissions(
                this,
                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                notifyPermission,
            )
        }
        val tap = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra("deepLink", deepLink)
        }
        val pending = PendingIntent.getActivity(
            this,
            deepLink.hashCode(),
            tap,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val notice = NotificationCompat.Builder(this, "creator-agent")
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(title)
            .setContentText(body.lineSequence().first())
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setContentIntent(pending)
            .setAutoCancel(true)
            .build()
        manager.notify(deepLink.hashCode(), notice)
    }

    private fun secretKey(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        val existing = store.getKey("creator-agent", null) as? SecretKey
        if (existing != null) return existing
        val gen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        gen.init(
            KeyGenParameterSpec.Builder(
                "creator-agent",
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
            )
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .build(),
        )
        return gen.generateKey()
    }

    private fun protect(plain: String): String {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, secretKey())
        val iv = cipher.iv
        val encrypted = cipher.doFinal(plain.toByteArray(Charsets.UTF_8))
        return Base64.encodeToString(iv + encrypted, Base64.NO_WRAP)
    }

    private fun unprotect(payload: String): String {
        val raw = Base64.decode(payload, Base64.NO_WRAP)
        val iv = raw.copyOfRange(0, 12)
        val encrypted = raw.copyOfRange(12, raw.size)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, secretKey(), GCMParameterSpec(128, iv))
        return String(cipher.doFinal(encrypted), Charsets.UTF_8)
    }
}
