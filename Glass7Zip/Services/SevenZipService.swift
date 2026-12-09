import ArchiveKit
import Foundation
import LogKit
import ProcessKit

extension LogStore {
    nonisolated static let app = LogStore(fileURL: LogStore.defaultFileURL(app: "Glass7Zip"))
}

enum SevenZipError: LocalizedError, Equatable {
    case binaryNotFound
    case passwordRequired
    case wrongPassword
    case unsafePath(String)
    case processFailed(String)

    var errorDescription: String? {
        switch self {
        case .binaryNotFound:
            return String(localized: "The bundled 7zz tool is missing from the app.")
        case .passwordRequired:
            return String(localized: "This archive is password-protected.")
        case .wrongPassword:
            return String(localized: "The password is incorrect.")
        case .unsafePath(let path):
            return String(localized: "Refused unsafe archive path: \(path)")
        case .processFailed(let message):
            return message.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }
}

/// Reports 7-Zip's progress as a percentage, 0...100.
typealias SevenZipProgress = @Sendable (Int) -> Void

actor SevenZipService {
    static let shared = SevenZipService()

    /// The copy in Contents/MacOS comes first; ProcessKit's `Shell.locate`
    /// handles PATH, Homebrew, and MacPorts fallbacks.
    nonisolated static func resolveBinary() -> URL? {
        if let bundled = Bundle.main.url(forAuxiliaryExecutable: "7zz"),
           FileManager.default.isExecutableFile(atPath: bundled.path) {
            return bundled
        }
        return Shell.locate("7zz")
    }

    /// Blocking extraction for callers already running off the main thread on their own
    /// dedicated queue (e.g. NSFilePromiseProvider's writePromiseTo).
    nonisolated static func extractSynchronously(
        paths: [String],
        from archive: URL,
        to destination: URL,
        password: String?
    ) throws {
        guard let binary = resolveBinary() else { throw SevenZipError.binaryNotFound }
        if let unsafe = Zip.unsafeEntry(paths) {
            throw SevenZipError.unsafePath(unsafe)
        }
        for path in paths where !ArchiveEntry.isSafeRelativePath(path) {
            throw SevenZipError.unsafePath(path)
        }
        let arguments = Self.extractArguments(paths: paths, archive: archive, destination: destination, password: password)
        let output = try Shell.runSync(binary.path, arguments)
        _ = try Self.interpret(status: output.status, stdout: output.text, stderr: output.errorText,
                               passwordGiven: password != nil)
    }

    func listEntries(in archive: URL, password: String?) async throws -> [ArchiveEntry] {
        let output = try await run(["l", "-slt", "-ba"] + Self.passwordArguments(password) + ["--", archive.path],
                                   password: password)
        return SLTParser.parse(output)
    }

    func addFiles(
        _ files: [URL],
        to archive: URL,
        intoSubpath subpath: String = "",
        password: String?,
        progress: SevenZipProgress?
    ) async throws {
        if subpath.isEmpty {
            _ = try await run(["a", "-y"] + Self.passwordArguments(password) + ["--", archive.path] + files.map(\.path),
                              password: password, progress: progress)
            return
        }

        // Stage files inside a temp folder mirroring `subpath` so 7zz places them
        // inside the currently open archive subfolder instead of the root.
        let tempRoot = try TempWorkspace.makeDirectory()
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        let targetDir = tempRoot.appendingPathComponent(subpath, isDirectory: true)
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)
        for file in files {
            let staged = targetDir.appendingPathComponent(file.lastPathComponent)
            try FileManager.default.copyItem(at: file, to: staged)
        }
        let relativeTargets = files.map { "\(subpath)/\($0.lastPathComponent)" }
        _ = try await run(["a", "-y"] + Self.passwordArguments(password) + ["--", archive.path] + relativeTargets,
                          currentDirectory: tempRoot, password: password, progress: progress)
    }

    func delete(paths: [String], from archive: URL, password: String?) async throws {
        _ = try await run(["d", "-y"] + Self.passwordArguments(password) + ["--", archive.path] + paths,
                          password: password)
    }

    func rename(from oldPath: String, to newPath: String, in archive: URL, password: String?) async throws {
        _ = try await run(["rn", "-y"] + Self.passwordArguments(password) + ["--", archive.path, oldPath, newPath],
                          password: password)
    }

    func createDirectory(path: String, in archive: URL, password: String?) async throws {
        let tempRoot = try TempWorkspace.makeDirectory()
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        try FileManager.default.createDirectory(
            at: tempRoot.appendingPathComponent(path),
            withIntermediateDirectories: true
        )
        _ = try await run(["a", "-y"] + Self.passwordArguments(password) + ["--", archive.path, path],
                          currentDirectory: tempRoot, password: password)
    }

