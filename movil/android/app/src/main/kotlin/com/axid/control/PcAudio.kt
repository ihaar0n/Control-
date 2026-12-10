package com.axid.control

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString
import org.json.JSONObject
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit

/** Reproduce en el móvil lo que suena en el PC (llega por Wi-Fi en PCM de 16 bits). */
object PcAudio {
    private val client = OkHttpClient.Builder()
        .pingInterval(10, TimeUnit.SECONDS)
        .readTimeout(0, TimeUnit.MILLISECONDS)
        .build()
    private val queue = LinkedBlockingQueue<ByteArray>()
    private var ws: WebSocket? = null
    private var track: AudioTrack? = null
    private var writer: Thread? = null
    private var bytesPerSecond = 192000

    @Volatile
    private var session = 0

    @Volatile
    var playing = false
        private set

    @Volatile
    var error: String? = null
        private set

    @Synchronized
    fun start(url: String) {
        stop()
        error = null
        val id = ++session
        ws = client.newWebSocket(Request.Builder().url(url).build(), object : WebSocketListener() {
            override fun onMessage(webSocket: WebSocket, text: String) {
                if (id != session) return
                try {
                    val j = JSONObject(text)
                    setup(j.getInt("rate"), j.getInt("ch"))
                } catch (e: Exception) {
                    error = e.message
                    stop()
                }
            }

            override fun onMessage(webSocket: WebSocket, bytes: ByteString) {
                // Si se acumula más de ~0,25 s, se tira lo viejo para que no vaya con retraso.
                var queued = 0
                for (b in queue) queued += b.size
                if (queued > bytesPerSecond / 4) queue.clear()
                queue.offer(bytes.toByteArray())
            }

            override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
                if (id == session) stop()
            }

            override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
                if (id != session) return
                error = t.message ?: "Se cortó el sonido"
                stop()
            }
        })
    }

    @Synchronized
    private fun setup(rate: Int, ch: Int) {
        val mask = if (ch == 1) AudioFormat.CHANNEL_OUT_MONO else AudioFormat.CHANNEL_OUT_STEREO
        bytesPerSecond = rate * ch * 2
        val min = AudioTrack.getMinBufferSize(rate, mask, AudioFormat.ENCODING_PCM_16BIT)
        val t = AudioTrack.Builder()
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                    .build()
            )
            .setAudioFormat(
                AudioFormat.Builder()
                    .setSampleRate(rate)
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                    .setChannelMask(mask)
                    .build()
            )
            .setBufferSizeInBytes(maxOf(min * 2, bytesPerSecond / 10))
            .setTransferMode(AudioTrack.MODE_STREAM)
            .setPerformanceMode(AudioTrack.PERFORMANCE_MODE_LOW_LATENCY)
            .build()
        t.play()
        track = t
        playing = true
        writer = Thread {
            while (playing) {
                val b = try {
                    queue.poll(500, TimeUnit.MILLISECONDS)
                } catch (_: InterruptedException) {
                    break
                } ?: continue
                try {
                    track?.write(b, 0, b.size)
                } catch (_: Exception) {
                }
            }
        }.apply {
            name = "control-audio"
            priority = Thread.MAX_PRIORITY
            start()
        }
    }

    /** Lo para desde la app (y deja de hacer caso a la conexión anterior). */
    fun stopByUser() {
        session++
        stop()
    }

    @Synchronized
    fun stop() {
        playing = false
        try {
            ws?.close(1000, null)
        } catch (_: Exception) {
        }
        ws = null
        writer?.interrupt()
        writer = null
        try {
            track?.stop()
        } catch (_: Exception) {
        }
        track?.release()
        track = null
        queue.clear()
    }
}
