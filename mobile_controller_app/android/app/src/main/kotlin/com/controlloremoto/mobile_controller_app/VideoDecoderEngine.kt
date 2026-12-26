package com.controlloremoto.mobile_controller_app

import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaCodecList
import android.media.MediaFormat
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.Process
import android.os.SystemClock
import android.util.Log
import android.view.Surface
import java.nio.ByteBuffer
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

/**
 * Decoder video su un thread proprio, con MediaCodec in modalità asincrona.
 *
 * Il frame viene mostrato appena il decoder lo restituisce, non quando arriva
 * quello dopo, e nessuna attesa cade sul thread dell'interfaccia. Dopo una
 * perdita di rete il decoder resta vivo: un keyframe basta a ripartire, mentre
 * ricrearlo fermava il video per ~100 ms ogni volta.
 */
class VideoDecoderEngine {
    companion object {
        private const val TAG = "VideoDecoderEngine"
        /** Serve un keyframe: il frame non è stato accettato. */
        const val NEED_KEYFRAME = -1
        /**
         * Il decoder non tiene il passo: serve un keyframe e meno carico.
         * Se la sua velocità è nota il valore è -100 - fps.
         */
        const val OVERLOADED = -2
        // Oltre questo arretrato il video è già in ritardo di un terzo di
        // secondo: si riparte da un keyframe invece di trascinarselo.
        private const val MAX_BACKLOG = 20
        // All'avvio i frame aspettano che il decoder si apra (100-900 ms): non
        // è lentezza, li smaltisce subito dopo.
        private const val MAX_STARTUP_BACKLOG = 90
        private const val STARTUP_GRACE_MS = 1500L

        fun findDecoder(mime: String): MediaCodecInfo? {
            var software: MediaCodecInfo? = null
            var plain: MediaCodecInfo? = null
            for (info in MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos) {
                if (info.isEncoder) continue
                if (info.supportedTypes.none { it.equals(mime, ignoreCase = true) }) continue
                if (!isHardware(info)) {
                    if (software == null) software = info
                    continue
                }
                // Molti Snapdragon espongono un secondo decoder ".low_latency".
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R &&
                    info.getCapabilitiesForType(mime).isFeatureSupported(
                        MediaCodecInfo.CodecCapabilities.FEATURE_LowLatency
                    )
                ) {
                    return info
                }
                if (plain == null) plain = info
            }
            return plain ?: software
        }

