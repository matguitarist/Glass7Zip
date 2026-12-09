import Foundation

struct ArchiveEntry: Identifiable, Hashable, Sendable {
    let path: String
    let isDirectory: Bool
    let size: Int64
    let compressedSize: Int64
    let modified: Date?
    /// A folder the archive doesn't store, implied by the paths of its contents
    /// (common in zips, which often store only `a/b.txt` and never `a/`).
    let isImplicit: Bool
    let name: String
    let parentPath: String

    /// Paths are unique within an archive and survive a re-list, so selections
    /// and table diffs stay stable across refreshes.
    var id: String { path }

    var fileExtension: String {
        (name as NSString).pathExtension.lowercased()
    }

    var isSafePath: Bool {
        Self.isSafeRelativePath(path)
    }

    /// Rejects absolute paths, Windows drive prefixes, `..` traversal, and NUL bytes.
    static func isSafeRelativePath(_ path: String) -> Bool {
        guard !path.isEmpty, !path.contains("\0") else { return false }
        if path.hasPrefix("/") || path.hasPrefix("\\") { return false }
        let scalars = path.unicodeScalars
        if scalars.count >= 2 {
            let first = scalars[scalars.startIndex]
            let second = scalars[scalars.index(after: scalars.startIndex)]
            if second == ":", CharacterSet.letters.contains(first) {
                return false
            }
        }
        for part in path.split(whereSeparator: { $0 == "/" || $0 == "\\" }) {
            if part == ".." { return false }
        }
        return true
    }

    init(
        path rawPath: String,
        isDirectory: Bool,
        size: Int64,
        compressedSize: Int64,
        modified: Date?,
        isImplicit: Bool = false
    ) {
        // Normalize leading "./" (common in tar archives) and trailing "/" (from libarchive).
        var normalized = rawPath
        while normalized.hasPrefix("./") {
            normalized.removeFirst(2)
        }
        while normalized.hasSuffix("/"), normalized.count > 1 {
            normalized.removeLast()
        }
        if normalized == "." || normalized == "/" {
            normalized = ""
        }

        self.path = normalized
        self.isDirectory = isDirectory
        self.size = size
        self.compressedSize = compressedSize
        self.modified = modified
        self.isImplicit = isImplicit
        if let slash = normalized.lastIndex(of: "/") {
            name = String(normalized[normalized.index(after: slash)...])
            parentPath = String(normalized[..<slash])
        } else {
            name = normalized
            parentPath = ""
        }
    }
}

struct FolderNode: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    var children: [FolderNode]?
}
