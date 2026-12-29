//
//  MaskedVideoCompositor.swift
//  EngineKit
//
//  Custom AVVideoCompositing that applies shape masks to the camera PiP overlay.
//  Rendering helpers are in CompositorRenderers.swift and OverlayRenderer.swift.
//

@preconcurrency import AVFoundation
import AppKit
import CoreImage
import CoreGraphics

// MARK: - Custom Compositor

/// Compositor that renders screen + masked camera PiP.
///
/// Note: the two pixel-buffer-attribute properties below trigger a Swift 6
/// "sendability of function types" warning because AVVideoCompositing
/// annotates them NS_SWIFT_SENDABLE on the ObjC side but Swift can't synthesize
/// a `@Sendable` getter for `[String: Any]` storage. None of the standard
/// workarounds (`@preconcurrency import`, `@preconcurrency` on the conformance,
/// `nonisolated` computed property, swapping to `[String: any Sendable]`) clear
/// the warning — it's an SDK/compiler interaction that needs an Apple fix.
/// Keeping the original form pending Swift 6 mode adoption.
public class MaskedVideoCompositor: NSObject, AVVideoCompositing {
    public let sourcePixelBufferAttributes: [String: any Sendable]? = [
        kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)
    ]

    public let requiredPixelBufferAttributesForRenderContext: [String: any Sendable] = [
        kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)
    ]

    /// Every frame in flight holds full-canvas buffers, so only a few render at once.
    private let renderQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "dev.dpeluche.cameraman.compositor"
        queue.qualityOfService = .userInitiated
        queue.maxConcurrentOperationCount = 4
        return queue
    }()
    private let bufferLock = NSLock()
    /// Requests from before the last cancel are dropped.
    private var generation = 0
    let ciContext = SharedRenderContext.context
    let cacheLock = NSLock()
    let imageAssetLock = NSLock()
    let personSegmenter = PersonSegmenter()
    let faceTracker = FaceTracker()
    /// Path masks are identical frame to frame; rendering one is a full-canvas bitmap fill and upload.
    var maskCache: [(path: CGPath, size: CGSize, mask: CIImage)] = []

    var cachedBorderImage: CIImage?
    var cachedBorderKey: String?
    var cachedOverlayImage: CIImage?
    var cachedOverlayKey: String?
    var cachedStaticImages: [String: CIImage] = [:]
    /// Loaded NSImages for image-overlays, keyed by absolute path. Avoids
    /// re-reading the asset off disk on every frame. Bounded so long-running
    /// previews with many distinct image overlays don't grow unbounded.
    var cachedOverlayAssets: [String: NSImage] = [:]
    var cachedOverlayAssetOrder: [String] = []  // LRU access order
    static let maxCachedAssets = 16
    /// Pre-computed per-frame durations for GIFs, keyed by absolute path.
    /// `setProperty(.currentFrame) + read(.currentFrameDuration)` is slow on
    /// NSBitmapImageRep; we did it on every gifFrame call. Now it's per-asset.
    var cachedGifDurations: [String: [TimeInterval]] = [:]
    var lastZoomLogSecond: Int = -1

    static let sharedRenderColorSpace = CGColorSpaceCreateDeviceRGB()

    /// Each request carries its own context.
    public func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    /// Returns at once so AVFoundation sends the next frames while this one renders: waiting for each halved the speed.
    public func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        let started = cacheLock.withLock { generation }
        nonisolated(unsafe) let request = request
        nonisolated(unsafe) let compositor = self
        renderQueue.addOperation {
            guard compositor.cacheLock.withLock({ compositor.generation }) == started else {
                request.finishCancelledRequest()
                return
            }
            autoreleasepool { compositor.render(request) }
        }
    }

    private func render(_ request: AVAsynchronousVideoCompositionRequest) {
        guard let instruction = request.videoCompositionInstruction as? MaskedVideoCompositionInstruction else {
            request.finish(with: NSError(domain: "MaskedVideoCompositor", code: -1,
                                        userInfo: [NSLocalizedDescriptionKey: "Invalid instruction type"]))
            return
        }

        #if DEBUG
        let frameStart = CFAbsoluteTimeGetCurrent()
        defer {
            let ms = (CFAbsoluteTimeGetCurrent() - frameStart) * 1000
            if ms > 80 { LogInfo(.preview, "[COMPOSITOR] slow frame \(Int(ms)) ms at \(request.compositionTime.seconds)") }
        }
        #endif

        guard let outputBuffer = bufferLock.withLock({ request.renderContext.newPixelBuffer() }) else {
            request.finish(with: NSError(domain: "MaskedVideoCompositor", code: -2,
                                        userInfo: [NSLocalizedDescriptionKey: "Failed to create output buffer"]))
            return
        }

        let renderSize = instruction.renderSize
        let canvasRect = CGRect(origin: .zero, size: renderSize)

        var finalImage = buildScreenLayer(request: request, instruction: instruction, renderSize: renderSize, canvasRect: canvasRect)
        finalImage = compositeVideoOverlays(over: finalImage, belowCamera: true, request: request, instruction: instruction, renderSize: renderSize)
        finalImage = compositeCamera(over: finalImage, request: request, instruction: instruction, renderSize: renderSize)
        finalImage = applyZoom(to: finalImage, request: request, instruction: instruction, renderSize: renderSize)
        finalImage = compositeVideoOverlays(over: finalImage, belowCamera: false, request: request, instruction: instruction, renderSize: renderSize)
        // Frame-wide effects apply to the fully composited image (screen + camera
        // + overlays), before annotation overlays so text/arrows stay crisp.
        finalImage = applyAdjustments(.frame, to: finalImage, request: request, instruction: instruction, extent: canvasRect)
        finalImage = compositeOverlays(over: finalImage, request: request, instruction: instruction, renderSize: renderSize)
        finalImage = compositeCursor(over: finalImage, request: request, instruction: instruction, renderSize: renderSize)
        if let watermark = instruction.watermark { finalImage = watermark.composited(over: finalImage) }

        ciContext.render(finalImage, to: outputBuffer, bounds: canvasRect, colorSpace: Self.sharedRenderColorSpace)
        request.finish(withComposedVideoFrame: outputBuffer)
    }

    public func cancelAllPendingVideoCompositionRequests() {
        cacheLock.withLock { generation += 1 }
    }
}
