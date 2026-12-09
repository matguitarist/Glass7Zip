import Foundation

/// Scratch space for Quick Look previews, drag-outs and staged new entries.
/// Everything lives under one folder that's wiped at launch and quit, so a
/// crash or force-quit doesn't leave extracted files behind for good.
enum TempWorkspace {
    static let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("Glass7Zip", isDirectory: true)

    static func makeDirectory() throws -> URL {
        let directory = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    static func removeAll() {
        try? FileManager.default.removeItem(at: root)
    }
}
