import ArchiveKit
import Foundation

extension Notification.Name {
    static let archiveDragExportFailed = Notification.Name("archiveDragExportFailed")
}

/// Immutable snapshot captured when a drag starts so background file-promise
/// fulfilment never races with MainActor state mutations.
struct DragPayload: Sendable {
    let entryPath: String
    let entryName: String
    let isDirectory: Bool
    let archiveURL: URL
    let password: String?
}

/// Fulfils a file promise for one archive entry (file or folder) dragged out
/// to Finder. Shared by the list and grid views.
enum DragExport {
    static let needsPasswordKey = "needsPassword"

    /// Runs on the file-promise operation queue, never the main thread.
    static func write(payload: DragPayload, to url: URL) throws {
        guard ArchiveEntry.isSafeRelativePath(payload.entryPath),
              Zip.unsafeEntry([payload.entryPath]) == nil else {
            throw SevenZipError.unsafePath(payload.entryPath)
        }

        // Fast path: extract unencrypted single files from a .zip directly in Swift
        // via ArchiveKit without spawning 7zz or staging a temporary folder.
        if !payload.isDirectory,
           payload.password == nil,
           payload.archiveURL.pathExtension.lowercased() == "zip",
           Zip.isZip(payload.archiveURL) {
            do {
                if FileManager.default.fileExists(atPath: url.path) {
                    try FileManager.default.removeItem(at: url)
                }
                try Zip.extractSync(payload.entryPath, from: payload.archiveURL, to: url)
                return
            } catch {
                // Fall back to 7zz (e.g. encrypted entry or non-deflate method).
            }
        }

        let tempDir = try TempWorkspace.makeDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        do {
            try SevenZipService.extractSynchronously(
                paths: [payload.entryPath],
                from: payload.archiveURL,
                to: tempDir,
                password: payload.password
            )
            let extracted = tempDir.appendingPathComponent(payload.entryPath)
            guard FileManager.default.fileExists(atPath: extracted.path) else {
                throw CocoaError(.fileNoSuchFile)
            }
            if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
            try FileManager.default.moveItem(at: extracted, to: url)
        } catch {
            let needsPassword = (error as? SevenZipError).map { $0 == .passwordRequired || $0 == .wrongPassword } ?? false
            NotificationCenter.default.post(
                name: .archiveDragExportFailed,
                object: nil,
                userInfo: ["message": error.localizedDescription, needsPasswordKey: needsPassword]
            )
            throw error
        }
    }
}
