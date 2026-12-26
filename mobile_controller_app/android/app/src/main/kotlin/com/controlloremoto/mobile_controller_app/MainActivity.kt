package com.controlloremoto.mobile_controller_app

import android.app.Activity
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.media.AudioManager
import android.media.MediaFormat
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.view.InputDevice
import android.view.InputEvent
import android.view.KeyEvent
import android.view.MotionEvent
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
        private const val GAMEPAD_CHANNEL = "com.remotecontrol/gamepad"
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

    // --- Gamepad fisico (Bluetooth/USB) -> eventi per Dart -----------------
    private fun connectedGamepad(): InputDevice? {
        try {
            for (id in InputDevice.getDeviceIds()) {
                val device = InputDevice.getDevice(id) ?: continue
                if (isGamepad(device)) return device
            }
        } catch (_: Exception) {
        }
        return null
    }

    private fun reportGamepadConnection(force: Boolean = false) {
        val device = connectedGamepad()
        val name = device?.name ?: ""
        val connected = device != null
        val wasConnected = lastGamepadName != null
        if (!force && connected == wasConnected && (!connected || name == lastGamepadName)) {
            return
        }
        lastGamepadName = if (connected) name else null
        gamepadSink?.success(
            mapOf(
                "type" to "connection",
                "connected" to connected,
                "name" to name,
            )
        )
    }

    // Le sorgenti sono maschere con bit in comune: SOURCE_GAMEPAD condivide
    // quello dei "tasti" con qualunque tastiera, compresi i tasti volume del
    // telefono. Con "!= 0" tutti passavano per un gamepad e sparivano.
    private fun isGamepad(device: InputDevice): Boolean =
        device.supportsSource(InputDevice.SOURCE_GAMEPAD) ||
            device.supportsSource(InputDevice.SOURCE_JOYSTICK)

    private fun isGamepadSource(event: InputEvent): Boolean =
        event.device?.let { isGamepad(it) } ?: false

    /** Tasti di sistema: restano al telefono anche se li manda un gamepad. */
    private fun isSystemKey(keyCode: Int): Boolean = when (keyCode) {
        KeyEvent.KEYCODE_VOLUME_UP,
        KeyEvent.KEYCODE_VOLUME_DOWN,
        KeyEvent.KEYCODE_VOLUME_MUTE,
        KeyEvent.KEYCODE_POWER,
        KeyEvent.KEYCODE_HEADSETHOOK -> true
        else -> false
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // I tasti volume regolano sempre l'audio del PC, anche quando in quel
        // momento non sta suonando nulla (senza, regolano la suoneria).
        volumeControlStream = AudioManager.STREAM_MUSIC
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (!isSystemKey(event.keyCode) && isGamepadSource(event)) {
            val action = event.action
            if (action == KeyEvent.ACTION_DOWN || action == KeyEvent.ACTION_UP) {
                if (action == KeyEvent.ACTION_DOWN && event.repeatCount > 0) return true
                reportGamepadConnection()
                gamepadSink?.success(
                    mapOf(
                        "type" to "key",
                        "keyCode" to event.keyCode,
                        "action" to if (action == KeyEvent.ACTION_DOWN) "down" else "up",
                    )
                )
                return true
            }
        }
        return super.dispatchKeyEvent(event)
    }

    override fun onGenericMotionEvent(event: MotionEvent): Boolean {
        if (event.action == MotionEvent.ACTION_MOVE && isGamepadSource(event)) {
            val sink = gamepadSink ?: return super.onGenericMotionEvent(event)
            reportGamepadConnection()
            sink.success(
                mapOf(
                    "type" to "motion",
                    "lx" to event.getAxisValue(MotionEvent.AXIS_X).toDouble(),
                    "ly" to event.getAxisValue(MotionEvent.AXIS_Y).toDouble(),
                    "rx" to event.getAxisValue(MotionEvent.AXIS_Z).toDouble(),
                    "ry" to event.getAxisValue(MotionEvent.AXIS_RZ).toDouble(),
                    "hatX" to event.getAxisValue(MotionEvent.AXIS_HAT_X).toDouble(),
                    "hatY" to event.getAxisValue(MotionEvent.AXIS_HAT_Y).toDouble(),
                )
            )
            return true
        }
        return super.onGenericMotionEvent(event)
    }

    private val audioPlayer = PcAudioPlayer()
    private var surfaceProducer: TextureRegistry.SurfaceProducer? = null
    private val videoDecoder = VideoDecoderEngine()
    private var currentCodecType: Int = 0
    private var currentWidth: Int = 0
    private var currentHeight: Int = 0
    private var pendingProjectionResult: MethodChannel.Result? = null
    private var hostEventsSink: EventChannel.EventSink? = null
    private var gamepadSink: EventChannel.EventSink? = null
    private var lastGamepadName: String? = null
    private val phoneTools by lazy { PhoneTools(this) }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, PhoneTools.CHANNEL)
            .setMethodCallHandler { call, result -> phoneTools.handle(call, result) }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call: MethodCall, result: MethodChannel.Result ->
                when (call.method) {
                    "initialize" -> handleInitialize(flutterEngine, result)
                    "configure" -> handleConfigure(call, result)
                    "decodeFrame" -> handleDecodeFrame(call, result)
                    "isCodecSupported" -> handleIsCodecSupported(call, result)
                    "isCodecAccelerated" -> {
                        val info = VideoDecoderEngine.findDecoder(
                            mimeFor(call.argument<Int>("codec") ?: CODEC_VP9)
                        )
                        result.success(info != null && VideoDecoderEngine.isHardware(info))
                    }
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

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, GAMEPAD_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    gamepadSink = events
                    reportGamepadConnection(force = true)
                }

                override fun onCancel(arguments: Any?) {
                    gamepadSink = null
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
        if (requestCode == PhoneTools.REQ_PICK) {
            phoneTools.onPicked(resultCode, data)
            return
        }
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
        try {
            videoDecoder.stop()
            surfaceProducer?.release()
            val producer = flutterEngine.renderer.createSurfaceProducer()
            producer.setCallback(object : TextureRegistry.SurfaceProducer.Callback {
                // Al ritorno della surface il primo frame riceve "serve un
                // keyframe" e il decoder riparte da lì.
                override fun onSurfaceAvailable() {}

                override fun onSurfaceCleanup() {
                    videoDecoder.stop()
                }
            })
            surfaceProducer = producer
            result.success(producer.id())
        } catch (e: Exception) {
            result.error("INIT_ERROR", e.message ?: "Failed to create SurfaceProducer", null)
        }
    }

    private fun handleIsCodecSupported(call: MethodCall, result: MethodChannel.Result) {
        val codecType = call.argument<Int>("codec") ?: CODEC_VP9
        val supported = VideoDecoderEngine.findDecoder(mimeFor(codecType)) != null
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
        try {
            configureDecoder(codecType, width, height, csdList)
            result.success(true)
        } catch (e: Exception) {
            videoDecoder.stop()
            result.error("CONFIG_ERROR", e.message ?: "MediaCodec configure failed", null)
        }
    }

    private fun configureDecoder(
        codecType: Int, width: Int, height: Int, csd: List<ByteArray>?
    ) {
        val producer = surfaceProducer ?: throw IllegalStateException("Texture not initialized")
        val safeWidth = width.coerceAtLeast(16)
        val safeHeight = height.coerceAtLeast(16)
        if (safeWidth != currentWidth || safeHeight != currentHeight) {
            // La surface vecchia può sparire: prima si stacca il decoder.
            videoDecoder.stop()
        }
        producer.setSize(safeWidth, safeHeight)
        videoDecoder.configure(
            mimeFor(codecType), safeWidth, safeHeight, csd, producer.getSurface()
        )
        currentCodecType = codecType
        currentWidth = safeWidth
        currentHeight = safeHeight
    }

    /// Risposta: frame andati a schermo dall'ultima chiamata, -1 = serve un
    /// keyframe, -2 = decoder troppo lento (serve un keyframe e meno carico).
    private fun handleDecodeFrame(call: MethodCall, result: MethodChannel.Result) {
        val payload = call.argument<ByteArray>("payload")
        val ptsUs = (call.argument<Number>("ptsUs") ?: 0L).toLong()
        val isKeyframe = call.argument<Boolean>("isKeyframe") ?: false
        val codecType = call.argument<Int>("codec") ?: CODEC_VP9
        val width = (call.argument<Int>("width") ?: 0).let { if (it > 0) it else 1920 }
        val height = (call.argument<Int>("height") ?: 0).let { if (it > 0) it else 1080 }

        if (payload == null || payload.isEmpty()) {
            result.success(0)
            return
        }
        try {
            val sameFormat = codecType == currentCodecType &&
                width == currentWidth && height == currentHeight
            if (!videoDecoder.running || !sameFormat) {
                val csd = if (isKeyframe) extractCsd(codecType, payload) else null
                val csdMissing = csd == null &&
                    (codecType == CODEC_H264 || codecType == CODEC_H265)
                if (!isKeyframe || csdMissing) {
                    // Un P-frame non è decodificabile da un decoder nuovo.
                    result.success(VideoDecoderEngine.NEED_KEYFRAME)
                    return
                }
                configureDecoder(codecType, width, height, csd)
            }
            result.success(videoDecoder.submit(payload, ptsUs, isKeyframe))
        } catch (e: Exception) {
            videoDecoder.stop()
            result.error("DECODE_ERROR", e.message ?: "MediaCodec decode failed", null)
        }
    }

    private fun handleReset(result: MethodChannel.Result) {
        videoDecoder.stop()
        result.success(true)
    }

    private fun handleDispose(result: MethodChannel.Result) {
        videoDecoder.stop()
        surfaceProducer?.release()
        surfaceProducer = null
        result.success(true)
    }

    override fun onDestroy() {
        pendingProjectionResult?.error("CANCELLED", "Activity chiusa", null)
        pendingProjectionResult = null
        if (isFinishing) {
            ScreenShareService.stopInstance()
        }
        audioPlayer.stop()
        videoDecoder.quit()
        surfaceProducer?.release()
        surfaceProducer = null
        super.onDestroy()
    }
}
