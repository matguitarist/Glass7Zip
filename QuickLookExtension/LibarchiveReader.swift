import Foundation

enum LibarchiveError: LocalizedError {
    case openFailed(String)

    var errorDescription: String? {
        switch self {
        case .openFailed(let message):
            return message
        }
    }
}

/// Reads archive contents directly via the system libarchive, since the
/// sandboxed Quick Look extension can't exec an external `7zz` subprocess.
enum LibarchiveReader {
    static func listEntries(at url: URL) throws -> [ArchiveEntry] {
        guard let archive = archive_read_new() else {
            throw LibarchiveError.openFailed("Could not allocate archive reader")
        }
        defer {
            archive_read_close(archive)
            archive_read_free(archive)
        }

        archive_read_support_format_all(archive)
        archive_read_support_filter_all(archive)

        let openResult = url.path.withCString { cPath in
            archive_read_open_filename(archive, cPath, 65536)
        }
        guard openResult == SHIM_ARCHIVE_OK || openResult == SHIM_ARCHIVE_WARN else {
            let message = archive_error_string(archive).map { String(cString: $0) } ?? "Failed to open archive"
            throw LibarchiveError.openFailed(message)
        }

        var entries: [ArchiveEntry] = []
        while true {
            var entryPointer: OpaquePointer?
            let result = archive_read_next_header(archive, &entryPointer)
            if result == SHIM_ARCHIVE_EOF { break }
            guard result == SHIM_ARCHIVE_OK || result == SHIM_ARCHIVE_WARN, let entryPointer else { break }

            // Prefer UTF-8 pathname so non-ASCII filenames work under the sandboxed C locale.
            let pathCString = archive_entry_pathname_utf8(entryPointer) ?? archive_entry_pathname(entryPointer)
            guard let pathCString else {
                archive_read_data_skip(archive)
                continue
            }
            let path = String(cString: pathCString)
            guard !path.isEmpty else {
                archive_read_data_skip(archive)
                continue
            }

            let isDirectory = path.hasSuffix("/") || archive_entry_filetype(entryPointer) == mode_t(0o040000)
            let size = archive_entry_size_is_set(entryPointer) != 0 ? archive_entry_size(entryPointer) : 0
            let mtime = archive_entry_mtime(entryPointer)
            let modified = mtime > 0 ? Date(timeIntervalSince1970: TimeInterval(mtime)) : nil

            let entry = ArchiveEntry(
                path: path,
                isDirectory: isDirectory,
                size: size,
                compressedSize: 0,
                modified: modified
            )
            if !entry.path.isEmpty {
                entries.append(entry)
            }
            archive_read_data_skip(archive)
        }
        return entries
    }
}
