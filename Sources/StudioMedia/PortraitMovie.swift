import AVFoundation
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import StudioCore
import Synchronization

/// Bounded portrait encoder and independent native decoder. AVFoundation owns codec work.
enum PortraitMovie {
    typealias Issue = ReviewExport.Issue
    static let fps = Int32(Episode.framesPerSecond)
    static let size = CGSize(width: ShotRenderer.width, height: ShotRenderer.height)
    /// A local sample read should finish well under a second; a longer wait means the media server stalled.
    static let readStallTimeout: Duration = .seconds(30)
    private static let outputSettings: [String: any Sendable] = [
        AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoWidthKey: ShotRenderer.width, AVVideoHeightKey: ShotRenderer.height,
        AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                                    AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                    AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
        AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 6_000_000, AVVideoExpectedSourceFrameRateKey: 30,
                                          AVVideoMaxKeyFrameIntervalKey: 30, AVVideoAllowFrameReorderingKey: false] as [String: any Sendable]
    ]

    final class FrameSource {
        private static let sceneLookAhead = max(1, min(4, ProcessInfo.processInfo.activeProcessorCount))
        private var items: [Item] = []
        private var index = 0
        private var retainedStill: CVReadOnlyPixelBuffer?
        private var stillSceneImage: CGImage?
        private var readySceneFrames: [CVReadOnlyPixelBuffer] = []

        private struct Item {
            let shot: Shot
            let existing: URL?
        }

        private let productName: String
        private let assets: [MediaAdmission.Admitted]
        private let mode: ShotRenderer.Mode
        private let language: EditionLanguage
        private let lines: [String: LocalizedText]
        private let facts: [String: LocalizedText]
        private let characters: [String: CharacterDefinition]
        private var prepared: ShotRenderer.Prepared?
        private var reader: FrameReader?
        private var sceneShotClocks: [Int: SceneDeadline.ShotClock] = [:]
        private var frameInShot = 0

        init(_ shots: [Shot], productName: String, assets: [MediaAdmission.Admitted], mode: ShotRenderer.Mode,
             in scratch: URL, language: EditionLanguage = .en,
             lines: [String: LocalizedText] = [:], facts: [String: LocalizedText] = [:],
             characters: [String: CharacterDefinition] = [:]) throws {
            self.productName = productName
            self.assets = assets
            self.mode = mode
            self.language = language
            self.lines = lines
            self.facts = facts
            self.characters = characters
            func renderAsset(_ digest: String) throws -> MediaAdmission.Admitted {
                guard let render = assets.first(where: { $0.asset.digest == digest && $0.asset.kind == .shotRender }),
                      render.asset.format == .mp4 else { throw Issue.decodeFailed }
                try render.requireExportRights()
                return render
            }
            for shot in shots {
                try Task.checkCancellation()
                _ = try ShotRenderer.checkedPhoto(for: shot, productName: productName, assets: assets, mode: mode)
                if shot.visual.template == .scene {
                    // Scene text is edition-dependent; render from the accepted SceneV1 per edition.
                    if let digest = shot.renderAssetDigest { _ = try renderAsset(digest) }
                    items.append(Item(shot: shot, existing: nil))
                } else if let digest = shot.renderAssetDigest {
                    let render = try renderAsset(digest)
                    let file = scratch.appending(path: "\(shot.id.uuidString).mp4")
                    try render.bytes.write(to: file, options: .withoutOverwriting)
                    items.append(Item(shot: shot, existing: file))
                } else {
                    items.append(Item(shot: shot, existing: nil))
                }
            }
        }

        func frame(in pool: CVMutablePixelBuffer.Pool, remaining: Int = .max) async throws -> CVReadOnlyPixelBuffer {
            try Task.checkCancellation()
            guard remaining > 0 else { throw Issue.encodeFailed }
            if !readySceneFrames.isEmpty { return readySceneFrames.removeFirst() }
            guard index < items.count else { throw Issue.encodeFailed }
            let item = items[index]
            let output: CVReadOnlyPixelBuffer
            if item.shot.visual.template == .scene {
                let renderer = try prepared ?? autoreleasepool { try prepare(item) }
                prepared = renderer
                if !renderer.isStillScene {
                    readySceneFrames = try await renderSceneBatch(in: pool, count: min(Self.sceneLookAhead, remaining))
                    return readySceneFrames.removeFirst()
                }
                output = try await stillSceneFrame(renderer, in: pool)
            } else if let file = item.existing {
                if reader == nil { reader = try await FrameReader(file) }
                guard let sample = try await reader?.next(), sample.presentationTimeStamp == CMTime(value: Int64(frameInShot), timescale: fps),
                      case let .pixelBuffer(pixel) = sample.content, pixel.size == CVImageSize(width: ShotRenderer.width, height: ShotRenderer.height) else {
                    throw Issue.decodeFailed
                }
                output = pixel
            } else if let still = retainedStill {
                output = still
            } else {
                output = try autoreleasepool {
                    let renderer = try prepared ?? prepare(item)
                    prepared = renderer
                    let pixel = try pool.makeMutablePixelBuffer(.init(allocationThreshold: 16))
                    return try Self.draw(renderer, frame: item.shot.range.start + frameInShot, into: pixel)
                }
                if item.shot.visual.template == .productCard || item.shot.visual.keyframes.count <= 1 {
                    retainedStill = output
                }
            }
            frameInShot += 1
            if frameInShot == item.shot.range.end - item.shot.range.start {
                if let reader, try await reader.next() != nil { throw Issue.decodeFailed }
                frameInShot = 0
                sceneShotClocks.removeValue(forKey: index)
                index += 1
                reader = nil
                prepared = nil
                retainedStill = nil
                stillSceneImage = nil
            }
            return output
        }

        private func stillSceneFrame(_ renderer: ShotRenderer.Prepared, in pool: CVMutablePixelBuffer.Pool) async throws
            -> CVReadOnlyPixelBuffer {
            let clock = sceneShotClocks[index] ?? SceneDeadline.ShotClock()
            guard !clock.isExpired else { throw SceneDeadline.Issue.deadlineExceeded(node: "shot") }
            if let retainedStill { return retainedStill }
            let pixel = try pool.makeMutablePixelBuffer(.init(allocationThreshold: 16))
            sceneShotClocks[index] = clock
            if let stillSceneImage { return try Self.drawScene(stillSceneImage, with: renderer, into: pixel) }

            // The first render still runs the cost gate and node/effect watchdog, even for a still.
            let image = try await renderer.guardedSceneImage(at: renderer.shot.range.start, shotClock: clock)
            let opaque = try autoreleasepool { try Self.isOpaque(image) }
            let output = try Self.drawScene(image, with: renderer, into: pixel)
            try Task.checkCancellation()
            guard !clock.isExpired else { throw SceneDeadline.Issue.deadlineExceeded(node: "shot") }
            if opaque { retainedStill = output } else { stillSceneImage = image }
            return output
        }

        // Translucent pixels can pick up the destination. Only reuse the converted Rec.709 buffer
        // if every source pixel is opaque; keep drawing into the original destination otherwise.
        private static func isOpaque(_ image: CGImage) throws -> Bool {
            if [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo) { return true }
            guard image.bitsPerPixel == 32, image.bitsPerComponent == 8,
                  image.bitmapInfo.intersection(.byteOrderMask) == .byteOrder32Big,
                  image.alphaInfo == .premultipliedLast,
                  let data = image.dataProvider?.data, let bytes = CFDataGetBytePtr(data),
                  CFDataGetLength(data) >= image.bytesPerRow * image.height else { return false }
            defer { withExtendedLifetime(data) {} }
            for y in 0..<image.height {
                try Task.checkCancellation()
                let row = bytes.advanced(by: y * image.bytesPerRow)
                for x in 0..<image.width where row[x * 4 + 3] != 255 { return false }
            }
            return true
        }

        /// Only animated scene rendering is parallel. The writer consumes buffers in index order;
        /// clip readers and retained stills stay serial. Adjacent animated scenes can share a batch.
        private func renderSceneBatch(in pool: CVMutablePixelBuffer.Pool, count: Int) async throws -> [CVReadOnlyPixelBuffer] {
            var nextIndex = index
            var nextFrame = frameInShot
            var nextRenderer = prepared
            var nextClocks = sceneShotClocks
            let frames = try await withThrowingTaskGroup(of: (Int, CVReadOnlyPixelBuffer).self) { group in
                for order in 0..<count {
                    try Task.checkCancellation()
                    guard nextIndex < items.count, items[nextIndex].shot.visual.template == .scene else { break }
                    let item = items[nextIndex]
                    let renderer = try nextRenderer ?? prepare(item)
                    if renderer.isStillScene {
                        nextRenderer = renderer
                        break
                    }
                    let pixel: CVMutablePixelBuffer
                    do { pixel = try pool.makeMutablePixelBuffer(.init(allocationThreshold: 16)) }
                    catch let error as CVError where order > 0 && error.rawValue == CVError.wouldExceedAllocationThreshold.rawValue {
                        // Publish the prefix already admitted by the pool before asking for more buffers.
                        break
                    }
                    let frame = item.shot.range.start + nextFrame
                    let shotClock: SceneDeadline.ShotClock
                    if let existing = nextClocks[nextIndex] {
                        shotClock = existing
                    } else {
                        let created = SceneDeadline.ShotClock()
                        nextClocks[nextIndex] = created
                        shotClock = created
                    }
                    // A task closure cannot consume a move-only capture directly.
                    let handoff = Mutex<CVMutablePixelBuffer?>(consume pixel)
                    group.addTask {
                        let buffer = handoff.withLock { $0.take() }
                        guard let buffer = consume buffer else { throw Issue.encodeFailed }
                        let image = try await renderer.guardedSceneImage(at: frame, shotClock: shotClock)
                        return (order, try Self.drawScene(image, with: renderer, into: buffer))
                    }
                    nextFrame += 1
                    if nextFrame == item.shot.range.end - item.shot.range.start {
                        nextClocks.removeValue(forKey: nextIndex)
                        nextIndex += 1
                        nextFrame = 0
                        nextRenderer = nil
                    } else {
                        nextRenderer = renderer
                    }
                }
                var results: [(Int, CVReadOnlyPixelBuffer)] = []
                for try await result in group { results.append(result) }
                return results.sorted(by: { $0.0 < $1.0 }).map(\.1)
            }
            try Task.checkCancellation()
            index = nextIndex
            frameInShot = nextFrame
            prepared = nextRenderer
            sceneShotClocks = nextClocks
            return frames
        }

        private static func drawScene(_ image: CGImage, with renderer: ShotRenderer.Prepared,
                                      into pixel: consuming CVMutablePixelBuffer) throws -> CVReadOnlyPixelBuffer {
            try Task.checkCancellation()
            var pixel = consume pixel
            try autoreleasepool {
                try pixel.accessUnsafeMutableRawPlaneBytes { planes in
                    guard let plane = planes.first, let context = CGContext(data: plane.bytes.baseAddress,
                        width: ShotRenderer.width, height: ShotRenderer.height, bitsPerComponent: 8,
                        bytesPerRow: plane.properties.bytesPerRow, space: ShotRenderer.colorSpace,
                        bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue) else {
                        throw Issue.encodeFailed
                    }
                    // Transparent scene pixels must composite over a defined matte, not recycled bytes.
                    context.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
                    context.fill(ShotRenderer.canvas)
                    renderer.drawSceneImage(image, in: context)
                }
            }
            return CVReadOnlyPixelBuffer(pixel)
        }

        private func prepare(_ item: Item) throws -> ShotRenderer.Prepared {
            try ShotRenderer.prepare(item.shot, productName: productName, assets: assets, mode: mode,
                                     language: language, lines: lines, facts: facts, characters: characters)
        }

        private static func draw(_ renderer: ShotRenderer.Prepared, frame: Int,
                                 into pixel: consuming CVMutablePixelBuffer) throws -> CVReadOnlyPixelBuffer {
            var pixel = consume pixel
            try pixel.accessUnsafeMutableRawPlaneBytes { planes in
                guard let plane = planes.first, let context = CGContext(data: plane.bytes.baseAddress,
                    width: ShotRenderer.width, height: ShotRenderer.height, bitsPerComponent: 8,
                    bytesPerRow: plane.properties.bytesPerRow, space: ShotRenderer.colorSpace,
                    bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue) else {
                    throw Issue.encodeFailed
                }
                try renderer.draw(frame: frame, in: context)
            }
            return CVReadOnlyPixelBuffer(pixel)
        }
    }

    private final class FrameReader: @unchecked Sendable {
        typealias Sample = CMReadySampleBuffer<CMSampleBuffer.DynamicContent>
        private let reader: AVAssetReader
        private let output: AVAssetReaderTrackOutput
        private let queue = DispatchQueue(label: "CamStudio.PortraitMovie.FrameReader")
        private let stallTimeout: Duration

        init(_ file: URL, stallTimeout: Duration = PortraitMovie.readStallTimeout) async throws {
            let asset = AVURLAsset(url: file)
            let tracks: [AVAssetTrack]
            do { tracks = try await asset.loadTracks(withMediaType: .video) }
            catch is CancellationError { throw CancellationError() }
            catch { throw Issue.decodeFailed }
            guard tracks.count == 1, let track = tracks.first else { throw Issue.decodeFailed }
            let naturalSize: CGSize, transform: CGAffineTransform
            do {
                naturalSize = try await track.load(.naturalSize)
                transform = try await track.load(.preferredTransform)
            } catch is CancellationError { throw CancellationError() }
            catch { throw Issue.decodeFailed }
            guard naturalSize == size, transform == .identity else { throw Issue.decodeFailed }
            let reader: AVAssetReader
            do { reader = try AVAssetReader(asset: asset) }
            catch { throw Issue.decodeFailed }
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
            guard reader.canAdd(output) else { throw Issue.decodeFailed }
            reader.add(output)
            do { try reader.start() }
            catch { throw Issue.decodeFailed }
            guard reader.status == .reading else { throw Issue.decodeFailed }
            self.reader = reader
            self.output = output
            self.stallTimeout = stallTimeout
        }

        deinit { reader.cancelReading() }

        func next() async throws -> Sample? {
            let reader = UncheckedSendable(value: reader)
            let output = UncheckedSendable(value: output)
            return try await PortraitMovie.boundedRead(queue: queue, stallTimeout: stallTimeout,
                cancel: { reader.value.cancelReading() }) {
                guard let sample = output.value.copyNextSampleBuffer() else {
                    guard reader.value.status == .completed else { throw Issue.decodeFailed }
                    return nil
                }
                guard reader.value.status == .reading || reader.value.status == .completed else {
                    throw Issue.decodeFailed
                }
                return CMReadySampleBuffer(unsafeBuffer: sample)
            }
        }
    }

    /// Runs a blocking AVAssetReader read off the cooperative pool and fails at the deadline
    /// (or on task cancellation) even if `copyNextSampleBuffer` never wakes.
    static func boundedRead<Value: Sendable>(queue: DispatchQueue, stallTimeout: Duration,
        cancel: @escaping @Sendable () -> Void,
        read: @escaping @Sendable () throws -> Value) async throws -> Value {
        try Task.checkCancellation()
        let gate = ReadGate<Value>()
        let parts = stallTimeout.components
        let nanoseconds = max(0, parts.seconds) * 1_000_000_000 + max(0, parts.attoseconds) / 1_000_000_000
        let timer = UncheckedSendable(value: DispatchWorkItem {
            if gate.finish(.failure(Issue.decodeFailed)) { cancel() }
        })
        // A libdispatch deadline still fires when the cooperative pool is saturated with media work.
        DispatchQueue.global(qos: .utility).asyncAfter(
            deadline: .now() + .nanoseconds(Int(min(nanoseconds, Int64(Int.max)))), execute: timer.value)
        defer { timer.value.cancel() }
        queue.async {
            do { gate.finish(.success(try read())) }
            catch { gate.finish(.failure(error)) }
        }
        let value = try await withTaskCancellationHandler {
            try await gate.wait()
        } onCancel: {
            if gate.finish(.failure(CancellationError())) { cancel() }
        }
        try Task.checkCancellation()
        return value
    }

    private final class ReadGate<Value: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Value, Error>?
        private var result: Result<Value, Error>?

        @discardableResult
        func finish(_ result: Result<Value, Error>) -> Bool {
            lock.lock()
            guard self.result == nil else { lock.unlock(); return false }
            if let continuation {
                self.continuation = nil
                lock.unlock()
                continuation.resume(with: result)
            } else {
                self.result = result
                lock.unlock()
            }
            return true
        }

        func wait() async throws -> Value {
            try await withCheckedThrowingContinuation { continuation in
                lock.lock()
                if let result {
                    lock.unlock()
                    continuation.resume(with: result)
                } else {
                    self.continuation = continuation
                    lock.unlock()
                }
            }
        }
    }

    static func write(to url: URL, frameCount: Int, audio: [Float]?, source: FrameSource,
                      progress: @escaping (Int) -> Void = { _ in }) async throws {
        guard (1...Episode.frameCount).contains(frameCount) else { throw Issue.timingOutOfRange }
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: outputSettings)
        let attributes = CVPixelBufferCreationAttributes(pixelFormatType: .init(rawValue: kCVPixelFormatType_32BGRA),
                                                         size: .init(width: ShotRenderer.width, height: ShotRenderer.height),
                                                         compatibility: [.cgBitmapContext])
        guard writer.canAdd(video) else { throw Issue.encodeFailed }
        let pixels = writer.inputPixelBufferReceiver(for: video, pixelBufferAttributes: attributes)
        let sound: AVAssetWriterInput.SampleBufferReceiver?
        let audioInput: AVAssetWriterInput?
        let pcmFormat: CMAudioFormatDescription?
        if audio != nil {
            let format = try makePCMFormat()
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: ReviewAudio.sampleRate,
                AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 192_000
            ], sourceFormatHint: format)
            guard writer.canAdd(input) else { throw Issue.encodeFailed }
            sound = writer.inputReceiver(for: input)
            audioInput = input
            pcmFormat = format
        } else { sound = nil; audioInput = nil; pcmFormat = nil }
        try writer.start()
        writer.startSession(atSourceTime: .zero)
        defer { if writer.status == .writing { writer.cancelWriting() } }
        guard let pool = pixels.pixelBufferPool else { throw Issue.encodeFailed }
        let deadline = ContinuousClock.now + .seconds(180)
        let writerBox = UncheckedSendable(value: writer)
        let videoInputBox = UncheckedSendable(value: video)
        let audioInputBox = audioInput.map { UncheckedSendable(value: $0) }
        let videoReady = ReadinessSignal()
        let audioReady = ReadinessSignal()
        let videoReadyBox = UncheckedSendable(value: videoReady)
        let audioReadyBox = UncheckedSendable(value: audioReady)
        let soundInput = sound.map { UncheckedSendable(value: $0) }
        let formatInput = pcmFormat.map { UncheckedSendable(value: $0) }
        // Observing readiness (the documented KVO signal) is the equivalent of requestMediaDataWhenReady
        // without a 2 ms poll. The receiver's async append can stall forever with concurrent writers.
        let videoObservation = video.observe(\.isReadyForMoreMediaData, options: [.initial, .new]) { input, _ in
            if input.isReadyForMoreMediaData { videoReady.notify() }
        }
        let audioObservation = audioInput.map { input in
            input.observe(\.isReadyForMoreMediaData, options: [.initial, .new]) { observed, _ in
                if observed.isReadyForMoreMediaData { audioReady.notify() }
            }
        }
        let statusObservation = writer.observe(\.status, options: [.initial, .new]) { observed, _ in
            if observed.status != .writing { videoReady.notify(); audioReady.notify() }
        }
        defer {
            videoObservation.invalidate()
            audioObservation?.invalidate()
            statusObservation.invalidate()
        }
        // A stalled wait must still fail at the 180 s deadline: waking the signals makes the producers
        // re-check the clock and writer status, then throw encodeFailed.
        let watchdog = Task {
            do {
                try await Task.sleep(until: deadline, clock: .continuous)
                videoReadyBox.value.cancel()
                audioReadyBox.value.cancel()
                writerBox.value.cancelWriting()
            } catch {}
        }
        defer { watchdog.cancel() }
        let audioFrames = (audio?.count ?? 0) / 2
        let pixelsInput = UncheckedSendable(value: pixels)
        let sourceInput = UncheckedSendable(value: source)
        let poolInput = UncheckedSendable(value: pool)
        let progressInput = UncheckedSendable(value: progress)
        // Video and audio need independent producers: either input can run ahead of the other, and
        // awaiting both from one loop deadlocks the writer once the leading input's queue is full.
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                var nextFrame = 0
                var stagedFrame: CVReadOnlyPixelBuffer?
                while nextFrame < frameCount {
                    try Task.checkCancellation()
                    guard ContinuousClock.now < deadline, writerBox.value.status == .writing else { throw Issue.encodeFailed }
                    if stagedFrame == nil {
                        while true {
                            do {
                                stagedFrame = try await sourceInput.value.frame(in: poolInput.value, remaining: frameCount - nextFrame)
                                break
                            } catch let error as CVError where error.rawValue == CVError.wouldExceedAllocationThreshold.rawValue {
                                try await Task.sleep(for: .milliseconds(2))
                            }
                        }
                    }
                    try await waitUntilReady(videoInputBox.value, signal: videoReady,
                                             writer: writerBox, deadline: deadline)
                    guard let frame = stagedFrame else { continue }
                    if try pixelsInput.value.appendImmediately(frame, with: CMTime(value: Int64(nextFrame), timescale: fps)) {
                        stagedFrame = nil
                        nextFrame += 1
                        try autoreleasepool {
                            progressInput.value(nextFrame)
                            if nextFrame.isMultiple(of: Int(fps)),
                               let fileSize = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                               fileSize > ReviewExport.maximumMovieBytes { throw Issue.outputLimit }
                        }
                        if nextFrame == frameCount { pixelsInput.value.finish() }
                    }
                }
            }
            if let audio, let soundInput, let formatInput, let audioInputBox {
                group.addTask {
                    var nextAudio = 0
                    var pending: (count: Int, sample: CMReadySampleBuffer<CMSampleBuffer.DynamicContent>)?
                    while nextAudio < audioFrames {
                        try Task.checkCancellation()
                        guard ContinuousClock.now < deadline, writerBox.value.status == .writing else { throw Issue.encodeFailed }
                        if pending == nil {
                            let count = min(4096, audioFrames - nextAudio)
                            pending = (count, try autoreleasepool {
                                try pcmBuffer(audio, start: nextAudio, count: count, format: formatInput.value)
                            })
                        }
                        try await waitUntilReady(audioInputBox.value, signal: audioReady,
                                                 writer: writerBox, deadline: deadline)
                        guard let active = pending else { continue }
                        if try soundInput.value.appendImmediately(active.sample) {
                            nextAudio += active.count
                            pending = nil
                            if nextAudio == audioFrames { soundInput.value.finish() }
                        }
                    }
                }
            }
            do {
                while try await group.next() != nil {}
            } catch {
                group.cancelAll()
                videoReady.cancel()
                audioReady.cancel()
                throw error
            }
        }
        watchdog.cancel()
        try Task.checkCancellation()
        writer.endSession(atSourceTime: CMTime(value: Int64(frameCount), timescale: fps))
        await writer.finishWriting()
        try Task.checkCancellation()
        guard writer.status == .completed else { throw Issue.encodeFailed }
    }

    private static func waitUntilReady(_ input: AVAssetWriterInput, signal: ReadinessSignal,
                                       writer: UncheckedSendable<AVAssetWriter>,
                                       deadline: ContinuousClock.Instant) async throws {
        while true {
            try Task.checkCancellation()
            guard ContinuousClock.now < deadline, writer.value.status == .writing else { throw Issue.encodeFailed }
            if input.isReadyForMoreMediaData { return }
            _ = await signal.wait()
        }
    }

    private static func makePCMFormat() throws -> CMAudioFormatDescription {
        var stream = AudioStreamBasicDescription(mSampleRate: Double(ReviewAudio.sampleRate), mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, mBytesPerPacket: 8, mFramesPerPacket: 1,
            mBytesPerFrame: 8, mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
        var result: CMAudioFormatDescription?
        guard CMAudioFormatDescriptionCreate(allocator: kCFAllocatorDefault, asbd: &stream, layoutSize: 0, layout: nil,
                                             magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &result) == noErr,
              let result else { throw Issue.encodeFailed }
        return result
    }

    private static func pcmBuffer(_ audio: [Float], start: Int, count: Int,
                                  format: CMAudioFormatDescription) throws -> CMReadySampleBuffer<CMSampleBuffer.DynamicContent> {
        let byteCount = count * 8
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: byteCount,
            blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0, dataLength: byteCount,
            flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block) == noErr, let block else { throw Issue.encodeFailed }
        let status = audio.withUnsafeBytes { bytes in
            CMBlockBufferReplaceDataBytes(with: bytes.baseAddress!.advanced(by: start * 8), blockBuffer: block,
                                          offsetIntoDestination: 0, dataLength: byteCount)
        }
        var sample: CMSampleBuffer?
        guard status == noErr, CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: kCFAllocatorDefault,
            dataBuffer: block, formatDescription: format, sampleCount: count,
            presentationTimeStamp: CMTime(value: Int64(start), timescale: Int32(ReviewAudio.sampleRate)),
            packetDescriptions: nil, sampleBufferOut: &sample) == noErr, let sample else { throw Issue.encodeFailed }
        return CMReadySampleBuffer(unsafeBuffer: sample)
    }

    static func check(_ url: URL, frameCount: Int, hasAudio: Bool,
                      stallTimeout: Duration = PortraitMovie.readStallTimeout) async throws {
        let bytes = try MediaAdmission.readRegularFile(url, byteLimit: ReviewExport.maximumMovieBytes)
        try LocalMovieBoxes.validate(bytes, trackCount: hasAudio ? 2 : 1)
        let asset = AVURLAsset(url: url)
        let expected = Double(frameCount) / Double(fps)
        let tolerance = 1 / Double(fps) + 0.000_001
        guard abs((try await asset.load(.duration)).seconds - expected) <= tolerance else { throw Issue.timingOutOfRange }
        let videos = try await asset.loadTracks(withMediaType: .video)
        let sounds = try await asset.loadTracks(withMediaType: .audio)
        guard videos.count == 1, let video = videos.first, sounds.count == (hasAudio ? 1 : 0),
              try await video.load(.nominalFrameRate) == Float(fps),
              let description = try await video.load(.formatDescriptions).first,
              CMFormatDescriptionGetMediaSubType(description) == kCMVideoCodecType_H264,
              CMFormatDescriptionGetExtension(description, extensionKey: kCMFormatDescriptionExtension_ColorPrimaries) as? String == AVVideoColorPrimaries_ITU_R_709_2,
              CMFormatDescriptionGetExtension(description, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String == AVVideoTransferFunction_ITU_R_709_2,
              CMFormatDescriptionGetExtension(description, extensionKey: kCMFormatDescriptionExtension_YCbCrMatrix) as? String == AVVideoYCbCrMatrix_ITU_R_709_2 else { throw Issue.decodeFailed }
        if let audio = sounds.first {
            let range = try await audio.load(.timeRange)
            guard abs(range.start.seconds) <= tolerance, abs(range.end.seconds - expected) <= tolerance,
                  let format = try await audio.load(.formatDescriptions).first,
                  CMFormatDescriptionGetMediaSubType(format) == kAudioFormatMPEG4AAC,
                  let stream = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee,
                  stream.mSampleRate == Double(ReviewAudio.sampleRate), stream.mChannelsPerFrame == 2 else { throw Issue.decodeFailed }
        }
        let reader = try await FrameReader(url, stallTimeout: stallTimeout)
        var count = 0
        while let sample = try await reader.next() {
            try Task.checkCancellation()
            guard count < frameCount, case .pixelBuffer = sample.content,
                  sample.presentationTimeStamp == CMTime(value: Int64(count), timescale: fps) else { throw Issue.timingOutOfRange }
            count += 1
        }
        guard count == frameCount else { throw Issue.timingOutOfRange }
    }

    /// One-shot readiness wake-up from a KVO callback to the async producer; cancellation also resumes it.
    private final class ReadinessSignal: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Bool, Never>?
        private var pending = false
        private var cancelled = false

        func notify() {
            lock.lock()
            pending = true
            if let continuation {
                self.continuation = nil
                lock.unlock()
                continuation.resume(returning: true)
            } else {
                lock.unlock()
            }
        }

        func cancel() {
            lock.lock()
            cancelled = true
            pending = true
            if let continuation {
                self.continuation = nil
                lock.unlock()
                continuation.resume(returning: false)
            } else {
                lock.unlock()
            }
        }

        func wait() async -> Bool {
            await withTaskCancellationHandler {
                await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                    lock.lock()
                    if cancelled {
                        lock.unlock()
                        continuation.resume(returning: false)
                    } else if pending {
                        pending = false
                        lock.unlock()
                        continuation.resume(returning: true)
                    } else {
                        self.continuation = continuation
                        lock.unlock()
                    }
                }
            } onCancel: {
                self.cancel()
            }
        }
    }

    private struct UncheckedSendable<T>: @unchecked Sendable { let value: T }

}