    func createEmptyFile(path: String, in archive: URL, password: String?) async throws {
        let tempRoot = try TempWorkspace.makeDirectory()
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        let target = tempRoot.appendingPathComponent(path)
        try FileManager.default.createDirectory(
            at: target.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        FileManager.default.createFile(atPath: target.path, contents: nil)
        _ = try await run(["a", "-y"] + Self.passwordArguments(password) + ["--", archive.path, path],
                          currentDirectory: tempRoot, password: password)
    }

    func extract(paths: [String]?, from archive: URL, to destination: URL, password: String?,
                 progress: SevenZipProgress?) async throws {
        if let paths {
            if let unsafe = Zip.unsafeEntry(paths) {
                throw SevenZipError.unsafePath(unsafe)
            }
            for path in paths where !ArchiveEntry.isSafeRelativePath(path) {
                throw SevenZipError.unsafePath(path)
            }
        }
        let arguments = Self.extractArguments(paths: paths ?? [], archive: archive, destination: destination,
                                              password: password)
        _ = try await run(arguments, password: password, progress: progress)
    }

    func testArchive(at archive: URL, password: String?, progress: SevenZipProgress?) async throws {
        _ = try await run(["t", "-y"] + Self.passwordArguments(password) + ["--", archive.path],
                          password: password, progress: progress)
    }

    func createArchive(at destination: URL, adding files: [URL], password: String?,
                       compressionLevel: Int? = nil,
                       progress: SevenZipProgress?) async throws {
        // -mhe encrypts the file list too, which only the 7z format supports.
        var options = Self.passwordArguments(password)
        let ext = destination.pathExtension.lowercased()
        if let compressionLevel, ext != "tar" {
            options.append("-mx=\(compressionLevel)")
        }
        if password != nil, ext == "7z" {
            options.append("-mhe=on")
        }
        _ = try await run(["a", "-y"] + options + ["--", destination.path] + files.map(\.path),
                          password: password, progress: progress)
    }

    // MARK: - Running 7zz

    private nonisolated static func passwordArguments(_ password: String?) -> [String] {
        password.map { ["-p\($0)"] } ?? []
    }

    private nonisolated static func extractArguments(paths: [String], archive: URL, destination: URL,
                                                     password: String?) -> [String] {
        ["x", "-y", "-o\(destination.path)"] + passwordArguments(password) + ["--", archive.path] + paths
    }

    private nonisolated static func redactedCommand(arguments: [String]) -> String {
        let safe = arguments.map { $0.hasPrefix("-p") ? "-p***" : $0 }
        return "7zz " + safe.joined(separator: " ")
    }

    private nonisolated static func interpret(
        status: Int32,
        stdout: String,
        stderr: String,
        passwordGiven: Bool
    ) throws -> String {
        if status != 0, stderr.contains("Wrong password") {
            throw passwordGiven ? SevenZipError.wrongPassword : SevenZipError.passwordRequired
        }
        // stdin is /dev/null and -y answers every other question, so the only
        // thing 7zz can read stdin for is a password. Hitting EOF there ends the
        // run as a break, exit 255, and -bso0 hides the "Enter password" prompt.
        if status == 255 {
            throw SevenZipError.passwordRequired
        }
        guard status == 0 else {
            let errors = stderr.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            let message = errors.isEmpty ? stdout : errors.joined(separator: "\n")
            let finalMessage = message.isEmpty ? "7-Zip failed (exit \(status))." : message
            LogStore.app.post(.error, finalMessage, source: "7zz")
            throw SevenZipError.processFailed(finalMessage)
        }
        return stdout
    }

    private func run(
        _ arguments: [String],
        currentDirectory: URL? = nil,
        password: String?,
        progress: SevenZipProgress? = nil
    ) async throws -> String {
        guard let binary = Self.resolveBinary() else { throw SevenZipError.binaryNotFound }
        LogStore.app.post(.info, Self.redactedCommand(arguments: arguments), source: "7zz")

        // Commands without progress run directly through ProcessKit's Shell.run.
        guard let progress else {
            var options = Shell.Options()
            options.directory = currentDirectory
            let output = try await Shell.run(binary.path, arguments, options: options)
            return try Self.interpret(
                status: output.status,
                stdout: output.text,
                stderr: output.errorText,
                passwordGiven: password != nil
            )
        }

        // 7zz -bsp1 redraws progress using '\b' backspaces (no '\r' or '\n'),
        // so we scan raw stdout chunks without retaining stdout in memory.
        let handle = CancelHandle()
        let result = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                do {
                    let processRun = try ProgressProcessRun.start(
                        binary: binary,
                        arguments: ["-bsp1", "-bso0"] + arguments,
                        currentDirectory: currentDirectory,
                        progress: progress
                    ) { continuation.resume(with: $0) }
                    handle.attach(processRun)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        } onCancel: {
            handle.cancel()
        }
        return try Self.interpret(
            status: result.status,
            stdout: "",
            stderr: result.stderr,
            passwordGiven: password != nil
        )
    }
}

/// Lightweight streaming runner for `7zz -bsp1 -bso0` progress output.
/// Discards stdout bytes after scanning for `NN%` so huge archives use O(1) RAM.
private final class ProgressProcessRun: @unchecked Sendable {
    struct Outcome: Sendable {
        let status: Int32
        let stderr: String
    }

