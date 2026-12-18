import AVFoundation
import CoreGraphics
import Darwin
import Foundation
import ImageIO
import StudioCore
import UniformTypeIdentifiers

public enum MediaAdmission {
    public static let maximumBytes = 256 * 1024 * 1024
    public static let maximumPhotoPixels = 24_000_000

    public enum Issue: Error, Equatable, Sendable {
        case unreadableFile, byteLimit, decodeLimit, invalidMedia, formatMismatch, exportRights
    }

    /// Immutable verified bytes. Keep original pixels and metadata in the package;
    /// apply camera orientation when decoding for display or rendering.
    public struct Admitted: Equatable, Sendable {
        public let asset: Asset
        public let bytes: Data

        public func requireExportRights() throws {
            guard asset.isExportable else { throw Issue.exportRights }
        }
    }

    public static func importFile(_ url: URL, kind: Asset.Kind, provenance: Asset.Provenance,
                                  exportUse: Asset.ExportUse, byteLimit: Int = maximumBytes) throws -> Admitted {
        let bytes = try readRegularFile(url, byteLimit: byteLimit)
        let format = try inspect(bytes, kind: kind)
        let asset = Asset(digest: Asset.sha256(of: bytes), kind: kind, format: format,
                          provenance: provenance, exportUse: exportUse)
        try asset.validate()
        return Admitted(asset: asset, bytes: bytes)
    }

    /// Independently verifies package bytes against their untrusted manifest record.
    public static func admit(_ asset: Asset, bytes: Data) throws -> Admitted {
        try checkBounds(bytes)
        try asset.verifyDigest(of: bytes)
        guard try inspect(bytes, kind: asset.kind) == asset.format else { throw Issue.formatMismatch }
        return Admitted(asset: asset, bytes: bytes)
    }

    public static func orientedPhoto(_ bytes: Data) throws -> CGImage {
        try inspectPhoto(bytes).image
    }