        fun isHardware(info: MediaCodecInfo): Boolean =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                info.isHardwareAccelerated
            } else {
                !info.name.startsWith("OMX.google.", ignoreCase = true) &&
                    !info.name.startsWith("c2.android.", ignoreCase = true)
            }
    }

    private class Input(val data: ByteArray, val ptsUs: Long, val keyframe: Boolean)

    private val thread = HandlerThread("video-decoder", Process.THREAD_PRIORITY_URGENT_DISPLAY)
        .apply { start() }
    private val handler = Handler(thread.looper)

    // Stato condiviso con il thread dell'interfaccia.
    private val backlog = AtomicInteger()
    private val rendered = AtomicInteger()
    @Volatile private var needsKeyframe = true
    /** Fino a quando l'arretrato è quello dell'apertura (uptimeMillis). */
    @Volatile private var startupUntilMs = 0L
    @Volatile private var measuredFps = 0
    @Volatile var running = false
        private set

    // Solo thread del decoder.
    private var codec: MediaCodec? = null
    private val pending = ArrayDeque<Input>()
    private val freeInputs = ArrayDeque<Int>()
    private val pacer = FramePacer()
    private var lastPtsUs = Long.MIN_VALUE
    /** Cambia a ogni flush: i buffer consegnati prima non valgono più. */
    private var generation = 0
    private var flushing = false
    private var busySinceMs = 0L
    private var busyOutputs = 0

    /** (Ri)configura per un nuovo formato. I frame inviati dopo si accodano. */
    fun configure(mime: String, width: Int, height: Int, csd: List<ByteArray>?, surface: Surface) {
        running = true
        needsKeyframe = true
        startupUntilMs = Long.MAX_VALUE
        handler.post {
            releaseCodec()
            try {
                open(mime, width, height, csd, surface)
                startupUntilMs = SystemClock.uptimeMillis() + STARTUP_GRACE_MS
            } catch (e: Exception) {
                Log.e(TAG, "configurazione fallita", e)
                releaseCodec()
                running = false
            }
        }
    }

    /**
     * Accoda un frame. Ritorna quanti frame sono andati a schermo dall'ultima
     * chiamata, oppure [NEED_KEYFRAME] / [OVERLOADED].
     */
    fun submit(data: ByteArray, ptsUs: Long, keyframe: Boolean): Int {
        if (!running) return NEED_KEYFRAME
        if (needsKeyframe && !keyframe) return NEED_KEYFRAME
        val limit = if (SystemClock.uptimeMillis() < startupUntilMs) {
            MAX_STARTUP_BACKLOG
        } else {
            MAX_BACKLOG
        }
        if (backlog.get() >= limit) {
            needsKeyframe = true
            val fps = measuredFps
            handler.post { flushCodec() }
            return if (fps > 0) -100 - fps else OVERLOADED
        }
        needsKeyframe = false
        backlog.incrementAndGet()
        handler.post {
            pending.addLast(Input(data, ptsUs, keyframe))
            feed()
        }
        return rendered.getAndSet(0)
    }

    /** Rilascia il decoder e attende: dopo, la surface non è più in uso. */
    fun stop() {
        running = false
        needsKeyframe = true
        val done = CountDownLatch(1)
        handler.post {
            releaseCodec()
            done.countDown()
        }
        done.await(800, TimeUnit.MILLISECONDS)
    }

    fun quit() {
        stop()
        thread.quitSafely()
    }

    private fun open(
        mime: String, width: Int, height: Int, csd: List<ByteArray>?, surface: Surface
    ) {
        val info = findDecoder(mime)
        // Le opzioni dei singoli produttori dimezzano la latenza dove esistono,
        // ma qualche driver rifiuta la configurazione: allora si va senza.
        var failure: Exception? = null
        for (vendorOptions in listOf(true, false)) {
            val candidate = if (info != null) {
                MediaCodec.createByCodecName(info.name)
            } else {
                MediaCodec.createDecoderByType(mime)
            }
            try {
                candidate.setCallback(callback, handler)
                candidate.configure(
                    buildFormat(mime, width, height, csd, vendorOptions), surface, null, 0
                )
                codec = candidate
                candidate.start()
                Log.i(TAG, "decoder ${candidate.name} ${width}x$height vendor=$vendorOptions")
                return
            } catch (e: Exception) {
                failure = e
                codec = null
                try {
                    candidate.release()
                } catch (_: Exception) {
                }
            }
        }
        throw failure ?: IllegalStateException("decoder non disponibile")
    }

    private fun buildFormat(
        mime: String, width: Int, height: Int, csd: List<ByteArray>?, vendorOptions: Boolean
    ): MediaFormat {
        val format = MediaFormat.createVideoFormat(mime, width, height)
        // Un messaggio del trasporto non supera ~300 KB.
        format.setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, maxOf(512 * 1024, width * height / 2))
        format.setInteger(MediaFormat.KEY_PRIORITY, 0)
        // Più alta degli fps reali: tiene alta la frequenza del decoder, che
        // altrimenti finisce ogni frame "giusto in tempo".
        format.setInteger(MediaFormat.KEY_OPERATING_RATE, 120)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            format.setInteger(MediaFormat.KEY_LOW_LATENCY, 1)
        }
        if (vendorOptions) {
            for (key in listOf(
                "vendor.qti-ext-dec-low-latency.enable", // Qualcomm
                "vendor.qti-ext-dec-picture-order.enable",
                "vendor.rtc-ext-dec-low-latency.enable", // Exynos
                "vendor.low-latency.enable", // Amlogic
                "vendor.hisi-ext-low-latency-video-dec.video-scene-for-low-latency-req",
                "vdec-lowlatency", // MediaTek
            )) {
                format.setInteger(key, 1)
            }
        }
        csd?.forEachIndexed { index, bytes ->
            format.setByteBuffer("csd-$index", ByteBuffer.wrap(bytes))
        }
        return format
    }

    private val callback = object : MediaCodec.Callback() {
        override fun onInputBufferAvailable(mc: MediaCodec, index: Int) {
            if (mc !== codec || flushing) return
            freeInputs.addLast(index)
            feed()
        }

        override fun onOutputBufferAvailable(
            mc: MediaCodec, index: Int, info: MediaCodec.BufferInfo
        ) {
            if (mc !== codec || flushing) return
            measureOutput()
            val show = info.size > 0 &&
                (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) == 0
            if (!show) {
                releaseOutput(mc, index, false)
                return
            }
            val nowUs = SystemClock.elapsedRealtimeNanos() / 1000
            val waitMs = (pacer.onFrame(info.presentationTimeUs, nowUs) - nowUs + 500) / 1000
            if (waitMs <= 0) {
                releaseOutput(mc, index, true)
            } else {
                val issued = generation
                handler.postDelayed({
                    if (issued == generation) releaseOutput(mc, index, true)
                }, waitMs)
            }
        }

        override fun onOutputFormatChanged(mc: MediaCodec, format: MediaFormat) {
            // Le dimensioni riportate possono includere padding: la surface è
            // già dimensionata prima di collegarla al codec.
        }

        override fun onError(mc: MediaCodec, e: MediaCodec.CodecException) {
            if (mc !== codec) return
            fail(e)
        }
    }

    private fun releaseOutput(mc: MediaCodec, index: Int, show: Boolean) {
        if (mc !== codec) return
        try {
            mc.releaseOutputBuffer(index, show)
            if (show) rendered.incrementAndGet()
        } catch (e: IllegalStateException) {
            fail(e)
        }
    }

    /** Velocità del decoder quando ha sempre lavoro in attesa. */
    private fun measureOutput() {
        val now = SystemClock.uptimeMillis()
        // Mentre si scalda il decoder è lento: non dice quanto regge davvero.
        if (pending.isEmpty() || now < startupUntilMs) {
            busySinceMs = 0
            return
        }
        if (busySinceMs == 0L) {
            busySinceMs = now
            busyOutputs = 0
            return
        }
        busyOutputs++
        val elapsed = now - busySinceMs
        if (busyOutputs >= 8 && elapsed > 0) {
            measuredFps = (busyOutputs * 1000L / elapsed).toInt().coerceIn(1, 240)
        }
    }

    /**
     * Butta l'arretrato, anche quello già dentro al decoder: altrimenti il
     * keyframe nuovo aspetterebbe dietro a frame ormai inutili.
     */
    private fun flushCodec() {
        dropPending()
        val mc = codec ?: return
        if (flushing) return
        try {
            mc.flush()
        } catch (e: IllegalStateException) {
            fail(e)
            return
        }
        generation++
        flushing = true
        freeInputs.clear()
        pacer.reset()
        busySinceMs = 0
        measuredFps = 0
        lastPtsUs = Long.MIN_VALUE
        // Le notifiche già in coda sul thread si riferiscono a buffer non più
        // validi: passano (ignorate) prima di questo messaggio.
        handler.post {
            flushing = false
            if (mc === codec) {
                try {
                    mc.start()
                } catch (e: IllegalStateException) {
                    fail(e)
                }
            }
        }
    }

    private fun feed() {
        val mc = codec ?: return
        // Recuperando un arretrato si parte dall'ultimo keyframe: quello che
        // viene prima è già vecchio.
        if (pending.size > 2) {
            val last = pending.indexOfLast { it.keyframe }
            repeat(last.coerceAtLeast(0)) {
                pending.removeFirst()
                backlog.decrementAndGet()
            }
        }
        try {
            while (pending.isNotEmpty() && freeInputs.isNotEmpty()) {
                val input = pending.removeFirst()
                backlog.decrementAndGet()
                val index = freeInputs.removeFirst()
                val buffer = mc.getInputBuffer(index)
                if (buffer == null || input.data.size > buffer.capacity()) {
                    // L'indice va sempre restituito, altrimenti i buffer di
                    // ingresso si esauriscono e il decoder si blocca.
                    mc.queueInputBuffer(index, 0, 0, 0, 0)
                    needsKeyframe = true
                    dropPending()
                    return
                }
                buffer.clear()
                buffer.put(input.data)
                // Tempi sempre crescenti anche se l'orologio del PC arretra.
                val pts = if (input.ptsUs > lastPtsUs || input.ptsUs < lastPtsUs - 1_000_000) {
                    input.ptsUs
                } else {
                    lastPtsUs + 1
                }
                lastPtsUs = pts
                mc.queueInputBuffer(
                    index, 0, input.data.size, pts,
                    if (input.keyframe) MediaCodec.BUFFER_FLAG_KEY_FRAME else 0
                )
            }
            // Arretrato dell'apertura smaltito: da qui valgono i limiti normali.
            if (pending.isEmpty() && startupUntilMs != Long.MAX_VALUE) startupUntilMs = 0
        } catch (e: IllegalStateException) {
            fail(e)
        }
    }

    private fun fail(e: Exception) {
        Log.w(TAG, "decoder in errore: riparto dal prossimo keyframe", e)
        running = false
        needsKeyframe = true
        releaseCodec()
    }

    private fun dropPending() {
        backlog.addAndGet(-pending.size)
        pending.clear()
    }

    private fun releaseCodec() {
        val old = codec
        codec = null
        generation++
        flushing = false
        busySinceMs = 0
        measuredFps = 0
        dropPending()
        freeInputs.clear()
        pacer.reset()
        lastPtsUs = Long.MIN_VALUE
        if (old == null) return
        try {
            old.stop()
        } catch (_: Exception) {
        }
        try {
            old.release()
        } catch (_: Exception) {
        }
    }
}
