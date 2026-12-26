import Foundation

/// The finished JPEG a camera stores inside a RAW file.
///
/// Apple's decoder doesn't know every camera, nor every compression mode of those it does know. The
/// JPEG is the only picture left then, and many cameras store it at full resolution. Covers RAW
/// formats laid out as TIFF, such as ARW, NEF, CR2 and DNG.
struct EmbeddedPreview: Equatable {
    /// Where the JPEG sits in the file.
    let range: Range<Int>
    let width: Int
    let height: Int
    /// EXIF orientation of the photo, 1-8. The JPEG itself is stored as the sensor saw it.
    let orientation: Int

    /// The largest JPEG in the file that an ordinary decoder can read.
    static func largest(in file: Data) -> EmbeddedPreview? {
        file.withUnsafeBytes { TIFFReader(bytes: $0)?.largestPreview() }
    }
}

private struct TIFFReader {
    private enum Tag {
        static let compression = 0x103, stripOffsets = 0x111, orientation = 0x112, stripByteCounts = 0x117
        static let subdirectories = 0x14A, jpegOffset = 0x201, jpegLength = 0x202
    }

    private let bytes: UnsafeRawBufferPointer
    private let isLittleEndian: Bool

    init?(bytes: UnsafeRawBufferPointer) {
        guard bytes.count >= 8 else { return nil }
        switch (bytes[0], bytes[1]) {
        case (0x49, 0x49): isLittleEndian = true
        case (0x4D, 0x4D): isLittleEndian = false
        default: return nil
        }
        self.bytes = bytes
        guard integer(at: 2, size: 2) == 42 else { return nil }
    }

    func largestPreview() -> EmbeddedPreview? {
        var pending = [integer(at: 4, size: 4) ?? 0], visited: Set<Int> = []
        var orientation: Int?
        var best: (range: Range<Int>, width: Int, height: Int)?
        // Offsets come from the file, so a damaged one may point in circles.
        while let offset = pending.popLast(), visited.count < 64 {
            guard offset > 0, visited.insert(offset).inserted, let directory = directory(at: offset) else { continue }
            if orientation == nil, let value = directory.tags[Tag.orientation]?.first, (1...8).contains(value) { orientation = value }
            if let range = jpegRange(directory.tags), let size = jpegSize(range),
               size.width * size.height > (best.map { $0.width * $0.height } ?? 0) {
                best = (range, size.width, size.height)
            }
            // The main chain goes last so it is read first: the first directory describes the photo.
            pending += directory.tags[Tag.subdirectories] ?? []
            pending.append(directory.next)
        }
        return best.map { EmbeddedPreview(range: $0.range, width: $0.width, height: $0.height, orientation: orientation ?? 1) }
    }

    private func integer(at offset: Int, size: Int) -> Int? {
        guard offset >= 0, offset <= bytes.count - size else { return nil }
        return (0..<size).reduce(0) { $0 | Int(bytes[offset + $1]) << (8 * (isLittleEndian ? $1 : size - 1 - $1)) }
    }

    /// The tags this reader cares about, and the offset of the next directory.
    private func directory(at offset: Int) -> (tags: [Int: [Int]], next: Int)? {
        guard let count = integer(at: offset, size: 2) else { return nil }
        var tags: [Int: [Int]] = [:]
        for index in 0..<count {
            let entry = offset + 2 + index * 12
            guard let tag = integer(at: entry, size: 2), let type = integer(at: entry + 2, size: 2),
                  let length = integer(at: entry + 4, size: 4) else { return nil }
            // SHORT, LONG and IFD. Long lists are image strips, which are never a whole JPEG.
            guard let size = [3: 2, 4: 4, 13: 4][type], (1...16).contains(length) else { continue }
            guard let start = length * size > 4 ? integer(at: entry + 8, size: 4) : entry + 8 else { continue }
            tags[tag] = (0..<length).compactMap { integer(at: start + $0 * size, size: size) }
        }
        return (tags, integer(at: offset + 2 + count * 12, size: 4) ?? 0)
    }

    private func jpegRange(_ tags: [Int: [Int]]) -> Range<Int>? {
        var place = (tags[Tag.jpegOffset], tags[Tag.jpegLength])
        if place.0 == nil, let compression = tags[Tag.compression]?.first, compression == 6 || compression == 7 {
            place = (tags[Tag.stripOffsets], tags[Tag.stripByteCounts])
        }
        guard let offsets = place.0, let lengths = place.1, offsets.count == 1, lengths.count == 1,
              lengths[0] > 4, offsets[0] <= bytes.count - lengths[0] else { return nil }
        return offsets[0]..<(offsets[0] + lengths[0])
    }

    /// Reads the size from the frame header. Nil for lossless JPEG, which holds sensor data.
    private func jpegSize(_ range: Range<Int>) -> (width: Int, height: Int)? {
        func bigEndian(_ offset: Int) -> Int { Int(bytes[offset]) << 8 | Int(bytes[offset + 1]) }
        guard bigEndian(range.lowerBound) == 0xFFD8 else { return nil }
        var offset = range.lowerBound + 2
        while offset + 9 <= range.upperBound, bytes[offset] == 0xFF {
            switch bytes[offset + 1] {
            case 0xC0, 0xC1, 0xC2: return (bigEndian(offset + 7), bigEndian(offset + 5))
            case 0xC3, 0xC5...0xC7, 0xC9...0xCB, 0xCD...0xCF, 0xD9, 0xDA: return nil
            case 0xFF: offset += 1
            default: offset += 2 + bigEndian(offset + 2)
            }
        }
        return nil
    }
}