    static func readRegularFile(_ url: URL, byteLimit: Int = maximumBytes) throws -> Data {
        guard url.isFileURL else { throw Issue.unreadableFile }
        guard byteLimit > 0, byteLimit <= maximumBytes else { throw Issue.byteLimit }
        let fd = url.withUnsafeFileSystemRepresentation { path in
            path.map { Darwin.open($0, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC) } ?? -1
        }
        guard fd >= 0 else { throw Issue.unreadableFile }
        defer { close(fd) }
        var before = stat()
        guard fstat(fd, &before) == 0, before.st_mode & S_IFMT == S_IFREG else { throw Issue.unreadableFile }
        guard before.st_size > 0, before.st_size <= byteLimit else { throw Issue.byteLimit }
        let size = Int(before.st_size)
        var bytes = Data(count: size)
        try bytes.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) in
            guard let base = buffer.baseAddress else { throw Issue.unreadableFile }
            var offset = 0
            while offset < size {
                let count = Darwin.read(fd, base.advanced(by: offset), size - offset)
                if count == -1 && errno == EINTR { continue }
                guard count > 0 else { throw Issue.unreadableFile }
                offset += count
            }
        }
        var after = stat()
        guard fstat(fd, &after) == 0, before.st_size == after.st_size,
              before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec,
              before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec,
              before.st_ctimespec.tv_sec == after.st_ctimespec.tv_sec,
              before.st_ctimespec.tv_nsec == after.st_ctimespec.tv_nsec else { throw Issue.unreadableFile }
        return bytes
    }

    private static func checkBounds(_ bytes: Data) throws {
        guard !bytes.isEmpty, bytes.count <= maximumBytes else { throw Issue.byteLimit }
    }

    private static func inspect(_ bytes: Data, kind: Asset.Kind) throws -> Asset.Format {
        try checkBounds(bytes)
        switch kind {
        case .photo, .shotRender:
            if kind == .shotRender, bytes.count >= 8, bytes.dropFirst(4).prefix(4).elementsEqual("ftyp".utf8) {
                try inspectShotMovie(bytes)
                return .mp4
            }
            return try inspectPhoto(bytes).format
        case .narration, .music, .effect, .mix:
            let format = try audioFormat(bytes)
            try withStagedBytes(bytes, format: format) { url in
                do {
                    let (file, limit) = try openAudio(url)
                    guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4096) else {
                        throw Issue.invalidMedia
                    }
                    var frames: AVAudioFramePosition = 0
                    while frames < file.length {
                        try file.read(into: buffer, frameCount: AVAudioFrameCount(min(4096, file.length - frames)))
                        guard buffer.frameLength > 0, frames + AVAudioFramePosition(buffer.frameLength) <= limit else {
                            throw Issue.invalidMedia
                        }
                        frames += AVAudioFramePosition(buffer.frameLength)
                    }
                } catch let issue as Issue { throw issue } catch { throw Issue.invalidMedia }
            }
            return format
        case .score:
            do { _ = try ReviewScore.decodeMIDI(bytes) } catch { throw Issue.invalidMedia }
            return .mid
        }
    }

    // Coordinated package reads are synchronous. Final export separately uses async AVFoundation admission.
    private static func inspectShotMovie(_ bytes: Data) throws {
        do {
            try LocalMovieBoxes.validate(bytes, trackCount: 1)
            try withStagedBytes(bytes, format: .mp4) { file in
                let asset = AVURLAsset(url: file)
                let tracks = asset.tracks(withMediaType: .video)
                guard tracks.count == 1, let track = tracks.first, track.naturalSize == PortraitMovie.size,
                      track.preferredTransform == .identity, track.nominalFrameRate == Float(PortraitMovie.fps),
                      let description = track.formatDescriptions.first,
                      CFGetTypeID(description as CFTypeRef) == CMFormatDescriptionGetTypeID(),
                      CMFormatDescriptionGetMediaSubType(description as! CMFormatDescription) == kCMVideoCodecType_H264 else {
                    throw Issue.invalidMedia
                }
                let reader = try AVAssetReader(asset: asset)
                let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
                guard reader.canAdd(output) else { throw Issue.invalidMedia }
                reader.add(output)
                guard reader.startReading() else { throw Issue.invalidMedia }
                defer { if reader.status == .reading { reader.cancelReading() } }
                var count = 0
                while let sample = output.copyNextSampleBuffer() {
                    try Task.checkCancellation()
                    guard count < Episode.frameCount, let pixel = sample.imageBuffer,
                          CVPixelBufferGetWidth(pixel) == ShotRenderer.width, CVPixelBufferGetHeight(pixel) == ShotRenderer.height,
                          sample.presentationTimeStamp == CMTime(value: Int64(count), timescale: PortraitMovie.fps) else {
                        throw Issue.invalidMedia
                    }
                    count += 1
                }
                guard count > 0, reader.status == .completed else { throw Issue.invalidMedia }
            }
        } catch is CancellationError { throw CancellationError() }
        catch { throw Issue.invalidMedia }
    }

    private struct PhotoSource {
        let format: Asset.Format
        let source: CGImageSource
        let width: Int
        let height: Int
        let orientation: Int
    }

    private static func photoSource(_ bytes: Data) throws -> PhotoSource {
        try checkBounds(bytes)
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(bytes as CFData, options), CGImageSourceGetCount(source) == 1,
              let type = CGImageSourceGetType(source) as String? else { throw Issue.invalidMedia }
        let format: Asset.Format
        switch type {
        case UTType.png.identifier: format = .png
        case UTType.jpeg.identifier: format = .jpeg
        default: throw Issue.invalidMedia
        }
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { throw Issue.invalidMedia }
        guard width <= maximumPhotoPixels / height else { throw Issue.decodeLimit }
        let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
        guard (1...8).contains(orientation), CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else {
            throw Issue.invalidMedia
        }
        return PhotoSource(format: format, source: source, width: width, height: height, orientation: orientation)
    }

    private static func fullPhoto(_ info: PhotoSource) throws -> CGImage {
        guard let image = CGImageSourceCreateThumbnailAtIndex(info.source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(info.width, info.height)
        ] as CFDictionary),
        image.width == (info.orientation > 4 ? info.height : info.width),
        image.height == (info.orientation > 4 ? info.width : info.height) else { throw Issue.invalidMedia }
        return image
    }

    private static func inspectPhoto(_ bytes: Data) throws -> (format: Asset.Format, image: CGImage) {
        let info = try photoSource(bytes)
        return (info.format, try fullPhoto(info))
    }

    /// Oriented pixel dimensions of an admitted photo from its headers only.
    static func photoDimensions(_ bytes: Data) throws -> (width: Int, height: Int) {
        let info = try photoSource(bytes)
        return info.orientation > 4 ? (info.height, info.width) : (info.width, info.height)
    }

    /// Pixel aspect of an admitted photo without publishing a full image beyond the requested bound.
    static func photoAspectRatio(_ bytes: Data) throws -> Double {
        let info = try photoSource(bytes)
        return info.orientation > 4 ? Double(info.height) / Double(info.width) : Double(info.width) / Double(info.height)
    }

    /// Decode once per distinct asset for a frame, bounded to the largest pixels nodes can sample.
    static func preparedPhoto(_ bytes: Data, maxPixelSize: Int) throws -> CGImage {
        let info = try photoSource(bytes)
        let originalMax = max(info.width, info.height)
        let limit = min(originalMax, max(1, maxPixelSize))
        if limit == originalMax { return try fullPhoto(info) }
        guard let image = CGImageSourceCreateThumbnailAtIndex(info.source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: limit
        ] as CFDictionary), image.width > 0, image.height > 0,
        max(image.width, image.height) <= limit else { throw Issue.invalidMedia }
        return image
    }

    static func audioFormat(_ bytes: Data) throws -> Asset.Format {
        try checkBounds(bytes)
        let header = Array(bytes.prefix(12))
        guard header.count == 12 else { throw Issue.invalidMedia }
        let container = String(bytes: header[0..<4], encoding: .ascii)
        let type = String(bytes: header[8..<12], encoding: .ascii)
        let format: Asset.Format
        let order: [UInt8]
        switch (container, type) {
        case ("RIFF", "WAVE"): format = .wav; order = Array(header[4..<8].reversed())
        case ("FORM", "AIFF"), ("FORM", "AIFC"): format = .aiff; order = Array(header[4..<8])
        default: throw Issue.invalidMedia
        }
        let declaredSize = order.reduce(0) { $0 * 256 + Int($1) }
        guard declaredSize + 8 == bytes.count else { throw Issue.invalidMedia }
        return format
    }

    static func openAudio(_ url: URL) throws -> (AVAudioFile, AVAudioFramePosition) {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        guard (8_000...192_000).contains(format.sampleRate), (1...2).contains(format.channelCount),
              file.length > 0 else { throw Issue.invalidMedia }
        let limit = AVAudioFramePosition(format.sampleRate * 30)
        guard file.length <= limit else { throw Issue.decodeLimit }
        return (file, limit)
    }

    static func withStagedBytes<T>(_ bytes: Data, format: Asset.Format, perform: (URL) throws -> T) throws -> T {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "source.\(format.rawValue)")
        try bytes.write(to: file, options: .withoutOverwriting)
        return try perform(file)
    }
}
