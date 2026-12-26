package com.controlloremoto.mobile_controller_app

import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import android.view.Surface
import android.view.WindowManager
import io.flutter.plugin.common.EventChannel
import java.util.concurrent.atomic.AtomicBoolean

/** Eventi nativi verso Dart: frame H.264 e stato della cattura. */
object PhoneHostEvents {
    @Volatile
    var sink: EventChannel.EventSink? = null

    private val mainHandler = Handler(Looper.getMainLooper())

    fun emit(event: Map<String, Any?>) {
        mainHandler.post {
            try {
                sink?.success(event)
            } catch (_: Exception) {
            }
        }
    }
}

/**
 * Cattura schermo + encoder H.264 (MediaProjection + MediaCodec surface).
 * I frame Annex-B escono verso Dart tramite l'EventChannel; SPS/PPS vengono
 * anteposti a ogni keyframe così un controller che si collega a metà stream
 * riesce a inizializzare il decoder.
 */
class ScreenShareService : Service() {
    companion object {
        const val ACTION_START = "com.controlloremoto.phone_host.START"
        const val ACTION_STOP = "com.controlloremoto.phone_host.STOP"
        const val EXTRA_RESULT_CODE = "resultCode"
        const val EXTRA_RESULT_DATA = "resultData"
        private const val CHANNEL_ID = "phone_host_capture"
        private const val NOTIF_ID = 4711
        private const val TAG = "PhoneHostCapture"
        private const val MAX_LONG_SIDE = 1280

        @Volatile
        var instance: ScreenShareService? = null

        val isRunning: Boolean
            get() = instance?.running == true

        fun requestKeyFrame() {
            instance?.requestSyncFrame()
        }

        fun setStreaming(enabled: Boolean) {
            instance?.setStreaming(enabled)
        }

        fun setBitrate(kbps: Int) {
            instance?.setBitrate(kbps)
        }

        fun stopInstance() {
            instance?.stopCaptureAndSelf()
        }
    }

    @Volatile
    private var running = false

    @Volatile
    private var streaming = false

    @Volatile
    private var bitrateBps = 3_000_000

    @Volatile
    private var frameRate = 60

    @Volatile
    private var lastOutputMs = 0L
    private val mainHandler = Handler(Looper.getMainLooper())

    @Volatile
    private var csd: ByteArray? = null

    @Volatile
    private var encoder: MediaCodec? = null

