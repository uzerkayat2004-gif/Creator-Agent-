package studio.creator.creator_agent

import android.Manifest
import android.app.Activity
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Intent
import android.content.Context
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.AudioTrack
import android.media.MediaRecorder
import android.media.audiofx.AcousticEchoCanceler
import android.media.audiofx.NoiseSuppressor
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.os.Handler
import android.os.Looper
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.util.Base64
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.EventChannel
import java.io.File
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

class MainActivity : FlutterActivity() {
    private var reviewPlayer: ReviewPlayer? = null
    private val pickRequest = 7142
    private val speechRequest = 7143
    private val notifyPermission = 7144
    private var pickResult: MethodChannel.Result? = null
    private var speechResult: MethodChannel.Result? = null
    private var launchLink: String? = null
    private val callPermission = 7145
    private val main = Handler(Looper.getMainLooper())
    private var callChannel: MethodChannel? = null
    private var callStart: MethodChannel.Result? = null
    private var recognizer: SpeechRecognizer? = null
    private var recognizerFailures = 0
    private var voice: TextToSpeech? = null
    private var spoken: MethodChannel.Result? = null
    private val audioPermission = 7146
    private var audioStart: MethodChannel.Result? = null
    private var audioSink: EventChannel.EventSink? = null
    private var audioRecord: AudioRecord? = null
    private var audioTrack: AudioTrack? = null
    private var audioThread: Thread? = null
    private var audioManager: AudioManager? = null
    private var previousAudioMode = AudioManager.MODE_NORMAL
    private var audioRate = 16000
    private var echoCanceler: AcousticEchoCanceler? = null
    private var noiseSuppressor: NoiseSuppressor? = null

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        reviewPlayer = ReviewPlayer(engine, File(noBackupFilesDir, "Outputs"))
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
        callChannel = MethodChannel(engine.dartExecutor.binaryMessenger, "studio.creator/call").apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "listen" -> startCall(result)
                    "stopListening" -> {
                        stopCall()
                        result.success(null)
                    }
                    "speak" -> speak(call.arguments as? String ?: "", result)
                    "hush" -> {
                        voice?.stop()
                        finishSpeech()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }
        MethodChannel(engine.dartExecutor.binaryMessenger, "studio.creator/audio")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "startCapture" -> startAudioCapture(result)
                    "stopCapture" -> { stopAudioCapture(); result.success(null) }
                    "play" -> { playAudio(call.arguments as? ByteArray ?: byteArrayOf()); result.success(null) }
                    "flush" -> { flushAudio(); result.success(null) }
                    "setPlaybackRate" -> {
                        audioRate = call.arguments as? Int ?: 16000
                        releaseAudioTrack()
                        result.success(null)
                    }
                    "close" -> { closeAudio(); result.success(null) }
                    else -> result.notImplemented()
                }
            }
        EventChannel(engine.dartExecutor.binaryMessenger, "studio.creator/audio/capture")
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) { audioSink = events }
                override fun onCancel(arguments: Any?) { audioSink = null }
            })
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

    private fun startCall(result: MethodChannel.Result) {
        if (!SpeechRecognizer.isRecognitionAvailable(this)) {
            result.error("speech", "No speech recognition", null)
            return
        }
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO)
            != PackageManager.PERMISSION_GRANTED
        ) {
            callStart?.success(false)
            callStart = result
            ActivityCompat.requestPermissions(this, arrayOf(Manifest.permission.RECORD_AUDIO), callPermission)
            return
        }
        stopCall()
        recognizerFailures = 0
        recognizer = SpeechRecognizer.createSpeechRecognizer(this).also { own ->
            own.setRecognitionListener(object : RecognitionListener {
                override fun onResults(results: Bundle?) {
                    if (recognizer !== own) return
                    recognizerFailures = 0
                    results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull()
                        ?.let { callChannel?.invokeMethod("phrase", it) }
                    listenAgain(own, 150)
                }

                override fun onError(error: Int) {
                    if (recognizer !== own) return
                    val silence = error == SpeechRecognizer.ERROR_NO_MATCH ||
                        error == SpeechRecognizer.ERROR_SPEECH_TIMEOUT
                    if (!silence && ++recognizerFailures > 3) {
                        stopCall()
                        callChannel?.invokeMethod("dropped", null)
                    } else {
                        listenAgain(own, if (silence) 200 else 800)
                    }
                }

                override fun onReadyForSpeech(params: Bundle?) {}
                override fun onBeginningOfSpeech() {}
                override fun onRmsChanged(rmsdB: Float) {}
                override fun onBufferReceived(buffer: ByteArray?) {}
                override fun onEndOfSpeech() {}
                override fun onPartialResults(partialResults: Bundle?) {}
                override fun onEvent(eventType: Int, params: Bundle?) {}
            })
            listenAgain(own, 0)
        }
        result.success(true)
    }

    private fun startAudioCapture(result: MethodChannel.Result) {
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            audioStart = result
            ActivityCompat.requestPermissions(this, arrayOf(Manifest.permission.RECORD_AUDIO), audioPermission)
            return
        }
        stopAudioCapture()
        try {
            audioManager = getSystemService(Context.AUDIO_SERVICE) as AudioManager
            previousAudioMode = audioManager?.mode ?: AudioManager.MODE_NORMAL
            audioManager?.mode = AudioManager.MODE_IN_COMMUNICATION
            val min = AudioRecord.getMinBufferSize(16000, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
            val record = AudioRecord(MediaRecorder.AudioSource.VOICE_COMMUNICATION, 16000,
                AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT, maxOf(min, 6400))
            if (record.state != AudioRecord.STATE_INITIALIZED) {
                record.release()
                result.success(false)
                return
            }
            audioRecord = record
            if (AcousticEchoCanceler.isAvailable()) echoCanceler = AcousticEchoCanceler.create(record.audioSessionId)?.also { it.enabled = true }
            if (NoiseSuppressor.isAvailable()) noiseSuppressor = NoiseSuppressor.create(record.audioSessionId)?.also { it.enabled = true }
            record.startRecording()
            val running = record
            audioThread = Thread {
                val buffer = ByteArray(3200)
                while (audioRecord === running) {
                    val count = running.read(buffer, 0, buffer.size)
                    if (count > 0) {
                        val chunk = buffer.copyOf(count)
                        main.post { if (audioRecord === running) audioSink?.success(chunk) }
                    }
                }
            }.apply { name = "creator-call-audio"; start() }
            result.success(true)
        } catch (_: Exception) {
            closeAudio()
            result.success(false)
        }
    }

    private fun stopAudioCapture() {
        val record = audioRecord
        audioRecord = null
        try { record?.stop() } catch (_: Exception) { }
        record?.release()
        audioThread = null
        echoCanceler?.release()
        noiseSuppressor?.release()
        echoCanceler = null
        noiseSuppressor = null
    }

    private fun playAudio(bytes: ByteArray) {
        if (bytes.isEmpty()) return
        try {
            val track = audioTrack ?: run {
                val min = AudioTrack.getMinBufferSize(audioRate, AudioFormat.CHANNEL_OUT_MONO, AudioFormat.ENCODING_PCM_16BIT)
                AudioTrack.Builder()
                    .setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build())
                    .setAudioFormat(AudioFormat.Builder().setSampleRate(audioRate).setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                        .setEncoding(AudioFormat.ENCODING_PCM_16BIT).build())
                    .setBufferSizeInBytes(maxOf(min, 6400))
                    .setTransferMode(AudioTrack.MODE_STREAM).build()
                    .also { audioTrack = it; it.play() }
            }
            track.write(bytes, 0, bytes.size)
        } catch (_: Exception) { }
    }

    private fun flushAudio() {
        audioTrack?.let { try { it.pause(); it.flush(); it.play() } catch (_: Exception) { } }
    }

    private fun releaseAudioTrack() {
        audioTrack?.let { try { it.stop() } catch (_: Exception) { }; it.release() }
        audioTrack = null
    }

    private fun closeAudio() {
        stopAudioCapture()
        releaseAudioTrack()
        audioManager?.mode = previousAudioMode
        audioManager = null
    }

    private fun listenAgain(own: SpeechRecognizer, delay: Long) {
        main.postDelayed({
            if (recognizer === own) {
                own.startListening(
                    Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).putExtra(
                        RecognizerIntent.EXTRA_LANGUAGE_MODEL,
                        RecognizerIntent.LANGUAGE_MODEL_FREE_FORM,
                    ),
                )
            }
        }, delay)
    }

    private fun stopCall() {
        val own = recognizer
        recognizer = null
        own?.cancel()
        own?.destroy()
    }

    private fun speak(text: String, result: MethodChannel.Result) {
        finishSpeech()
        spoken = result
        val ready = voice
        if (ready != null) {
            say(ready, text)
            return
        }
        voice = TextToSpeech(this) { status ->
            val made = voice
            if (status != TextToSpeech.SUCCESS || made == null) {
                voice = null
                finishSpeech()
            } else {
                made.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                    override fun onStart(id: String?) {}
                    override fun onDone(id: String?) = main.post { finishSpeech(id) }.let {}

                    @Deprecated("Deprecated in Java")
                    override fun onError(id: String?) = main.post { finishSpeech(id) }.let {}
                })
                if (spoken === result) say(made, text)
            }
        }
    }

    private var utterance = 0

    private fun say(engine: TextToSpeech, text: String) {
        utterance += 1
        if (engine.speak(text, TextToSpeech.QUEUE_FLUSH, null, "$utterance") != TextToSpeech.SUCCESS) finishSpeech()
    }

    private fun finishSpeech(id: String? = null) {
        if (id != null && id != "$utterance") return
        val done = spoken
        spoken = null
        done?.success(null)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == audioPermission) {
            val pendingAudio = audioStart ?: return
            audioStart = null
            if (grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED) startAudioCapture(pendingAudio)
            else pendingAudio.success(false)
            return
        }
        if (requestCode != callPermission) return
        val pending = callStart ?: return
        callStart = null
        if (grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED) startCall(pending) else pending.success(false)
    }

    // The microphone never stays on while the app is out of sight.
    override fun onStop() {
        reviewPlayer?.pause()
        super.onStop()
        if (recognizer != null) {
            stopCall()
            voice?.stop()
            finishSpeech()
            callChannel?.invokeMethod("dropped", null)
        }
    }

    override fun onDestroy() {
        reviewPlayer?.dispose()
        stopCall()
        closeAudio()
        voice?.shutdown()
        voice = null
        super.onDestroy()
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
