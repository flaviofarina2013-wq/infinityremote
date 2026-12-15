import Flutter
import UIKit
import VideoToolbox
import CoreMedia
import CoreVideo

final class RemoteVideoTexture: NSObject, FlutterTexture {
    private let lock = NSLock()
    private var latestPixelBuffer: CVPixelBuffer?

    func update(pixelBuffer: CVPixelBuffer) {
        lock.lock()
        latestPixelBuffer = pixelBuffer
        lock.unlock()
    }

    func copyPixelBuffer() -> Unmanaged<CVPixelBuffer>? {
        lock.lock()
        defer { lock.unlock() }
        guard let buffer = latestPixelBuffer else {
            return nil
        }
        return Unmanaged.passRetained(buffer)
    }

    func clear() {
        lock.lock()
        latestPixelBuffer = nil
        lock.unlock()
    }
}

final class VideoToolboxStreamDecoder {
    private static let codecVP9: Int = 1
    private static let codecAV1: Int = 2

    private weak var textureRegistry: FlutterTextureRegistry?
    private let texture = RemoteVideoTexture()
    private(set) var textureId: Int64 = -1

    private var session: VTDecompressionSession?
    private var formatDescription: CMVideoFormatDescription?
    private var currentCodec: Int = 0
    private var currentWidth: Int32 = 0
    private var currentHeight: Int32 = 0

