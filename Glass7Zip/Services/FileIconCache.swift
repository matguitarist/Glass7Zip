import AppKit
import UniformTypeIdentifiers

/// Caches native macOS file-type icons by extension so table and grid scrolling
/// avoids repeated Launch Services lookups.
@MainActor
enum FileIconCache {
    private static var byExtension: [String: NSImage] = [:]
    private static let folderIcon: NSImage = NSWorkspace.shared.icon(for: .folder)
    private static let genericFileIcon: NSImage = NSWorkspace.shared.icon(for: .data)

    static func icon(for entry: ArchiveEntry) -> NSImage {
        if entry.isDirectory {
            return folderIcon
        }
        let ext = entry.fileExtension
        guard !ext.isEmpty else { return genericFileIcon }
        if let cached = byExtension[ext] {
            return cached
        }
        let image: NSImage
        if let type = UTType(filenameExtension: ext) {
            image = NSWorkspace.shared.icon(for: type)
        } else {
            image = genericFileIcon
        }
        byExtension[ext] = image
        return image
    }
}
