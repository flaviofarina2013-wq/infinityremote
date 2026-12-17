package com.controlloremoto.mobile_controller_app

import android.app.Activity
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaCodecList
import android.media.MediaFormat
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.provider.Settings
import android.view.Surface
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "com.remotecontrol/video_decoder"
        private const val AUDIO_CHANNEL = "com.remotecontrol/audio_player"
        private const val PHONE_HOST_CHANNEL = "com.remotecontrol/phone_host"
        private const val PHONE_HOST_EVENTS = "com.remotecontrol/phone_host_events"
        private const val REQ_MEDIA_PROJECTION = 4701
        private const val CODEC_VP9 = 1
        private const val CODEC_AV1 = 2
        private const val CODEC_H264 = 3
        private const val CODEC_H265 = 4
        private const val MIME_VP9 = MediaFormat.MIMETYPE_VIDEO_VP9
        private const val MIME_AV1 = "video/av01"
        private const val MIME_H264 = MediaFormat.MIMETYPE_VIDEO_AVC
        private const val MIME_H265 = MediaFormat.MIMETYPE_VIDEO_HEVC
    }

    private fun mimeFor(codecType: Int): String = when (codecType) {
        CODEC_AV1 -> MIME_AV1
        CODEC_H264 -> MIME_H264
        CODEC_H265 -> MIME_H265
        else -> MIME_VP9
    }

    private val audioPlayer = PcAudioPlayer()
    private var surfaceProducer: TextureRegistry.SurfaceProducer? = null
    private var mediaCodec: MediaCodec? = null
    private var currentCodecType: Int = 0
    private var currentWidth: Int = 0
    private var currentHeight: Int = 0
    private var lastCsd: List<ByteArray>? = null
    // Un decoder appena creato (anche dopo il ritorno della surface) può
    // partire solo da un keyframe.
    private var needsKeyframe: Boolean = true
    private val bufferInfo = MediaCodec.BufferInfo()
    private val codecLock = Any()
    private var pendingProjectionResult: MethodChannel.Result? = null
    private var hostEventsSink: EventChannel.EventSink? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call: MethodCall, result: MethodChannel.Result ->
                when (call.method) {
                    "initialize" -> handleInitialize(flutterEngine, result)
                    "configure" -> handleConfigure(call, result)
                    "decodeFrame" -> handleDecodeFrame(call, result)
                    "isCodecSupported" -> handleIsCodecSupported(call, result)
                    "reset" -> handleReset(result)
                    "dispose" -> handleDispose(result)
                    else -> result.notImplemented()
                }
            }

        // Audio del PC: MediaCodec AAC + AudioTrack in un thread dedicato.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, AUDIO_CHANNEL)
            .setMethodCallHandler { call: MethodCall, result: MethodChannel.Result ->
                when (call.method) {
                    "start" -> {
                        audioPlayer.start()
                        result.success(true)
                    }
                    "frame" -> {
                        val payload = call.argument<ByteArray>("payload")
                        val ptsUs = (call.argument<Number>("ptsUs") ?: 0L).toLong()
                        if (payload != null) audioPlayer.enqueue(payload, ptsUs)
                        result.success(true)
                    }
                    "stop" -> {
                        audioPlayer.stop()
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }

        // Telefono come host: eventi frame/stato verso Dart.
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, PHONE_HOST_EVENTS)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    hostEventsSink = events
                    PhoneHostEvents.sink = events
                    events?.success(
                        mapOf("type" to "state", "capturing" to ScreenShareService.isRunning)
                    )
                }

                override fun onCancel(arguments: Any?) {
                    if (hostEventsSink === PhoneHostEvents.sink) PhoneHostEvents.sink = null
                    hostEventsSink = null
                }
            })

        // Telefono come host: richiesta cattura, accessibilità, input, clipboard.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, PHONE_HOST_CHANNEL)
            .setMethodCallHandler { call: MethodCall, result: MethodChannel.Result ->
                when (call.method) {
                    "requestCapture" -> requestScreenCapture(result)
                    "stopCapture" -> {
                        ScreenShareService.stopInstance()
                        result.success(true)
                    }
                    "isCapturing" -> result.success(ScreenShareService.isRunning)
                    "isAccessibilityEnabled" -> result.success(isAccessibilityEnabled())
                    "openAccessibilitySettings" -> {
                        try {
                            startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("SETTINGS_ERROR", e.message, null)
                        }
                    }
                    "setClipboard" -> {
                        val text = call.argument<String>("text") ?: ""
                        try {
                            val cm = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                            cm.setPrimaryClip(ClipData.newPlainText("remote", text))
                            result.success(true)
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    }
                    "getClipboard" -> {
                        val text = try {
                            val cm = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                            cm.primaryClip?.getItemAt(0)?.coerceToText(this)?.toString() ?: ""
                        } catch (_: Exception) {
                            ""
                        }
                        result.success(text)
                    }
                    "requestKeyframe" -> {
                        ScreenShareService.requestKeyFrame()
                        result.success(true)
                    }
                    "setStreaming" -> {
                        ScreenShareService.setStreaming(call.argument<Boolean>("enabled") ?: false)
                        result.success(true)
                    }
                    "setBitrate" -> {
                        ScreenShareService.setBitrate(call.argument<Int>("kbps") ?: 3000)
                        result.success(true)
                    }
                    "sendInput" -> {
                        handlePhoneInput(call)
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun requestScreenCapture(result: MethodChannel.Result) {
        if (pendingProjectionResult != null) {
            result.error("BUSY", "Richiesta di cattura già in corso", null)
            return
        }
        val mpm = getSystemService(Context.MEDIA_PROJECTION_SERVICE) as? MediaProjectionManager
        if (mpm == null) {
            result.error("NO_SERVICE", "MediaProjection non disponibile", null)
            return
        }
        pendingProjectionResult = result
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(mpm.createScreenCaptureIntent(), REQ_MEDIA_PROJECTION)
        } catch (e: Exception) {
            pendingProjectionResult = null
            result.error("CAPTURE_ERROR", e.message ?: "Richiesta cattura fallita", null)
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != REQ_MEDIA_PROJECTION) return
        val pending = pendingProjectionResult
        pendingProjectionResult = null
        if (resultCode == Activity.RESULT_OK && data != null) {
            try {
                val svc = Intent(this, ScreenShareService::class.java).apply {
                    action = ScreenShareService.ACTION_START
                    putExtra(ScreenShareService.EXTRA_RESULT_CODE, resultCode)
                    putExtra(ScreenShareService.EXTRA_RESULT_DATA, data)
                }
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    startForegroundService(svc)
                } else {
                    startService(svc)
                }
                pending?.success(true)
            } catch (e: Exception) {
                pending?.error("CAPTURE_ERROR", e.message ?: "Avvio cattura fallito", null)
            }
        } else {
            pending?.error("CONSENT_DENIED", "Permesso di condivisione schermo negato", null)
        }
    }

    private fun isAccessibilityEnabled(): Boolean {
        if (RemoteControlAccessibilityService.instance != null) return true
        return try {
            val full = "$packageName/${RemoteControlAccessibilityService::class.java.name}"
            val short = "$packageName/.RemoteControlAccessibilityService"
            val enabled = Settings.Secure.getString(
                contentResolver, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES
            ) ?: return false
            enabled.split(':').any { it.equals(full, true) || it.equals(short, true) }
        } catch (_: Exception) {
            false
        }
    }

    private fun handlePhoneInput(call: MethodCall) {
        val svc = RemoteControlAccessibilityService.instance ?: return
        val kind = call.argument<Int>("kind") ?: return
        val xNorm = call.argument<Int>("xNorm") ?: 32767
        val yNorm = call.argument<Int>("yNorm") ?: 32767
        val code = call.argument<Int>("code") ?: 0
        val text = call.argument<String>("text") ?: ""
        when (kind) {
            7 -> svc.onText(text)
            5, 6 -> svc.onKey(kind, code)
            else -> svc.onPointer(kind, xNorm, yNorm, code)
        }
    }

    private fun handleInitialize(flutterEngine: FlutterEngine, result: MethodChannel.Result) {
        synchronized(codecLock) {
            try {
                releaseCodecLocked()
                surfaceProducer?.release()
                val producer = flutterEngine.renderer.createSurfaceProducer()
                producer.setCallback(object : TextureRegistry.SurfaceProducer.Callback {
                    override fun onSurfaceAvailable() {
                        synchronized(codecLock) {
                            if (currentCodecType != 0 && currentWidth > 0 && currentHeight > 0) {
                                try {
                                    // Al ritorno della surface i parametri di
                                    // configurazione vanno riapplicati: quelli
                                    // del flusso corrente sono in `lastCsd`.
                                    configureCodecLocked(
                                        currentCodecType, currentWidth, currentHeight, lastCsd
                                    )
                                } catch (_: Exception) {
                                }
                            }
                        }
                    }

                    override fun onSurfaceCleanup() {
                        synchronized(codecLock) {
                            releaseCodecLocked()
                        }
                    }
                })
                surfaceProducer = producer
                result.success(producer.id())
            } catch (e: Exception) {
                result.error("INIT_ERROR", e.message ?: "Failed to create SurfaceProducer", null)
            }
        }
    }

    private fun handleIsCodecSupported(call: MethodCall, result: MethodChannel.Result) {
        val codecType = call.argument<Int>("codec") ?: CODEC_VP9
        val supported = findDecoderForMime(mimeFor(codecType)) != null
        result.success(supported)
    }

    /// Estrae i parametri di configurazione (SPS/PPS, o VPS+SPS+PPS per HEVC)
    /// dal primo keyframe Annex-B. MediaCodec li pretende in `csd-0`/`csd-1`
    /// per AVC e HEVC: senza, il decoder si rifiuta di partire o produce
    /// schermo verde.
    private fun extractCsd(codecType: Int, payload: ByteArray): List<ByteArray>? {
        if (codecType != CODEC_H264 && codecType != CODEC_H265) return null
        val nals = ArrayList<ByteArray>()
        var i = 0
        var nalStart = -1
        while (i + 3 < payload.size) {
            val sc = when {
                payload[i].toInt() == 0 && payload[i + 1].toInt() == 0 &&
                    payload[i + 2].toInt() == 0 && payload[i + 3].toInt() == 1 -> 4
                payload[i].toInt() == 0 && payload[i + 1].toInt() == 0 &&
                    payload[i + 2].toInt() == 1 -> 3
                else -> 0
            }
            if (sc == 0) {
                i++
                continue
            }
            if (nalStart >= 0) {
                nals.add(payload.copyOfRange(nalStart, i))
            }
            nalStart = i
            i += sc
        }
        if (nalStart >= 0) nals.add(payload.copyOfRange(nalStart, payload.size))

        val wanted: List<Int>
        val types = ArrayList<Pair<Int, ByteArray>>()
        if (codecType == CODEC_H264) {
            wanted = listOf(7, 8) // SPS, PPS
            for (n in nals) {
                val hdr = firstNalHeaderIndex(n)
                if (hdr >= 0) types.add((n[hdr].toInt() and 0x1F) to n)
                if (types.size >= 8) break
            }
        } else {
            wanted = listOf(32, 33, 34) // VPS, SPS, PPS
            for (n in nals) {
                val hdr = firstNalHeaderIndex(n)
                if (hdr >= 0) types.add(((n[hdr].toInt() shr 1) and 0x3F) to n)
                if (types.size >= 8) break
            }
        }
        val found = wanted.mapNotNull { w -> types.firstOrNull { it.first == w }?.second }
        if (found.size != wanted.size) return null
        return if (codecType == CODEC_H264) {
            found // due buffer distinti: csd-0 = SPS, csd-1 = PPS
        } else {
            listOf(found.reduce { acc, b -> acc + b }) // un solo buffer
        }
    }

    private fun firstNalHeaderIndex(nal: ByteArray): Int = when {
        nal.size > 4 && nal[0].toInt() == 0 && nal[1].toInt() == 0 &&
            nal[2].toInt() == 0 && nal[3].toInt() == 1 -> 4
        nal.size > 3 && nal[0].toInt() == 0 && nal[1].toInt() == 0 &&
            nal[2].toInt() == 1 -> 3
        else -> -1
    }

    private fun handleConfigure(call: MethodCall, result: MethodChannel.Result) {
        val codecType = call.argument<Int>("codec") ?: CODEC_VP9
        val width = call.argument<Int>("width") ?: 1920
        val height = call.argument<Int>("height") ?: 1080
        val csd = call.argument<ByteArray>("csd")
        // Per H.264/H.265 il csd può arrivare come Annex-B unico (SPS+PPS):
        // MediaCodec vuole csd-0/csd-1 separati.
        val csdList = csd?.let { extractCsd(codecType, it) ?: listOf(it) }
        synchronized(codecLock) {
            try {
                configureCodecLocked(codecType, width, height, csdList)
                result.success(true)
            } catch (e: Exception) {
                releaseCodecLocked()
                result.error("CONFIG_ERROR", e.message ?: "MediaCodec configure failed", null)
            }
        }
    }

    private fun configureCodecLocked(
        codecType: Int,
        width: Int,
        height: Int,
        csd: List<ByteArray>? = null
    ) {
        val producer = surfaceProducer ?: throw IllegalStateException("Texture not initialized")
        releaseCodecLocked()

        val safeWidth = width.coerceAtLeast(16)
        val safeHeight = height.coerceAtLeast(16)
        producer.setSize(safeWidth, safeHeight)
        val surface: Surface = producer.getSurface()

        val mime = mimeFor(codecType)
        val decoderName = findDecoderForMime(mime)
        val codec = if (decoderName != null) {
            MediaCodec.createByCodecName(decoderName)
        } else {
            MediaCodec.createDecoderByType(mime)
        }

        val format = MediaFormat.createVideoFormat(mime, safeWidth, safeHeight)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            // Decodifica immediata, senza bufferizzare frame (latenza minima).
            format.setInteger(MediaFormat.KEY_LOW_LATENCY, 1)
        }
        format.setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, safeWidth * safeHeight * 2)
        // Suggerisce al codec che vogliamo reagire subito, non risparmiare.
        format.setInteger(MediaFormat.KEY_PRIORITY, 0)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            format.setFloat(MediaFormat.KEY_OPERATING_RATE, 60f)
        }
        if (csd != null && csd.isNotEmpty()) {
            csd.forEachIndexed { index, bytes ->
                format.setByteBuffer("csd-$index", java.nio.ByteBuffer.wrap(bytes))
            }
        }

        codec.configure(format, surface, null, 0)
        codec.start()

        mediaCodec = codec
        currentCodecType = codecType
        currentWidth = safeWidth
        currentHeight = safeHeight
        lastCsd = csd
    }

    private fun handleDecodeFrame(call: MethodCall, result: MethodChannel.Result) {
        val payload = call.argument<ByteArray>("payload")
        val ptsUs = (call.argument<Number>("ptsUs") ?: 0L).toLong()
        val isKeyframe = call.argument<Boolean>("isKeyframe") ?: false
        val codecType = call.argument<Int>("codec") ?: CODEC_VP9
        val width = call.argument<Int>("width") ?: currentWidth
        val height = call.argument<Int>("height") ?: currentHeight

        if (payload == null || payload.isEmpty()) {
            result.success(false)
            return
        }

        synchronized(codecLock) {
            try {
                val decoderNeedsReconfigure = mediaCodec == null ||
                    codecType != currentCodecType ||
                    (width > 0 && height > 0 && (width != currentWidth || height != currentHeight))
                if (!isKeyframe && (decoderNeedsReconfigure || needsKeyframe)) {
                    // Decoder nuovo o riconfigurato: un P-frame non è
                    // decodificabile (mancano i riferimenti, e per AVC/HEVC
                    // anche SPS/PPS). -1 dice a Dart di attendere un IDR e
                    // chiedere subito una PLI.
                    result.success(-1)
                    return
                }
                if (decoderNeedsReconfigure) {
                    // Per AVC/HEVC MediaCodec pretende i parametri di
                    // configurazione: li estraiamo dal keyframe. Se il
                    // keyframe non li ripete si riusano quelli dell'ultimo
                    // keyframe dello stesso codec.
                    val freshCsd = extractCsd(codecType, payload)
                    val csd = freshCsd ?: if (codecType == currentCodecType) lastCsd else null
                    configureCodecLocked(
                        codecType,
                        if (width > 0) width else 1920,
                        if (height > 0) height else 1080,
                        csd
                    )
                }

                val codec = mediaCodec ?: run {
                    result.success(-1)
                    return
                }

                // Un piccolo margine (2 ms) evita di scartare il frame quando
                // il codec è occupato per pochi istanti. Se non basta si
                // scarta, come nella versione che funzionava con VP9/H.265.
                var inputDropped = false
                var inputIndex = codec.dequeueInputBuffer(0L)
                if (inputIndex < 0) {
                    inputIndex = codec.dequeueInputBuffer(2000L)
                }
                if (inputIndex >= 0) {
                    val inputBuffer = codec.getInputBuffer(inputIndex)
                    if (inputBuffer != null) {
                        inputBuffer.clear()
                        if (payload.size <= inputBuffer.capacity()) {
                            inputBuffer.put(payload)
                            val flags = if (isKeyframe) MediaCodec.BUFFER_FLAG_KEY_FRAME else 0
                            codec.queueInputBuffer(inputIndex, 0, payload.size, ptsUs, flags)
                            if (isKeyframe) needsKeyframe = false
                        } else {
                            inputDropped = true
                            codec.queueInputBuffer(inputIndex, 0, 0, ptsUs, 0)
                        }
                    } else {
                        // L'indice va sempre restituito al codec, altrimenti i
                        // buffer di ingresso si esauriscono e il decoder si blocca.
                        inputDropped = true
                        codec.queueInputBuffer(inputIndex, 0, 0, ptsUs, 0)
                    }
                } else {
                    inputDropped = true
                }

                var renderedAny = 0
                while (true) {
                    val outIndex = codec.dequeueOutputBuffer(bufferInfo, 0L)
                    if (outIndex >= 0) {
                        val shouldRender = bufferInfo.size > 0
                        codec.releaseOutputBuffer(outIndex, shouldRender)
                        if (shouldRender) {
                            renderedAny++
                        }
                    } else if (outIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                        val outFormat = codec.outputFormat
                        val outW = outFormat.getInteger(MediaFormat.KEY_WIDTH)
                        val outH = outFormat.getInteger(MediaFormat.KEY_HEIGHT)
                        if (outW > 0 && outH > 0) {
                            surfaceProducer?.setSize(outW, outH)
                        }
                    } else {
                        break
                    }
                }

                // -1 = frame non entrato nel decoder. Dart deve chiedere un
                // IDR: decodificare i P-frame successivi mostrerebbe immagini
                // sovrapposte (riferimenti mancanti).
                result.success(if (inputDropped) -1 else renderedAny)
            } catch (e: Exception) {
                releaseCodecLocked()
                result.error("DECODE_ERROR", e.message ?: "MediaCodec decode failed", null)
            }
        }
    }

    private fun handleReset(result: MethodChannel.Result) {
        synchronized(codecLock) {
            releaseCodecLocked()
            result.success(true)
        }
    }

    private fun handleDispose(result: MethodChannel.Result) {
        synchronized(codecLock) {
            releaseCodecLocked()
            surfaceProducer?.release()
            surfaceProducer = null
            result.success(true)
        }
    }

    private fun releaseCodecLocked() {
        try {
            mediaCodec?.stop()
        } catch (_: Exception) {
        }
        try {
            mediaCodec?.release()
        } catch (_: Exception) {
        }
        mediaCodec = null
        needsKeyframe = true
        // currentCodecType/Width/Height e lastCsd restano: onSurfaceAvailable
        // li usa per ricreare il decoder quando la surface torna disponibile.
    }

    private fun findDecoderForMime(mime: String): String? {
        val list = MediaCodecList(MediaCodecList.REGULAR_CODECS)
        var fallbackSoftware: String? = null
        for (info: MediaCodecInfo in list.codecInfos) {
            if (info.isEncoder) continue
            if (!info.supportedTypes.any { it.equals(mime, ignoreCase = true) }) continue
            val isHardware = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                info.isHardwareAccelerated
            } else {
                !info.name.startsWith("OMX.google.", ignoreCase = true) &&
                    !info.name.startsWith("c2.android.", ignoreCase = true)
            }
            if (isHardware) {
                return info.name
            }
            if (fallbackSoftware == null) {
                fallbackSoftware = info.name
            }
        }
        return fallbackSoftware
    }

    override fun onDestroy() {
        pendingProjectionResult?.error("CANCELLED", "Activity chiusa", null)
        pendingProjectionResult = null
        if (isFinishing) {
            ScreenShareService.stopInstance()
        }
        audioPlayer.stop()
        synchronized(codecLock) {
            releaseCodecLocked()
            surfaceProducer?.release()
            surfaceProducer = null
        }
        super.onDestroy()
    }
}