    init(registry: FlutterTextureRegistry) {
        self.textureRegistry = registry
        if #available(iOS 14.0, *) {
            VTRegisterSupplementalVideoDecoderIfAvailable(kCMVideoCodecType_VP9)
        }
        if #available(iOS 17.0, *) {
            VTRegisterSupplementalVideoDecoderIfAvailable(kCMVideoCodecType_AV1)
        }
        self.textureId = registry.register(texture)
    }

    func isCodecSupported(_ codec: Int) -> Bool {
        let cmCodec: CMVideoCodecType = (codec == Self.codecAV1) ? kCMVideoCodecType_AV1 : kCMVideoCodecType_VP9
        if #available(iOS 14.0, *) {
            return VTIsHardwareDecodeSupported(cmCodec) || codec == Self.codecVP9
        }
        return false
    }

    func configure(codec: Int, width: Int32, height: Int32) -> Bool {
        releaseSession()
        let safeW = max(width, 16)
        let safeH = max(height, 16)
        let cmCodec: CMVideoCodecType = (codec == Self.codecAV1) ? kCMVideoCodecType_AV1 : kCMVideoCodecType_VP9

        var desc: CMVideoFormatDescription?
        let statusDesc = CMVideoFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            codecType: cmCodec,
            width: safeW,
            height: safeH,
            extensions: nil,
            formatDescriptionOut: &desc
        )
        guard statusDesc == noErr, let validDesc = desc else {
            return false
        }

        let attrs: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
            kCVPixelBufferMetalCompatibilityKey: true
        ]

        var callbackRecord = VTDecompressionOutputCallbackRecord(
            decompressionOutputCallback: { refCon, _, status, _, imageBuffer, _, _ in
                guard status == noErr,
                      let refCon = refCon,
                      let pixelBuffer = imageBuffer else {
                    return
                }
                let decoder = Unmanaged<VideoToolboxStreamDecoder>.fromOpaque(refCon).takeUnretainedValue()
                decoder.handleDecodedBuffer(pixelBuffer)
            },
            decompressionOutputRefCon: Unmanaged.passUnretained(self).toOpaque()
        )

        var newSession: VTDecompressionSession?
        let statusSession = VTDecompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            formatDescription: validDesc,
            decoderSpecification: nil,
            imageBufferAttributes: attrs as CFDictionary,
            outputCallback: &callbackRecord,
            decompressionSessionOut: &newSession
        )

        guard statusSession == noErr, let validSession = newSession else {
            return false
        }

        VTSetProperty(validSession, key: kVTDecompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        self.formatDescription = validDesc
        self.session = validSession
        self.currentCodec = codec
        self.currentWidth = safeW
        self.currentHeight = safeH
        return true
    }

    func decodeFrame(payload: Data, codec: Int, width: Int32, height: Int32, ptsUs: Int64, isKeyframe: Bool) -> Bool {
        if session == nil || codec != currentCodec || (width > 0 && height > 0 && (width != currentWidth || height != currentHeight)) {
            if !isKeyframe && session == nil {
                return false
            }
            let targetW = width > 0 ? width : 1920
            let targetH = height > 0 ? height : 1080
            guard configure(codec: codec, width: targetW, height: targetH) else {
                return false
            }
        }

        guard let activeSession = session, let activeDesc = formatDescription, !payload.isEmpty else {
            return false
        }

        var blockBuffer: CMBlockBuffer?
        let length = payload.count
        let allocStatus = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: length,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: length,
            flags: 0,
            blockBufferOut: &blockBuffer
        )
        guard allocStatus == kCMBlockBufferNoErr, let validBlock = blockBuffer else {
            return false
        }

        let replaceStatus = payload.withUnsafeBytes { rawPtr -> OSStatus in
            guard let baseAddress = rawPtr.baseAddress else { return -1 }
            return CMBlockBufferReplaceDataBytes(
                with: baseAddress,
                blockBuffer: validBlock,
                offsetIntoDestination: 0,
                dataLength: length
            )
        }
        guard replaceStatus == kCMBlockBufferNoErr else {
            return false
        }

        var sampleBuffer: CMSampleBuffer?
        var sampleSize = length
        var timing = CMSampleTimingInfo(
            duration: CMTime.invalid,
            presentationTimeStamp: CMTime(value: ptsUs, timescale: 1_000_000),
            decodeTimeStamp: CMTime.invalid
        )

        let sbStatus = CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault,
            dataBuffer: validBlock,
            formatDescription: activeDesc,
            sampleCount: 1,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 1,
            sampleSizeArray: &sampleSize,
            sampleBufferOut: &sampleBuffer
        )
        guard sbStatus == noErr, let validSample = sampleBuffer else {
            return false
        }

        var infoFlags = VTDecodeInfoFlags()
        let decodeStatus = VTDecompressionSessionDecodeFrame(
            activeSession,
            sampleBuffer: validSample,
            flags: [],
            frameRefcon: nil,
            infoFlagsOut: &infoFlags
        )
        return decodeStatus == noErr
    }

    private func handleDecodedBuffer(_ pixelBuffer: CVPixelBuffer) {
        texture.update(pixelBuffer: pixelBuffer)
        if textureId >= 0 {
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.textureId >= 0 else { return }
                self.textureRegistry?.textureFrameAvailable(self.textureId)
            }
        }
    }

    func releaseSession() {
        if let s = session {
            VTDecompressionSessionInvalidate(s)
            session = nil
        }
        formatDescription = nil
        currentCodec = 0
    }

    func dispose() {
        releaseSession()
        texture.clear()
        if textureId >= 0 {
            textureRegistry?.unregisterTexture(textureId)
            textureId = -1
        }
    }
}

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
    private var decoder: VideoToolboxStreamDecoder?

    override func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        return super.application(application, didFinishLaunchingWithOptions: launchOptions)
    }

    func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
        GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

        let registrar = engineBridge.applicationRegistrar
        let channel = FlutterMethodChannel(
            name: "com.remotecontrol/video_decoder",
            binaryMessenger: registrar.messenger()
        )
        let registry = registrar.textures()

        channel.setMethodCallHandler { [weak self] (call: FlutterMethodCall, result: @escaping FlutterResult) in
            guard let self = self else {
                result(FlutterError(code: "DEALLOCATED", message: "AppDelegate released", details: nil))
                return
            }
            switch call.method {
            case "initialize":
                self.decoder?.dispose()
                let dec = VideoToolboxStreamDecoder(registry: registry)
                self.decoder = dec
                result(dec.textureId)

            case "isCodecSupported":
                let args = call.arguments as? [String: Any]
                let codec = args?["codec"] as? Int ?? 1
                result(self.decoder?.isCodecSupported(codec) ?? false)

            case "configure":
                let args = call.arguments as? [String: Any]
                let codec = args?["codec"] as? Int ?? 1
                let width = Int32(args?["width"] as? Int ?? 1920)
                let height = Int32(args?["height"] as? Int ?? 1080)
                let ok = self.decoder?.configure(codec: codec, width: width, height: height) ?? false
                result(ok)

            case "decodeFrame":
                let args = call.arguments as? [String: Any]
                guard let typedData = args?["payload"] as? FlutterStandardTypedData else {
                    result(false)
                    return
                }
                let codec = args?["codec"] as? Int ?? 1
                let width = Int32(args?["width"] as? Int ?? 0)
                let height = Int32(args?["height"] as? Int ?? 0)
                let ptsUs = (args?["ptsUs"] as? NSNumber)?.int64Value ?? 0
                let isKeyframe = args?["isKeyframe"] as? Bool ?? false
                let ok = self.decoder?.decodeFrame(
                    payload: typedData.data,
                    codec: codec,
                    width: width,
                    height: height,
                    ptsUs: ptsUs,
                    isKeyframe: isKeyframe
                ) ?? false
                result(ok)

            case "reset":
                self.decoder?.releaseSession()
                result(true)

            case "dispose":
                self.decoder?.dispose()
                self.decoder = nil
                result(true)

            default:
                result(FlutterMethodNotImplemented)
            }
        }
    }
}
