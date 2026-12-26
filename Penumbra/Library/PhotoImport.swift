import CoreTransferable
import Foundation
import UniformTypeIdentifiers

/// A photo handed over by Photos, Files or a drag. Copied right away, since the original is only
/// ours for a moment. The file arrives untouched, so RAW stays RAW.
struct ImportedPhoto: Transferable {
    let url: URL
    let name: String
    /// Where it is in the device's library, when it came from there.
    var assetID: String?

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let copy = folder.appendingPathComponent(received.file.lastPathComponent)
            try FileManager.default.copyItem(at: received.file, to: copy)
            return ImportedPhoto(url: copy, name: received.file.deletingPathExtension().lastPathComponent)
        }
    }

    func discard() { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
}