    private let process = Process()
    private let lock = NSLock()
    private var cancelled = false

    @discardableResult
    static func start(
        binary: URL,
        arguments: [String],
        currentDirectory: URL?,
        progress: @escaping SevenZipProgress,
        completion: @escaping @Sendable (Result<Outcome, Error>) -> Void
    ) throws -> ProgressProcessRun {
        let run = ProgressProcessRun()
        let process = run.process
        process.executableURL = binary
        process.arguments = arguments
        if let currentDirectory {
            process.currentDirectoryURL = currentDirectory
        }
        process.standardInput = FileHandle.nullDevice

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let scanner = PercentScanner(progress: progress)
        let stderrBuffer = BoundedBuffer(limit: 64 * 1024)
        let group = DispatchGroup()

        group.enter()
        process.terminationHandler = { _ in group.leave() }

        try process.run()

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            let reader = stdoutPipe.fileHandleForReading
            while true {
                let isEmpty = autoreleasepool { () -> Bool in
                    let data = reader.availableData
                    if data.isEmpty { return true }
                    scanner.feed(data)
                    return false
                }
                if isEmpty { break }
            }
            group.leave()
        }

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            let reader = stderrPipe.fileHandleForReading
            while true {
                let isEmpty = autoreleasepool { () -> Bool in
                    let data = reader.availableData
                    if data.isEmpty { return true }
                    stderrBuffer.append(data)
                    return false
                }
                if isEmpty { break }
            }
            group.leave()
        }

        group.notify(queue: .global(qos: .userInitiated)) {
            run.lock.lock()
            let wasCancelled = run.cancelled
            run.lock.unlock()
            if wasCancelled {
                completion(.failure(CancellationError()))
            } else {
                completion(.success(Outcome(status: process.terminationStatus, stderr: stderrBuffer.string)))
            }
        }
        return run
    }

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
        guard process.isRunning else { return }
        let pid = process.processIdentifier
        process.terminate()
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + .seconds(2)) { [process] in
            if process.isRunning {
                kill(pid, SIGKILL)
            }
        }
    }
}

private final class PercentScanner: @unchecked Sendable {
    private let progress: SevenZipProgress
    private var reportedPercent = -1
    private var pendingDigits = 0
    private var hasDigits = false

    init(progress: @escaping SevenZipProgress) {
        self.progress = progress
    }

    func feed(_ data: Data) {
        var found: Int?
        for byte in data {
            if byte >= UInt8(ascii: "0"), byte <= UInt8(ascii: "9") {
                if pendingDigits <= 100 {
                    pendingDigits = pendingDigits * 10 + Int(byte - UInt8(ascii: "0"))
                }
                hasDigits = true
            } else if byte == UInt8(ascii: "%") {
                if hasDigits, pendingDigits <= 100 {
                    found = pendingDigits
                }
                pendingDigits = 0
                hasDigits = false
            } else {
                pendingDigits = 0
                hasDigits = false
            }
        }
        if let found, found != reportedPercent {
            reportedPercent = found
            progress(found)
        }
    }
}

private final class BoundedBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = Data()
    private let limit: Int

    init(limit: Int) {
        self.limit = limit
    }

    func append(_ data: Data) {
        lock.lock()
        storage.append(data)
        if storage.count > limit {
            storage.removeFirst(storage.count - limit)
        }
        lock.unlock()
    }

    var string: String {
        lock.lock()
        defer { lock.unlock() }
        return String(decoding: storage, as: UTF8.self)
    }
}

/// Lets the cancellation handler reach a run that may not have started yet.
private final class CancelHandle: @unchecked Sendable {
    private let lock = NSLock()
    private var run: ProgressProcessRun?
    private var cancelled = false

    func attach(_ run: ProgressProcessRun) {
        lock.lock()
        self.run = run
        let cancelNow = cancelled
        lock.unlock()
        if cancelNow { run.cancel() }
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let run = self.run
        lock.unlock()
        run?.cancel()
    }
}