    private var mediaProjection: MediaProjection? = null
    private var projectionCallback: MediaProjection.Callback? = null
    private var virtualDisplay: VirtualDisplay? = null
    private var inputSurface: Surface? = null
    private var drainThread: Thread? = null
    private val stopping = AtomicBoolean(false)

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                stopCaptureAndSelf()
                return START_NOT_STICKY
            }
            ACTION_START -> {
                if (!running) {
                    val resultCode = intent.getIntExtra(EXTRA_RESULT_CODE, Activity.RESULT_CANCELED)
                    val data: Intent? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        intent.getParcelableExtra(EXTRA_RESULT_DATA, Intent::class.java)
                    } else {
                        @Suppress("DEPRECATION")
                        intent.getParcelableExtra(EXTRA_RESULT_DATA)
                    }
                    if (data == null) {
                        stopSelf()
                        return START_NOT_STICKY
                    }
                    startForegroundCompat()
                    startCapture(resultCode, data)
                }
            }
        }
        return START_NOT_STICKY
    }

    private fun startForegroundCompat() {
        val nm = getSystemService(NotificationManager::class.java)
        val builder: Notification.Builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                getString(R.string.screen_share_channel_name),
                NotificationManager.IMPORTANCE_LOW
            )
            channel.description = getString(R.string.screen_share_channel_description)
            nm?.createNotificationChannel(channel)
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        val openIntent = Intent(this, MainActivity::class.java)
        val piFlags = PendingIntent.FLAG_UPDATE_CURRENT or
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0
        val pending = PendingIntent.getActivity(this, 0, openIntent, piFlags)
        val notification = builder
            .setSmallIcon(applicationInfo.icon)
            .setContentTitle("InfinityRemote")
            .setContentText(getString(R.string.screen_share_active))
            .setOngoing(true)
            .setContentIntent(pending)
            .build()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(NOTIF_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION)
        } else {
            startForeground(NOTIF_ID, notification)
        }
    }

    private fun startCapture(resultCode: Int, data: Intent) {
        val mpm = getSystemService(MediaProjectionManager::class.java)
        val projection = try {
            mpm?.getMediaProjection(resultCode, data)
        } catch (e: Exception) {
            Log.e(TAG, "getMediaProjection fallito", e)
            null
        }
        if (projection == null) {
            PhoneHostEvents.emit(mapOf("type" to "error", "message" to "Permesso cattura schermo non valido"))
            PhoneHostEvents.emit(mapOf("type" to "state", "capturing" to false))
            stopSelf()
            return
        }
        mediaProjection = projection
        val cb = object : MediaProjection.Callback() {
            override fun onStop() {
                stopCaptureAndSelf()
            }
        }
        projectionCallback = cb
        try {
            // Android 14+: il callback va registrato PRIMA di createVirtualDisplay.
            projection.registerCallback(cb, Handler(Looper.getMainLooper()))
        } catch (e: Exception) {
            Log.e(TAG, "registerCallback fallito", e)
        }

        running = true
        instance = this
        if (!startEncoder(projection)) {
            PhoneHostEvents.emit(mapOf("type" to "error", "message" to "Encoder H.264 non disponibile"))
            stopCaptureAndSelf()
            return
        }
        PhoneHostEvents.emit(mapOf("type" to "state", "capturing" to true))
    }

    private fun computeCaptureSize(): Triple<Int, Int, Int> {
        val dm = resources.displayMetrics
        var sw = dm.widthPixels
        var sh = dm.heightPixels
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            try {
                val wm = getSystemService(WindowManager::class.java)
                val bounds = wm?.maximumWindowMetrics?.bounds
                if (bounds != null && bounds.width() > 0 && bounds.height() > 0) {
                    sw = bounds.width()
                    sh = bounds.height()
                }
            } catch (_: Exception) {
            }
        }
        sw = sw.coerceAtLeast(16)
        sh = sh.coerceAtLeast(16)
        val longSide = maxOf(sw, sh)
        val scale = if (longSide > MAX_LONG_SIDE) MAX_LONG_SIDE.toDouble() / longSide else 1.0
        var w = ((sw * scale).toInt() + 15) / 16 * 16
        var h = ((sh * scale).toInt() + 15) / 16 * 16
        w = w.coerceAtLeast(16)
        h = h.coerceAtLeast(16)
        val outScale = minOf(w.toDouble() / sw, h.toDouble() / sh)
        val density = (dm.densityDpi * outScale).toInt().coerceAtLeast(120)
        return Triple(w, h, density)
    }

    private fun encoderFormat(
        codec: MediaCodec, mime: String, w: Int, h: Int, tuned: Boolean
    ): MediaFormat {
        val format = MediaFormat.createVideoFormat(mime, w, h)
        format.setInteger(
            MediaFormat.KEY_COLOR_FORMAT,
            MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface
        )
        format.setInteger(MediaFormat.KEY_BIT_RATE, bitrateBps)
        format.setInteger(MediaFormat.KEY_FRAME_RATE, frameRate)
        // Il PC chiede un keyframe quando gli serve: quelli periodici (erano
        // ogni 2 s) erano solo picchi di banda, cioè piccoli scatti.
        format.setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 30)
        // A schermo fermo bastano poche ripetizioni per rifinire la qualità.
        format.setLong(MediaFormat.KEY_REPEAT_PREVIOUS_FRAME_AFTER, 100_000L)
        // Schermi a 90/120 Hz: l'encoder riceve al massimo frameRate.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            format.setFloat(MediaFormat.KEY_MAX_FPS_TO_ENCODER, frameRate.toFloat())
        }
        if (!tuned) return format
        format.setInteger(MediaFormat.KEY_PRIORITY, 0)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            format.setInteger(MediaFormat.KEY_LATENCY, 1)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            format.setInteger(MediaFormat.KEY_MAX_B_FRAMES, 0)
        }
        val caps = codec.codecInfo.getCapabilitiesForType(mime)
        val modes = caps.encoderCapabilities
        val vbr = MediaCodecInfo.EncoderCapabilities.BITRATE_MODE_VBR
        if (modes != null && modes.isBitrateModeSupported(vbr)) {
            format.setInteger(MediaFormat.KEY_BITRATE_MODE, vbr)
        }
        val high = MediaCodecInfo.CodecProfileLevel.AVCProfileHigh
        if (caps.profileLevels.any { it.profile == high }) {
            format.setInteger(MediaFormat.KEY_PROFILE, high)
            format.setInteger(
                MediaFormat.KEY_LEVEL, MediaCodecInfo.CodecProfileLevel.AVCLevel41
            )
        }
        return format
    }

    private fun startEncoder(projection: MediaProjection): Boolean {
        val (w, h, density) = computeCaptureSize()
        val mime = MediaFormat.MIMETYPE_VIDEO_AVC
        var codec: MediaCodec? = null
        var surface: Surface? = null
        try {
            var failure: Exception? = null
            // Profilo High e bassa latenza dove l'encoder li accetta (a parità
            // di qualità usa ~15% di banda in meno), altrimenti il minimo.
            for (tuned in listOf(true, false)) {
                val candidate = MediaCodec.createEncoderByType(mime)
                try {
                    candidate.configure(
                        encoderFormat(candidate, mime, w, h, tuned),
                        null, null, MediaCodec.CONFIGURE_FLAG_ENCODE
                    )
                    codec = candidate
                    break
                } catch (e: Exception) {
                    failure = e
                    candidate.release()
                }
            }
            if (codec == null) throw failure ?: IllegalStateException("encoder")
            surface = codec.createInputSurface()
            codec.start()
            val codecRef = codec
            val display = projection.createVirtualDisplay(
                "PhoneHostScreen",
                w,
                h,
                density,
                DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR,
                surface,
                null,
                null
            )
            if (display == null) {
                try {
                    codecRef.stop()
                    codecRef.release()
                    surface.release()
                } catch (_: Exception) {
                }
                return false
            }
            encoder = codecRef
            inputSurface = surface
            virtualDisplay = display
            csd = null
            drainThread = Thread({ drainLoop(codecRef, w, h) }, "PhoneHostEncoderDrain")
                .also { it.start() }
            Log.i(TAG, "Cattura avviata ${w}x${h} @ ${frameRate}fps, ${bitrateBps / 1000} kbps")
            return true
        } catch (e: Exception) {
            Log.e(TAG, "Avvio encoder fallito", e)
            try {
                codec?.release()
            } catch (_: Exception) {
            }
            try {
                surface?.release()
            } catch (_: Exception) {
            }
            return false
        }
    }

    private fun containsSps(data: ByteArray): Boolean {
        var i = 0
        while (i + 3 < data.size) {
            val sc = when {
                data[i].toInt() == 0 && data[i + 1].toInt() == 0 &&
                    data[i + 2].toInt() == 0 && data[i + 3].toInt() == 1 -> 4
                data[i].toInt() == 0 && data[i + 1].toInt() == 0 &&
                    data[i + 2].toInt() == 1 -> 3
                else -> 0
            }
            if (sc > 0) {
                if (i + sc < data.size && (data[i + sc].toInt() and 0x1F) == 7) return true
                i += sc
            } else {
                i++
            }
        }
        return false
    }

    private fun drainLoop(codec: MediaCodec, w: Int, h: Int) {
        val info = MediaCodec.BufferInfo()
        try {
            while (running && encoder === codec) {
                val idx = try {
                    codec.dequeueOutputBuffer(info, 15000)
                } catch (_: IllegalStateException) {
                    break
                }
                if (idx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    try {
                        val fmt = codec.outputFormat
                        val buf = fmt.getByteBuffer("csd-0")
                        if (buf != null) {
                            val b = ByteArray(buf.remaining())
                            buf.get(b)
                            csd = b
                        }
                    } catch (_: Exception) {
                    }
                } else if (idx >= 0) {
                    try {
                        val out = codec.getOutputBuffer(idx)
                        if (info.size > 0 && out != null) {
                            lastOutputMs = SystemClock.uptimeMillis()
                            out.position(info.offset)
                            out.limit(info.offset + info.size)
                            val data = ByteArray(info.size)
                            out.get(data)
                            val isConfig = (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) != 0
                            if (isConfig) {
                                val prev = csd
                                csd = when {
                                    prev == null || prev.isEmpty() -> data
                                    containsSps(data) -> data
                                    else -> prev + data
                                }
                            } else if (streaming) {
                                val isKey = (info.flags and MediaCodec.BUFFER_FLAG_KEY_FRAME) != 0
                                var payload = data
                                if (isKey) {
                                    val cfg = csd
                                    if (cfg != null && cfg.isNotEmpty() && !containsSps(data)) {
                                        payload = cfg + data
                                    }
                                }
                                PhoneHostEvents.emit(
                                    mapOf(
                                        "type" to "frame",
                                        "bytes" to payload,
                                        "keyframe" to isKey,
                                        "ptsUs" to info.presentationTimeUs,
                                        "width" to w,
                                        "height" to h
                                    )
                                )
                            }
                        }
                    } finally {
                        try {
                            codec.releaseOutputBuffer(idx, false)
                        } catch (_: Exception) {
                        }
                    }
                }
            }
        } catch (e: Exception) {
            Log.e(TAG, "Drain encoder terminato con errore", e)
        }
    }

    fun setStreaming(enabled: Boolean) {
        streaming = enabled
        if (enabled) requestSyncFrame()
    }

    fun requestSyncFrame() {
        val c = encoder ?: return
        try {
            val params = Bundle().apply {
                putInt(MediaCodec.PARAMETER_KEY_REQUEST_SYNC_FRAME, 0)
            }
            c.setParameters(params)
        } catch (_: Exception) {
        }
        // A schermo fermo l'encoder non riceve immagini e il keyframe non
        // uscirebbe mai: ricollegare la surface fa ridisegnare lo schermo.
        val asked = SystemClock.uptimeMillis()
        mainHandler.postDelayed({
            val display = virtualDisplay
            val surface = inputSurface
            if (running && encoder === c && lastOutputMs < asked &&
                display != null && surface != null
            ) {
                try {
                    display.surface = null
                    display.surface = surface
                } catch (_: Exception) {
                }
            }
        }, 120)
    }

    fun setBitrate(kbps: Int) {
        val bps = kbps.coerceIn(300, 8000) * 1000
        bitrateBps = bps
        val c = encoder ?: return
        try {
            val params = Bundle().apply {
                putInt(MediaCodec.PARAMETER_KEY_VIDEO_BITRATE, bps)
            }
            c.setParameters(params)
        } catch (_: Exception) {
        }
    }

    fun stopCaptureAndSelf() {
        if (!stopping.compareAndSet(false, true)) return
        running = false
        streaming = false
        val proj = mediaProjection
        mediaProjection = null
        val cb = projectionCallback
        projectionCallback = null
        if (proj != null && cb != null) {
            try {
                proj.unregisterCallback(cb)
            } catch (_: Exception) {
            }
        }
        virtualDisplay?.let {
            try {
                it.release()
            } catch (_: Exception) {
            }
        }
        virtualDisplay = null
        val codecRef = encoder
        encoder = null
        if (codecRef != null) {
            try {
                codecRef.stop()
            } catch (_: Exception) {
            }
            try {
                codecRef.release()
            } catch (_: Exception) {
            }
        }
        inputSurface?.let {
            try {
                it.release()
            } catch (_: Exception) {
            }
        }
        inputSurface = null
        try {
            drainThread?.join(600)
        } catch (_: Exception) {
        }
        drainThread = null
        if (proj != null) {
            try {
                proj.stop()
            } catch (_: Exception) {
            }
        }
        if (instance === this) instance = null
        PhoneHostEvents.emit(mapOf("type" to "state", "capturing" to false))
        try {
            @Suppress("DEPRECATION")
            stopForeground(true)
        } catch (_: Exception) {
        }
        stopSelf()
    }

    override fun onDestroy() {
        if (!stopping.get()) {
            stopCaptureAndSelf()
        }
        super.onDestroy()
    }
}
