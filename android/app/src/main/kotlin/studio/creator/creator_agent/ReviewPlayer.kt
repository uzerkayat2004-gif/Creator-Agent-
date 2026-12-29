package studio.creator.creator_agent

import android.media.MediaPlayer
import android.os.Build
import android.view.Surface
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.BasicMessageChannel
import io.flutter.plugin.common.StringCodec
import io.flutter.view.TextureRegistry
import java.io.File

/** Local review only. Match the desktop transport and expose a Flutter texture. */
class ReviewPlayer(private val engine: FlutterEngine, private val root: File) {
    private val channel = BasicMessageChannel(
        engine.dartExecutor.binaryMessenger, "studio.creator/player", StringCodec.INSTANCE
    )
    private var player: MediaPlayer? = null
    private var texture: TextureRegistry.SurfaceTextureEntry? = null
    private var surface: Surface? = null
    private var prepared = false
    private var failed = false
    private var playWhenReady = false
    private var pendingSeek: Int? = null

    init {
        channel.setMessageHandler { message, reply ->
            val answer = try {
                command(message.orEmpty().split('\t'))
            } catch (_: Exception) {
                close()
                "error"
            }
            reply.reply(answer)
        }
    }

    private fun open(path: String) {
        close()
        val file = File(path).canonicalFile
        require(file.isFile && file.path.startsWith(root.canonicalPath + File.separator))
        val entry = engine.renderer.createSurfaceTexture()
        texture = entry
        surface = Surface(entry.surfaceTexture())
        val media = MediaPlayer()
        player = media
        playWhenReady = true
        media.setSurface(surface)
        file.inputStream().use { media.setDataSource(it.fd) }
        media.setOnErrorListener { source, _, _ ->
            if (player === source) failed = true
            true
        }
        media.setOnPreparedListener { source ->
            if (player !== source) return@setOnPreparedListener
            prepared = true
            entry.surfaceTexture().setDefaultBufferSize(
                source.videoWidth.coerceAtLeast(1), source.videoHeight.coerceAtLeast(1)
            )
            pendingSeek?.let { seek(it) }
            if (playWhenReady) source.start()
        }
        media.setOnCompletionListener { source ->
            if (player === source) playWhenReady = false
        }
        media.prepareAsync()
    }

    private fun seek(ms: Int) {
        if (!prepared) {
            pendingSeek = ms
        } else if (Build.VERSION.SDK_INT >= 26) {
            player?.seekTo(ms.toLong(), MediaPlayer.SEEK_CLOSEST)
        } else {
            player?.seekTo(ms)
        }
    }

    fun pause() {
        playWhenReady = false
        if (prepared && !failed && player?.isPlaying == true) player?.pause()
    }

    private fun command(parts: List<String>): String {
        when (parts.first()) {
            "open" -> open(parts[1])
            "close" -> close()
            "pause" -> pause()
            "play" -> {
                playWhenReady = true
                if (prepared) player?.start()
            }
            "seek" -> seek(parts[1].toInt())
            "texture" -> return texture?.id()?.toString() ?: "closed"
            "state" -> {
                val media = player ?: return "closed"
                if (failed) return "0\t0\t0\t0\t0\tfailed"
                if (!prepared) return "0\t0\t0\t0\t0\tok"
                return listOf(
                    if (media.isPlaying) 1 else 0, media.currentPosition, media.duration,
                    media.videoWidth, media.videoHeight, "ok"
                ).joinToString("\t")
            }
            else -> return "unknown"
        }
        return "ok"
    }

    private fun close() {
        prepared = false
        failed = false
        playWhenReady = false
        pendingSeek = null
        player?.release()
        player = null
        surface?.release()
        surface = null
        texture?.release()
        texture = null
    }

    fun dispose() {
        channel.setMessageHandler(null)
        close()
    }
}
