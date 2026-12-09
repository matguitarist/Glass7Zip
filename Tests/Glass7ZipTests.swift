import Foundation
import Testing
@testable import Glass7Zip

@Suite("Glass7Zip Core Tests")
struct Glass7ZipTests {
    @Test("ArchiveEntry normalizes leading ./ and trailing /")
    func entryNormalization() {
        let tarEntry = ArchiveEntry(path: "./docs/readme.md", isDirectory: false, size: 12, compressedSize: 10, modified: nil)
        #expect(tarEntry.path == "docs/readme.md")
        #expect(tarEntry.parentPath == "docs")
        #expect(tarEntry.name == "readme.md")
        #expect(tarEntry.fileExtension == "md")

        let dirEntry = ArchiveEntry(path: "folder/sub/", isDirectory: true, size: 0, compressedSize: 0, modified: nil)
        #expect(dirEntry.path == "folder/sub")
        #expect(dirEntry.parentPath == "folder")
        #expect(dirEntry.name == "sub")

        let dotEntry = ArchiveEntry(path: "./", isDirectory: true, size: 0, compressedSize: 0, modified: nil)
        #expect(dotEntry.path.isEmpty)
    }

    @Test("Zip Slip path validation rejects unsafe paths")
    func unsafePaths() {
        #expect(ArchiveEntry.isSafeRelativePath("folder/file.txt"))
        #expect(ArchiveEntry.isSafeRelativePath("a/b/file..name.txt"))

        #expect(!ArchiveEntry.isSafeRelativePath(""))
        #expect(!ArchiveEntry.isSafeRelativePath("/etc/passwd"))
        #expect(!ArchiveEntry.isSafeRelativePath("\\Windows\\System32"))
        #expect(!ArchiveEntry.isSafeRelativePath("C:\\Windows\\win.ini"))
        #expect(!ArchiveEntry.isSafeRelativePath("../escape.txt"))
        #expect(!ArchiveEntry.isSafeRelativePath("a/../../escape.txt"))
        #expect(!ArchiveEntry.isSafeRelativePath("a/\0b.txt"))
    }

    @Test("SLTParser handles LF and CRLF output and POSIX directory attributes")
    func sltParserHandlesCRLF() {
        let crlfOutput = [
            "Path = docs/notes.txt",
            "Size = 420",
            "Packed Size = 180",
            "Modified = 2026-10-08 17:07:28",
            "Attributes = -rw-r--r--",
            "",
            "Path = assets",
            "Size = 0",
            "Packed Size = 0",
            "Attributes = drwxr-xr-x",
            ""
        ].joined(separator: "\r\n")

        let entries = SLTParser.parse(crlfOutput)
        #expect(entries.count == 2)

        let file = entries[0]
        #expect(file.path == "docs/notes.txt")
        #expect(file.size == 420)
        #expect(file.compressedSize == 180)
        #expect(!file.isDirectory)
        #expect(file.modified != nil)

        let dir = entries[1]
        #expect(dir.path == "assets")
        #expect(dir.isDirectory)
    }

    @Test("ArchiveIndex synthesizes implicit folders, sorts Finder-style, and searches")
    func archiveIndexBehavior() {
        let stored = [
            ArchiveEntry(path: "a/b/file10.txt", isDirectory: false, size: 100, compressedSize: 50, modified: nil),
            ArchiveEntry(path: "a/b/file2.txt", isDirectory: false, size: 200, compressedSize: 80, modified: nil),
            ArchiveEntry(path: "root.txt", isDirectory: false, size: 50, compressedSize: 40, modified: nil)
        ]
        let index = ArchiveIndex(entries: stored)

        #expect(index.totalFileCount == 3)
        #expect(index.totalFolderCount == 2)
        #expect(index.totalUncompressedSize == 350)
        #expect(index.totalCompressedSize == 170)

        let rootChildren = index.children(of: "")
        #expect(rootChildren.map(\.name) == ["a", "root.txt"])
        #expect(rootChildren[0].isImplicit)

        let leafChildren = index.children(of: "a/b")
        #expect(leafChildren.map(\.name) == ["file2.txt", "file10.txt"])

        let matches = index.search("FILE10")
        #expect(matches.map(\.path) == ["a/b/file10.txt"])
    }

    @Test("SevenZipService round-trip: create, add into subfolder, test, extract, rename, delete")
    func sevenZipRoundTrip() async throws {
        guard SevenZipService.resolveBinary() != nil else { return }

        let work = FileManager.default.temporaryDirectory
            .appendingPathComponent("Glass7ZipTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }

        let sample1 = work.appendingPathComponent("hello.txt")
        try "hello world".write(to: sample1, atomically: true, encoding: .utf8)

        let sample2 = work.appendingPathComponent("nested.txt")
        try "inside subfolder".write(to: sample2, atomically: true, encoding: .utf8)

        let archive = work.appendingPathComponent("test.7z")
        let service = SevenZipService.shared

        try await service.createArchive(at: archive, adding: [sample1], password: nil, progress: nil)
        try await service.addFiles([sample2], to: archive, intoSubpath: "sub/deep", password: nil, progress: nil)
        try await service.testArchive(at: archive, password: nil, progress: nil)

        let listed = try await service.listEntries(in: archive, password: nil)
        let paths = Set(listed.map(\.path))
        #expect(paths.contains("hello.txt"))
        #expect(paths.contains("sub/deep/nested.txt"))

        try await service.rename(from: "hello.txt", to: "renamed.txt", in: archive, password: nil)
        try await service.delete(paths: ["sub/deep/nested.txt"], from: archive, password: nil)

        let afterEdit = try await service.listEntries(in: archive, password: nil)
        let afterPaths = Set(afterEdit.map(\.path))
        #expect(afterPaths.contains("renamed.txt"))
        #expect(!afterPaths.contains("hello.txt"))
        #expect(!afterPaths.contains("sub/deep/nested.txt"))
    }
}
