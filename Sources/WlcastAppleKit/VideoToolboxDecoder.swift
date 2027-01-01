import CoreGraphics
import CoreImage
import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox
import WlcastFFI

/// Hardware-accelerated H.264 Annex-B decoder using Apple VideoToolbox.
/// Decodes incoming atlas frames and crops each `FfiAtlasSlot` into a `CGImage`
/// keyed by `winId`.
public final class VideoToolboxDecoder: @unchecked Sendable {
    private let decodeQueue = DispatchQueue(label: "io.wlcast.apple.vt-decoder", qos: .userInteractive)
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    private var sps: Data?
    private var pps: Data?
    private var formatDescription: CMVideoFormatDescription?
    private var session: VTDecompressionSession?
    private var frameCounter: Int64 = 0

    public init() {}

    deinit {
        if let existing = session {
            VTDecompressionSessionInvalidate(existing)
        }
    }

    public func invalidate() {
        decodeQueue.async { [weak self] in
            guard let self else { return }
            if let existing = self.session {
                VTDecompressionSessionInvalidate(existing)
                self.session = nil
            }
            self.formatDescription = nil
            self.sps = nil
            self.pps = nil
        }
    }

    /// Decode a single Annex-B Access Unit and invoke `onWindows` with cropped
    /// `CGImage` frames per window ID, or `onNeedsKeyframe` if decoding fails.
    public func decode(
        annexB: Data,
        layout: FfiLayoutSnapshot?,
        onWindows: @escaping @Sendable ([UInt32: CGImage]) -> Void,
        onNeedsKeyframe: @escaping @Sendable () -> Void
    ) {
        decodeQueue.async { [weak self] in
            guard let self else { return }
            let unit = AnnexBParser.parseAccessUnit(annexB)

            var paramsChanged = false
            if let newSps = unit.sps, newSps != self.sps {
                self.sps = newSps
                paramsChanged = true
            }
            if let newPps = unit.pps, newPps != self.pps {
                self.pps = newPps
                paramsChanged = true
            }

            if paramsChanged || self.session == nil {
                guard self.rebuildSessionIfReady() else {
                    onNeedsKeyframe()
                    return
                }
            }

            guard !unit.avccPayload.isEmpty,
                  let session = self.session,
                  let formatDesc = self.formatDescription
            else {
                return
            }

            guard let sampleBuffer = self.makeSampleBuffer(
                avccPayload: unit.avccPayload,
                formatDescription: formatDesc
            ) else {
                onNeedsKeyframe()
                return
            }

            var infoFlags = VTDecodeInfoFlags()
            let status = VTDecompressionSessionDecodeFrame(
                session,
                sampleBuffer: sampleBuffer,
                flags: [._EnableAsynchronousDecompression],
                infoFlagsOut: &infoFlags
            ) { [weak self] decodeStatus, _, imageBuffer, _, _ in
                guard let self, decodeStatus == noErr, let pixelBuffer = imageBuffer else {
                    onNeedsKeyframe()
                    return
                }
                let cropped = self.cropWindows(pixelBuffer: pixelBuffer, layout: layout)
                if !cropped.isEmpty {
                    onWindows(cropped)
                }
            }

            if status != noErr {
                onNeedsKeyframe()
            }
        }
    }