/// Parses `7zz l -slt -ba`: blocks of "Key = Value" lines separated by blank
/// lines. Works on raw bytes because a 60k-entry archive produces ~17 MB of
/// text, which string splitting and DateFormatter took seconds to get through.
enum SLTParser {
    private struct Block {
        var path: String?
        var isDirectory = false
        var size: Int64 = 0
        var packed: Int64 = 0
        var modified: Date?

        mutating func flush(into entries: inout [ArchiveEntry]) {
            if let path, !path.isEmpty {
                let entry = ArchiveEntry(
                    path: path,
                    isDirectory: isDirectory,
                    size: size,
                    compressedSize: packed,
                    modified: modified
                )
                if !entry.path.isEmpty {
                    entries.append(entry)
                }
            }
            self = Block()
        }
    }

    private static let pathKey = Array("Path".utf8)
    private static let folderKey = Array("Folder".utf8)
    private static let attributesKey = Array("Attributes".utf8)
    private static let sizeKey = Array("Size".utf8)
    private static let packedKey = Array("Packed Size".utf8)
    private static let modifiedKey = Array("Modified".utf8)

    static func parse(_ output: String) -> [ArchiveEntry] {
        var text = output
        return text.withUTF8 { bytes in
            var entries: [ArchiveEntry] = []
            var block = Block()
            var lineStart = 0
            for i in 0...bytes.count where i == bytes.count || bytes[i] == UInt8(ascii: "\n") {
                var lineEnd = i
                if lineEnd > lineStart, bytes[lineEnd - 1] == UInt8(ascii: "\r") {
                    lineEnd -= 1
                }
                let line = UnsafeBufferPointer(rebasing: bytes[lineStart..<lineEnd])
                if line.isEmpty {
                    block.flush(into: &entries)
                } else {
                    consume(line, into: &block)
                }
                lineStart = i + 1
            }
            block.flush(into: &entries)
            return entries
        }
    }

    private static func consume(_ line: UnsafeBufferPointer<UInt8>, into block: inout Block) {
        guard line.count >= 3,
              let separator = (0...(line.count - 3)).first(where: {
                  line[$0] == UInt8(ascii: " ") && line[$0 + 1] == UInt8(ascii: "=") && line[$0 + 2] == UInt8(ascii: " ")
              })
        else { return }
        let key = UnsafeBufferPointer(rebasing: line[..<separator])
        let value = UnsafeBufferPointer(rebasing: line[(separator + 3)...])

        if key.elementsEqual(pathKey) {
            block.path = String(decoding: value, as: UTF8.self)
        } else if key.elementsEqual(folderKey) {
            block.isDirectory = block.isDirectory || value.first == UInt8(ascii: "+")
        } else if key.elementsEqual(attributesKey) {
            let first = value.first
            block.isDirectory = block.isDirectory || first == UInt8(ascii: "D") || first == UInt8(ascii: "d")
        } else if key.elementsEqual(sizeKey) {
            block.size = integer(value) ?? 0
        } else if key.elementsEqual(packedKey) {
            block.packed = integer(value) ?? 0
        } else if key.elementsEqual(modifiedKey) {
            block.modified = localDate(value)
        }
    }

    private static func integer(_ bytes: UnsafeBufferPointer<UInt8>) -> Int64? {
        guard !bytes.isEmpty else { return nil }
        var value: Int64 = 0
        for byte in bytes {
            guard byte >= UInt8(ascii: "0"), byte <= UInt8(ascii: "9") else { return nil }
            value = value &* 10 &+ Int64(byte - UInt8(ascii: "0"))
        }
        return value
    }

    /// "2026-10-08 17:07:28[.fraction]", in local time.
    private static func localDate(_ bytes: UnsafeBufferPointer<UInt8>) -> Date? {
        guard bytes.count >= 19 else { return nil }
        func number(_ from: Int, _ length: Int) -> Int32? {
            integer(UnsafeBufferPointer(rebasing: bytes[from..<(from + length)])).map(Int32.init)
        }
        guard let year = number(0, 4), let month = number(5, 2), let day = number(8, 2),
              let hour = number(11, 2), let minute = number(14, 2), let second = number(17, 2)
        else { return nil }
        var components = tm()
        components.tm_year = year - 1900
        components.tm_mon = month - 1
        components.tm_mday = day
        components.tm_hour = hour
        components.tm_min = minute
        components.tm_sec = second
        components.tm_isdst = -1
        let seconds = mktime(&components)
        return seconds == -1 ? nil : Date(timeIntervalSince1970: TimeInterval(seconds))
    }
}
