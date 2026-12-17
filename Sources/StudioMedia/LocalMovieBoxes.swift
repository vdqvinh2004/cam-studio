import Foundation

/// Reject reference movies before giving package bytes to AVFoundation. Only the two local ISO-BMFF
/// files written by the slice are accepted: a video-only shot or a video/AAC export.
enum LocalMovieBoxes {
    private struct Box {
        let kind: String
        let payload: Range<Int>
    }

    static func validate(_ input: Data, trackCount: Int) throws {
        typealias Issue = ReviewExport.Issue
        guard (32...ReviewExport.maximumMovieBytes).contains(input.count) else { throw Issue.outputLimit }
        let data = Data(input)
        let top = try children(data, in: 0..<data.count)
        guard top.first?.kind == "ftyp", top.filter({ $0.kind == "moov" }).count == 1,
              top.filter({ $0.kind == "mdat" }).count == 1,
              top.allSatisfy({ ["ftyp", "moov", "mdat", "free", "wide", "skip"].contains($0.kind) }),
              let moov = top.first(where: { $0.kind == "moov" }) else { throw Issue.decodeFailed }
        let movie = try children(data, in: moov.payload)
        let tracks = movie.filter { $0.kind == "trak" }
        guard tracks.count == trackCount, movie.allSatisfy({ ["mvhd", "trak", "udta", "meta", "free", "iods"].contains($0.kind) }) else {
            throw Issue.decodeFailed
        }
        func find(_ kind: String, in box: Box) throws -> Box {
            let matches = try children(data, in: box.payload).filter { $0.kind == kind }
            guard matches.count == 1, let first = matches.first else { throw Issue.decodeFailed }
            return first
        }
        for track in tracks {
            let media = try find("mdia", in: track)
            let mediaInfo = try find("minf", in: media)
            let dataInfo = try find("dinf", in: mediaInfo)
            let references = try find("dref", in: dataInfo).payload
            guard references.count == 20, data[references].elementsEqual([
                0, 0, 0, 0, 0, 0, 0, 1, // exactly one reference entry
                0, 0, 0, 12, 0x75, 0x72, 0x6c, 0x20, 0, 0, 0, 1 // self-contained url box; no external URL
            ]) else { throw Issue.decodeFailed }
        }
    }

    private static func children(_ data: Data, in range: Range<Int>) throws -> [Box] {
        var cursor = range.lowerBound
        var boxes: [Box] = []
        while cursor < range.upperBound {
            let available = range.upperBound - cursor
            guard available >= 8, boxes.count < 64 else { throw ReviewExport.Issue.decodeFailed }
            var size = data[cursor..<(cursor + 4)].reduce(0) { $0 * 256 + Int($1) }
            var header = 8
            if size == 1 {
                guard available >= 16, data[(cursor + 8)..<(cursor + 12)].allSatisfy({ $0 == 0 }) else {
                    throw ReviewExport.Issue.decodeFailed
                }
                header = 16
                size = data[(cursor + 12)..<(cursor + 16)].reduce(0) { $0 * 256 + Int($1) }
            }
            guard size >= header, size <= available,
                  let kind = String(bytes: data[(cursor + 4)..<(cursor + 8)], encoding: .ascii) else {
                throw ReviewExport.Issue.decodeFailed
            }
            boxes.append(Box(kind: kind, payload: (cursor + header)..<(cursor + size)))
            cursor += size
        }
        return boxes
    }
}
