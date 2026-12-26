package com.controlloremoto.mobile_controller_app

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioTrack
import android.media.MediaCodec
import android.media.MediaFormat
import java.nio.ByteBuffer
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit

/**
 * Riproduce l'audio del PC.
 *
 * Il PC manda frame AAC in ADTS, cioè con un piccolo header di 7 byte davanti
 * a ogni frame. MediaCodec vuole il frame AAC puro, quindi l'header si toglie
 * qui. L'output PCM va in un AudioTrack: il decoder e la scrittura girano su
 * un thread dedicato, così il thread grafico di Flutter non si blocca.
 * Stessa struttura dei player open source Android per RTSP/WebRTC.
 */
class PcAudioPlayer {
    companion object {
        private const val RATE = 48000
        private const val CHANNELS = 2
        private const val MAX_QUEUE = 80
        // Un frame AAC dura ~21 ms. Dopo un blocco della rete gli arretrati
        // arrivano tutti insieme: senza un tetto l'audio resterebbe indietro
        // rispetto al video per tutta la sessione.
        private const val LATE_FRAMES = 12
        private const val KEEP_FRAMES = 4
        // AudioSpecificConfig: AAC-LC (2), 48 kHz (indice 3), stereo (2).
        private val AAC_LC_48K_STEREO = byteArrayOf(0x11, 0x90.toByte())
    }

    private val queue = LinkedBlockingQueue<Pair<ByteArray, Long>>(MAX_QUEUE)
    private val lock = Any()

    @Volatile
    private var running = false

    @Volatile
    private var track: AudioTrack? = null

    private var thread: Thread? = null

    fun start() {
        synchronized(lock) {
            if (running) return
            queue.clear()
            running = true
            thread = Thread({ loop() }, "PcAudioPlayer").also { it.start() }
        }
    }

    fun enqueue(adts: ByteArray, ptsUs: Long) {
        if (!running || adts.size < 8) return
        if (!queue.offer(adts to ptsUs)) {
            // Il decoder è in ritardo: si butta il frame più vecchio, non quello
            // nuovo. L'audio resta continuo e non accumula secondi di ritardo.
            queue.poll()
            queue.offer(adts to ptsUs)
        }
    }

    fun stop() {
        val t: Thread?
        synchronized(lock) {
            running = false
            t = thread
            thread = null
        }
        t?.interrupt()
        try {
            t?.join(1000)
        } catch (_: InterruptedException) {
        }
        queue.clear()
    }

    private fun loop() {
        var codec: MediaCodec? = null
        try {
            val c = MediaCodec.createDecoderByType(MediaFormat.MIMETYPE_AUDIO_AAC)
            val format = MediaFormat.createAudioFormat(
                MediaFormat.MIMETYPE_AUDIO_AAC, RATE, CHANNELS
            )
            format.setByteBuffer("csd-0", ByteBuffer.wrap(AAC_LC_48K_STEREO))
            c.configure(format, null, null, 0)
            c.start()
            codec = c

            createTrack(RATE, CHANNELS)
            val info = MediaCodec.BufferInfo()

            while (running) {
                if (queue.size > LATE_FRAMES) {
                    while (queue.size > KEEP_FRAMES) queue.poll()
                }
                val item = queue.poll(100, TimeUnit.MILLISECONDS)
                if (item != null) feed(c, item.first, item.second)
                drain(c, info)
            }
        } catch (_: Exception) {
            // Dispositivo audio occupato o codec assente: l'audio resta muto,
            // il video continua.
        } finally {
            try {
                codec?.stop()
            } catch (_: Exception) {
            }
            try {
                codec?.release()
            } catch (_: Exception) {
            }
            releaseTrack()
            // Se il loop esce (errore o fermata), start() deve poter ripartire.
            synchronized(lock) {
                if (thread === Thread.currentThread()) {
                    running = false
                    thread = null
                }
            }
        }
    }

    private fun feed(codec: MediaCodec, adts: ByteArray, ptsUs: Long) {
        val header = adtsHeaderSize(adts)
        if (header <= 0 || adts.size <= header) return
        val index = codec.dequeueInputBuffer(10_000)
        if (index < 0) return
        val buffer = codec.getInputBuffer(index)
        if (buffer == null) {
            // L'indice va sempre restituito al codec, altrimenti i buffer di
            // ingresso si esauriscono e l'audio si blocca.
            codec.queueInputBuffer(index, 0, 0, ptsUs, 0)
            return
        }
        buffer.clear()
        buffer.put(adts, header, adts.size - header)
        codec.queueInputBuffer(index, 0, adts.size - header, ptsUs, 0)
    }

    private fun drain(codec: MediaCodec, info: MediaCodec.BufferInfo) {
        while (true) {
            val index = codec.dequeueOutputBuffer(info, 0)
            when {
                index >= 0 -> {
                    if (info.size > 0) {
                        val buffer = codec.getOutputBuffer(index)
                        val out = track
                        if (buffer != null && out != null) {
                            buffer.position(info.offset)
                            buffer.limit(info.offset + info.size)
                            try {
                                out.write(buffer, info.size, AudioTrack.WRITE_BLOCKING)
                            } catch (_: Exception) {
                            }
                        }
                    }
                    codec.releaseOutputBuffer(index, false)
                }
                index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                    val outFormat = codec.outputFormat
                    createTrack(
                        outFormat.getInteger(MediaFormat.KEY_SAMPLE_RATE),
                        outFormat.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                    )
                }
                else -> return
            }
        }
    }

    private fun createTrack(sampleRate: Int, channels: Int) {
        releaseTrack()
        if (sampleRate <= 0 || channels <= 0) return
        val mask = if (channels >= 2) {
            AudioFormat.CHANNEL_OUT_STEREO
        } else {
            AudioFormat.CHANNEL_OUT_MONO
        }
        val minBuffer = AudioTrack.getMinBufferSize(
            sampleRate, mask, AudioFormat.ENCODING_PCM_16BIT
        )
        if (minBuffer <= 0) return

        val attributes = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_MEDIA)
            .setContentType(AudioAttributes.CONTENT_TYPE_MOVIE)
            .build()
        val format = AudioFormat.Builder()
            .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
            .setSampleRate(sampleRate)
            .setChannelMask(mask)
            .build()
        val out = AudioTrack(
            attributes,
            format,
            maxOf(minBuffer * 2, 8192),
            AudioTrack.MODE_STREAM,
            AudioManager.AUDIO_SESSION_ID_GENERATE
        )
        out.play()
        track = out
    }

    private fun releaseTrack() {
        val out = track
        track = null
        try {
            out?.pause()
        } catch (_: Exception) {
        }
        try {
            out?.flush()
        } catch (_: Exception) {
        }
        try {
            out?.release()
        } catch (_: Exception) {
        }
    }

    private fun adtsHeaderSize(data: ByteArray): Int {
        if (data.size < 7) return 0
        if ((data[0].toInt() and 0xFF) != 0xFF ||
            (data[1].toInt() and 0xF0) != 0xF0
        ) {
            return 0
        }
        return if ((data[1].toInt() and 0x01) != 0) 7 else 9
    }
}