    private func rebuildSessionIfReady() -> Bool {
        guard let sps, let pps else { return false }

        if let existing = session {
            VTDecompressionSessionInvalidate(existing)
            session = nil
        }
        formatDescription = nil

        let status: OSStatus = sps.withUnsafeBytes { spsBuf in
            pps.withUnsafeBytes { ppsBuf in
                guard let spsPtr = spsBuf.baseAddress?.assumingMemoryBound(to: UInt8.self),
                      let ppsPtr = ppsBuf.baseAddress?.assumingMemoryBound(to: UInt8.self)
                else {
                    return kCMFormatDescriptionError_InvalidParameter
                }
                var parameterSets: [UnsafePointer<UInt8>] = [spsPtr, ppsPtr]
                var parameterSizes: [Int] = [sps.count, pps.count]
                var desc: CMVideoFormatDescription?
                let err = CMVideoFormatDescriptionCreateFromH264ParameterSets(
                    allocator: kCFAllocatorDefault,
                    parameterSetCount: 2,
                    parameterSetPointers: &parameterSets,
                    parameterSetSizes: &parameterSizes,
                    nalUnitHeaderLength: 4,
                    formatDescriptionOut: &desc
                )
                self.formatDescription = desc
                return err
            }
        }

        guard status == noErr, let desc = formatDescription else {
            return false
        }

        let destinationAttrs: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
            kCVPixelBufferMetalCompatibilityKey: true,
        ]

        var newSession: VTDecompressionSession?
        let createStatus = VTDecompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            formatDescription: desc,
            decoderSpecification: nil,
            imageBufferAttributes: destinationAttrs as CFDictionary,
            outputCallback: nil,
            decompressionSessionOut: &newSession
        )

        guard createStatus == noErr, let validSession = newSession else {
            return false
        }
        self.session = validSession
        return true
    }

    private func makeSampleBuffer(
        avccPayload: Data,
        formatDescription: CMVideoFormatDescription
    ) -> CMSampleBuffer? {
        let count = avccPayload.count
        var blockBuffer: CMBlockBuffer?
        let allocStatus = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: count,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: count,
            flags: 0,
            blockBufferOut: &blockBuffer
        )
        guard allocStatus == kCMBlockBufferNoErr, let block = blockBuffer else {
            return nil
        }

        let copyStatus = avccPayload.withUnsafeBytes { rawBuf -> OSStatus in
            guard let ptr = rawBuf.baseAddress else { return kCMBlockBufferBadLengthParameterErr }
            return CMBlockBufferReplaceDataBytes(
                with: ptr,
                blockBuffer: block,
                offsetIntoDestination: 0,
                dataLength: count
            )
        }
        guard copyStatus == kCMBlockBufferNoErr else { return nil }

        frameCounter += 1
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 60),
            presentationTimeStamp: CMTime(value: frameCounter, timescale: 60),
            decodeTimeStamp: .invalid
        )
        var sampleSize = count
        var sampleBuffer: CMSampleBuffer?
        let sampleStatus = CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault,
            dataBuffer: block,
            formatDescription: formatDescription,
            sampleCount: 1,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 1,
            sampleSizeArray: &sampleSize,
            sampleBufferOut: &sampleBuffer
        )
        guard sampleStatus == noErr else { return nil }
        return sampleBuffer
    }

    private func cropWindows(
        pixelBuffer: CVPixelBuffer,
        layout: FfiLayoutSnapshot?
    ) -> [UInt32: CGImage] {
        guard let layout, !layout.slots.isEmpty else { return [:] }

        let atlasImage = CIImage(cvPixelBuffer: pixelBuffer)
        let atlasHeight = CGFloat(CVPixelBufferGetHeight(pixelBuffer))
        let atlasWidth = CGFloat(CVPixelBufferGetWidth(pixelBuffer))

        var result: [UInt32: CGImage] = [:]
        result.reserveCapacity(layout.slots.count)

        for slot in layout.slots {
            let x = CGFloat(slot.x)
            let w = CGFloat(slot.w)
            let h = CGFloat(slot.h)
            // CoreImage uses bottom-left origin; AtlasSlot uses top-left origin.
            let yBottom = atlasHeight - CGFloat(slot.y) - h
            let rect = CGRect(x: x, y: yBottom, width: w, height: h)
                .intersection(CGRect(x: 0, y: 0, width: atlasWidth, height: atlasHeight))
            guard !rect.isNull, rect.width >= 1, rect.height >= 1 else { continue }
            if let cgImage = ciContext.createCGImage(atlasImage, from: rect) {
                result[slot.winId] = cgImage
            }
        }
        return result
    }
}
