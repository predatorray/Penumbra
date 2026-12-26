import XCTest
@testable import PenumbraCore

final class EmbeddedPreviewTests: XCTestCase {
    /// Start of a JPEG: just enough for its size to be read. `frame` is the SOF marker.
    private func jpeg(_ width: Int, _ height: Int, frame: UInt8 = 0xC0) -> [UInt8] {
        [0xFF, 0xD8, 0xFF, 0xE0, 0, 4, 0, 0, 0xFF, frame, 0, 11, 8, UInt8(height >> 8), UInt8(height & 255),
         UInt8(width >> 8), UInt8(width & 255), 1, 1, 0x11, 0, 0xFF, 0xD9]
    }

    /// Laid out like a Sony ARW: a small preview first, sensor data in a subdirectory, the full-size JPEG last.
    private func raw(littleEndian: Bool = true, lastDirectoryPointsTo next: Int = 0) -> (file: Data, full: Range<Int>) {
        func bytes(_ value: Int, _ size: Int) -> [UInt8] {
            let low = (0..<size).map { UInt8(value >> (8 * $0) & 255) }
            return littleEndian ? low : low.reversed()
        }
        func directory(_ tags: [(Int, Int)], next: Int) -> [UInt8] {
            bytes(tags.count, 2) + tags.flatMap { bytes($0.0, 2) + bytes(4, 2) + bytes(1, 4) + bytes($0.1, 4) } + bytes(next, 4)
        }
        let small = jpeg(1616, 1080), sensor = jpeg(9000, 9000, frame: 0xC3), full = jpeg(7008, 4672)
        let first = 8, sub = first + 54, second = sub + 42, data = second + 30
        let sensorStart = data + small.count, fullStart = sensorStart + sensor.count
        var file: [UInt8] = littleEndian ? [0x49, 0x49] : [0x4D, 0x4D]
        file += bytes(42, 2) + bytes(first, 4)
        file += directory([(0x112, 6), (0x14A, sub), (0x201, data), (0x202, small.count)], next: second)
        file += directory([(0x103, 7), (0x111, sensorStart), (0x117, sensor.count)], next: 0)
        file += directory([(0x201, fullStart), (0x202, full.count)], next: next)
        file += small + sensor + full
        return (Data(file), fullStart..<(fullStart + full.count))
    }

    func testFindsTheFullSizeJPEGAndNotTheSensorData() {
        for littleEndian in [true, false] {
            let (file, full) = raw(littleEndian: littleEndian)
            XCTAssertEqual(EmbeddedPreview.largest(in: file), EmbeddedPreview(range: full, width: 7008, height: 4672, orientation: 6))
        }
    }

    func testDirectoriesThatPointInCirclesEnd() {
        XCTAssertEqual(EmbeddedPreview.largest(in: raw(lastDirectoryPointsTo: 8).file)?.width, 7008)
    }

    func testDamagedFilesAreSurvived() {
        let file = raw().file
        for length in 0..<file.count { _ = EmbeddedPreview.largest(in: file.prefix(length)) }
        for index in file.indices {
            for value: UInt8 in [0, 0x7F, 0xFF] {
                var damaged = file
                damaged[index] = value
                if let found = EmbeddedPreview.largest(in: damaged) { XCTAssertLessThanOrEqual(found.range.upperBound, file.count) }
            }
        }
    }

    func testOtherFilesHaveNone() {
        XCTAssertNil(EmbeddedPreview.largest(in: Data()))
        XCTAssertNil(EmbeddedPreview.largest(in: Data(jpeg(100, 100))))
    }
}
