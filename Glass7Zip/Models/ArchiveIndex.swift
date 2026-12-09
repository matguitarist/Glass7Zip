import Foundation

/// A listing grouped by folder, built once per load so navigating a large
/// archive is a dictionary lookup instead of a filter and sort over every entry.
struct ArchiveIndex: Sendable {
    /// Changes whenever the index is rebuilt, allowing O(1) change detection in views.
    let id = UUID()
    private let byPath: [String: ArchiveEntry]
    private let childrenByParent: [String: [ArchiveEntry]]
    let folderTree: [FolderNode]
    let totalFileCount: Int
    let totalFolderCount: Int
    let totalUncompressedSize: Int64
    let totalCompressedSize: Int64

    static let empty = ArchiveIndex(entries: [])

    init(entries stored: [ArchiveEntry]) {
        var byPath: [String: ArchiveEntry] = [:]
        byPath.reserveCapacity(stored.count)
        for entry in stored where !entry.path.isEmpty {
            byPath[entry.path] = entry
        }

        // Add the folders that are only implied by their contents' paths.
        for entry in stored where !entry.path.isEmpty {
            var parent = entry.parentPath
            while !parent.isEmpty, byPath[parent] == nil {
                let folder = ArchiveEntry(
                    path: parent,
                    isDirectory: true,
                    size: 0,
                    compressedSize: 0,
                    modified: nil,
                    isImplicit: true
                )
                byPath[parent] = folder
                parent = folder.parentPath
            }
        }

        var childrenByParent: [String: [ArchiveEntry]] = [:]
        var fileCount = 0
        var folderCount = 0
        var uncompressed: Int64 = 0
        var compressed: Int64 = 0

        for entry in byPath.values {
            childrenByParent[entry.parentPath, default: []].append(entry)
            if entry.isDirectory {
                folderCount += 1
            } else {
                fileCount += 1
                uncompressed &+= entry.size
                compressed &+= entry.compressedSize
            }
        }
        for key in childrenByParent.keys {
            childrenByParent[key]?.sort(by: Self.finderOrder)
        }

        func folders(in path: String) -> [FolderNode] {
            (childrenByParent[path] ?? []).filter(\.isDirectory).map { folder in
                let children = folders(in: folder.path)
                return FolderNode(id: folder.path, name: folder.name, children: children.isEmpty ? nil : children)
            }
        }

        self.byPath = byPath
        self.childrenByParent = childrenByParent
        self.folderTree = folders(in: "")
        self.totalFileCount = fileCount
        self.totalFolderCount = folderCount
        self.totalUncompressedSize = uncompressed
        self.totalCompressedSize = compressed
    }

    var isEmpty: Bool { byPath.isEmpty }

    func children(of path: String) -> [ArchiveEntry] {
        childrenByParent[path] ?? []
    }

    func entry(at path: String) -> ArchiveEntry? {
        byPath[path]
    }

    func contains(_ path: String) -> Bool {
        byPath[path] != nil
    }

    /// Case- and diacritic-insensitive search across the entire archive.
    func search(_ query: String) -> [ArchiveEntry] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        return byPath.values
            .filter {
                $0.name.localizedCaseInsensitiveContains(trimmed)
                    || $0.path.localizedCaseInsensitiveContains(trimmed)
            }
            .sorted(by: Self.finderOrder)
    }

    /// Folders first, then names in Finder's order ("file2" before "file10").
    static func finderOrder(_ a: ArchiveEntry, _ b: ArchiveEntry) -> Bool {
        if a.isDirectory != b.isDirectory { return a.isDirectory }
        return a.name.localizedStandardCompare(b.name) == .orderedAscending
    }
}
