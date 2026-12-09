import AppKit
import Observation
import SwiftUI
import UniformTypeIdentifiers

enum ArchiveViewMode: String {
    case list
    case grid
}

@MainActor
@Observable
final class ArchiveViewModel {
    var archiveURL: URL?
    private(set) var index = ArchiveIndex.empty
    var currentPath: String = ""
    var searchQuery: String = ""
    var selection: Set<ArchiveEntry.ID> = []
    private(set) var isBusy = false
    /// 0...1 while 7-Zip reports progress, nil while it can't.
    private(set) var progress: Double?
    var errorMessage: String?
    var infoMessage: String?
    var renamingEntry: ArchiveEntry?
    var renameText: String = ""
    var viewMode: ArchiveViewMode = .list
    var isShowingInspector = false

    /// The password that last opened this archive, reused for every later
    /// operation (including drag-outs) until another archive is loaded.
    private(set) var password: String?

    @ObservationIgnored private let service = SevenZipService.shared
    @ObservationIgnored private var currentTask: Task<Void, Never>?
    /// Identifies the running operation, so one that was cancelled to make way
    /// for another can't clear the newer one's busy state when it winds down.
    @ObservationIgnored private var operationID = UUID()
    @ObservationIgnored private var previewDirectory: URL?

    private static let archiveExtensions = ["7z", "zip", "rar", "tar", "gz", "tgz", "bz2", "xz", "zipx"]

    /// 7-Zip can update these in place. RAR is read-only, and gz/bz2/xz hold a
    /// single compressed stream rather than a set of entries.
    private static let editableExtensions: Set<String> = ["7z", "zip", "tar"]

    private static var archiveContentTypes: [UTType] {
        var types: [UTType] = [.archive, .zip]
        for ext in archiveExtensions {
            if let type = UTType(filenameExtension: ext) {
                types.append(type)
            }
        }
        return types
    }

    private static func isArchive(_ url: URL) -> Bool {
        archiveExtensions.contains(url.pathExtension.lowercased())
    }

    var isEditable: Bool {
        guard let archiveURL else { return false }
        return Self.editableExtensions.contains(archiveURL.pathExtension.lowercased())
    }

    /// Whether add/delete/rename/new-entry actions are available right now.
    var canModify: Bool { isEditable && !isBusy }

    var isSearching: Bool {
        !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// O(1) token that changes whenever the visible entry list changes.
    var entriesRevision: String {
        "\(index.id.uuidString)|\(currentPath)|\(searchQuery)"
    }

    var currentEntries: [ArchiveEntry] {
        if isSearching {
            return index.search(searchQuery)
        }
        return index.children(of: currentPath)
    }

    var folderTree: [FolderNode] {
        index.folderTree
    }

    var selectedEntries: [ArchiveEntry] {
        selection.compactMap(index.entry(at:))
    }

    var breadcrumbs: [String] {
        currentPath.isEmpty ? [] : currentPath.split(separator: "/").map(String.init)
    }

    var canNavigateUp: Bool {
        !currentPath.isEmpty
    }

    var statusText: String {
        let entries = currentEntries
        let count = entries.count
        let readOnly = archiveURL != nil && !isEditable ? " — " + String(localized: "read-only") : ""
        if selection.isEmpty {
            let countText = String(localized: "\(count) item(s)")
            if index.totalUncompressedSize > 0, !isSearching, currentPath.isEmpty {
                let totalSize = ByteCountFormatter.string(fromByteCount: index.totalUncompressedSize, countStyle: .file)
                return "\(countText) (\(totalSize))\(readOnly)"
            }
            return "\(countText)\(readOnly)"
        }
        let selectedBytes = selectedEntries.filter { !$0.isDirectory }.reduce(Int64(0)) { $0 &+ $1.size }
        let selectedText = String(localized: "\(selection.count) of \(count) selected")
        if selectedBytes > 0 {
            let sizeStr = ByteCountFormatter.string(fromByteCount: selectedBytes, countStyle: .file)
            return "\(selectedText) (\(sizeStr))\(readOnly)"
        }
        return "\(selectedText)\(readOnly)"
    }

    var archiveDisplayName: String {
        archiveURL?.lastPathComponent ?? ""
    }

    var archiveFormatLabel: String {
        guard let ext = archiveURL?.pathExtension.lowercased(), !ext.isEmpty else { return "—" }
        switch ext {
        case "7z": return "7-Zip (.7z)"
        case "zip": return "ZIP (.zip)"
        case "zipx": return "Zipx (.zipx)"
        case "rar": return "RAR (.rar)"
        case "tar": return "TAR (.tar)"
        case "gz", "tgz": return "Gzip (.\(ext))"
        case "bz2": return "BZip2 (.bz2)"
        case "xz": return "XZ (.xz)"
        default: return ext.uppercased()
        }
    }

    var archiveFileSizeOnDisk: Int64 {
        guard let archiveURL,
              let values = try? archiveURL.resourceValues(forKeys: [.fileSizeKey]),
              let size = values.fileSize else { return 0 }
        return Int64(size)
    }

    var compressionSavingsText: String? {
        let uncompressed = index.totalUncompressedSize
        let packed = archiveFileSizeOnDisk > 0 ? archiveFileSizeOnDisk : index.totalCompressedSize
        guard uncompressed > 0, packed > 0 else { return nil }
        let ratio = max(0, 1.0 - (Double(packed) / Double(uncompressed)))
        return ratio.formatted(.percent.precision(.fractionLength(1)))
    }

    var archiveDiskPathComponents: [String] {
        guard let archiveURL else { return [] }
        return archiveURL.deletingLastPathComponent().pathComponents.filter { $0 != "/" }
    }

    func revealInFinder(diskPathUpTo index: Int) {
        let components = archiveDiskPathComponents.prefix(index + 1)
        let path = "/" + components.joined(separator: "/")
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: path)
    }

    struct FavoriteLocation: Identifiable, Sendable {
        let name: String
        let url: URL
        let icon: String
        var id: URL { url }
    }

    static let favoriteLocations: [FavoriteLocation] = {
        let fm = FileManager.default
        var items: [FavoriteLocation] = [
            FavoriteLocation(name: String(localized: "Home"), url: fm.homeDirectoryForCurrentUser, icon: "house.fill")
        ]
        let entries: [(FileManager.SearchPathDirectory, String, String)] = [
            (.desktopDirectory, String(localized: "Desktop"), "menubar.dock.rectangle"),
            (.documentDirectory, String(localized: "Documents"), "folder.fill"),
            (.downloadsDirectory, String(localized: "Downloads"), "arrow.down.circle.fill")
        ]
        for (directory, name, icon) in entries {
            if let url = fm.urls(for: directory, in: .userDomainMask).first {
                items.append(FavoriteLocation(name: name, url: url, icon: icon))
            }
        }
        return items
    }()

    // MARK: - Running operations

    /// Runs one 7-Zip operation at a time. A missing or wrong password asks the
    /// user and retries; cancelling the prompt or the progress pill stops quietly.
    private func perform(
        _ operation: @escaping @MainActor (_ password: String?, _ progress: @escaping SevenZipProgress) async throws -> Void,
        onSuccess: (@MainActor () -> Void)? = nil
    ) {
        guard !isBusy else { return }
        isBusy = true
        progress = nil
        let id = UUID()
        operationID = id
        let report: SevenZipProgress = { [weak self] percent in
            Task { @MainActor in
                guard let self, self.isBusy, self.operationID == id else { return }
                self.progress = Double(percent) / 100
            }
        }
        currentTask = Task {
            var succeeded = false
            do {
                try await self.retryingWithPassword { password in
                    try await operation(password, report)
                }
                succeeded = true
            } catch is CancellationError {
                // The user cancelled; nothing to report.
            } catch {
                if self.operationID == id {
                    self.errorMessage = error.localizedDescription
                }
            }
            guard self.operationID == id else { return }
            self.isBusy = false
            self.progress = nil
            self.currentTask = nil
            if succeeded {
                onSuccess?()
            }
        }
    }

    private func retryingWithPassword(_ body: (String?) async throws -> Void) async throws {
        var candidate = password
        var hadFailedAttempt = false
        while true {
            do {
                try await body(candidate)
                if candidate != password {
                    password = candidate
                }
                return
            } catch let error as SevenZipError where error == .passwordRequired || error == .wrongPassword {
                let isWrong = hadFailedAttempt || (error == .wrongPassword && candidate != nil)
                guard let entered = promptForPassword(wrong: isWrong) else {
                    throw CancellationError()
                }
                candidate = entered
                hadFailedAttempt = true
            }
        }
    }

    func cancelCurrentOperation() {
        currentTask?.cancel()
    }

    @discardableResult
    func promptForPassword(wrong: Bool) -> String? {
        let alert = NSAlert()
        alert.messageText = wrong
            ? String(localized: "Incorrect password")
            : String(localized: "Password required")
        alert.informativeText = wrong
            ? String(localized: "That password didn’t work for “\(archiveDisplayName)”. Try again.")
            : String(localized: "“\(archiveDisplayName)” is encrypted. Enter its password to continue.")
        alert.addButton(withTitle: String(localized: "OK"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn, !field.stringValue.isEmpty else { return nil }
        return field.stringValue
    }

    /// Re-lists the archive and rebuilds the index off the main thread, so a
    /// 100k-entry archive doesn't stall the UI.
    private func reloadEntries(password: String?) async throws {
        guard let archiveURL else { return }
        let entries = try await service.listEntries(in: archiveURL, password: password)
        let rebuilt = await Task.detached(priority: .userInitiated) { ArchiveIndex(entries: entries) }.value
        guard archiveURL == self.archiveURL else { return }
        index = rebuilt
        selection = selection.filter(rebuilt.contains)
        if !currentPath.isEmpty, !rebuilt.contains(currentPath) {
            currentPath = ""
        }
    }

    // MARK: - Opening

    func openArchive(startingAt directory: URL? = nil) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Self.archiveContentTypes
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if let directory {
            panel.directoryURL = directory
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        load(url: url)
    }

    func load(url: URL, password: String? = nil) {
        currentTask?.cancel()
        currentTask = nil
        operationID = UUID()
        isBusy = false
        progress = nil
        archiveURL = url
        self.password = password
        index = .empty
        currentPath = ""
        searchQuery = ""
        selection = []
        renamingEntry = nil
        backStack.removeAll()
        forwardStack.removeAll()
        refresh()
    }

    func refresh() {
        guard archiveURL != nil else { return }
        perform { [weak self] password, _ in
            try await self?.reloadEntries(password: password)
        }
    }

    func testArchive() {
        guard let archiveURL, !isBusy else { return }
        perform({ [weak self] password, progress in
            try await self?.service.testArchive(at: archiveURL, password: password, progress: progress)
        }, onSuccess: { [weak self] in
            self?.infoMessage = String(localized: "“\(self?.archiveDisplayName ?? "")” passed integrity verification with no errors.")
        })
    }

    // MARK: - Navigation

    private var backStack: [String] = []
    private var forwardStack: [String] = []

    var canGoBack: Bool { !backStack.isEmpty }
    var canGoForward: Bool { !forwardStack.isEmpty }

    private func setCurrentPath(_ path: String) {
        guard path != currentPath else { return }
        backStack.append(currentPath)
        forwardStack.removeAll()
        currentPath = path
        selection = []
    }

    func goBack() {
        guard let previous = backStack.popLast() else { return }
        forwardStack.append(currentPath)
        currentPath = previous
        selection = []
    }

    func goForward() {
        guard let next = forwardStack.popLast() else { return }
        backStack.append(currentPath)
        currentPath = next
        selection = []
    }

    func navigateUp() {
        guard !currentPath.isEmpty else { return }
        if let slash = currentPath.lastIndex(of: "/") {
            setCurrentPath(String(currentPath[..<slash]))
        } else {
            setCurrentPath("")
        }
    }

    func navigate(into entry: ArchiveEntry) {
        guard entry.isDirectory else { return }
        if isSearching {
            searchQuery = ""
        }
        setCurrentPath(entry.path)
    }

    func activate(_ entry: ArchiveEntry) {
        if entry.isDirectory {
            navigate(into: entry)
        } else {
            selection = [entry.id]
            quickLookSelected()
        }
    }

    func navigateToBreadcrumb(index: Int) {
        setCurrentPath(breadcrumbs.prefix(index + 1).joined(separator: "/"))
    }

    func navigateToRoot() {
        setCurrentPath("")
    }

    func navigate(toFolder path: String) {
        if isSearching {
            searchQuery = ""
        }
        setCurrentPath(path)
    }

    // MARK: - Editing

    func addFiles() {
        guard let archiveURL, canModify else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        guard panel.runModal() == .OK else { return }
        let files = panel.urls
        guard !files.isEmpty else { return }
        add(files, to: archiveURL)
    }

    private func add(_ files: [URL], to archiveURL: URL) {
        let targetSubpath = isSearching ? "" : currentPath
        perform { [weak self] password, progress in
            guard let self else { return }
            try await self.service.addFiles(
                files,
                to: archiveURL,
                intoSubpath: targetSubpath,
                password: password,
                progress: progress
            )
            try await self.reloadEntries(password: password)
        }
    }

    func createNewFolder() {
        guard let archiveURL, canModify else { return }
        let path = newEntryPath(base: String(localized: "New Folder"))
        perform({ [weak self] password, _ in
            guard let self else { return }
            try await self.service.createDirectory(path: path, in: archiveURL, password: password)
            try await self.reloadEntries(password: password)
        }, onSuccess: { [weak self] in
            self?.beginRenameIfPresent(path)
        })
    }

    func createNewFile() {
        guard let archiveURL, canModify else { return }
        let path = newEntryPath(base: String(localized: "New File"))
        perform({ [weak self] password, _ in
            guard let self else { return }
            try await self.service.createEmptyFile(path: path, in: archiveURL, password: password)
            try await self.reloadEntries(password: password)
        }, onSuccess: { [weak self] in
            self?.beginRenameIfPresent(path)
        })
    }

    private func newEntryPath(base: String) -> String {
        let existingNames = Set(index.children(of: currentPath).map(\.name))
        var name = base
        var suffix = 2
        while existingNames.contains(name) {
            name = "\(base) \(suffix)"
            suffix += 1
        }
        return currentPath.isEmpty ? name : "\(currentPath)/\(name)"
    }

    private func beginRenameIfPresent(_ path: String) {
        if let entry = index.entry(at: path) {
            beginRename(entry)
        }
    }

    func handleDrop(providers: [NSItemProvider]) -> Bool {
        guard !providers.isEmpty else { return false }
        Task {
            var urls: [URL] = []
            for provider in providers {
                if let url = await Self.loadFileURL(provider) {
                    urls.append(url)
                }
            }
            handleDropped(urls: urls)
        }
        return true
    }

    private static func loadFileURL(_ provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { (continuation: CheckedContinuation<URL?, Never>) in
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    continuation.resume(returning: url)
                } else if let url = item as? URL {
                    continuation.resume(returning: url)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    private func handleDropped(urls: [URL]) {
        guard !urls.isEmpty else { return }

        if urls.count == 1, let candidate = urls.first, Self.isArchive(candidate) {
            load(url: candidate)
            return
        }

        guard let archiveURL else {
            // Dropping non-archive files onto an empty window starts a new archive with them.
            newArchive(initialFiles: urls)
            return
        }
        guard canModify else {
            if !isEditable {
                errorMessage = String(localized: "“\(archiveDisplayName)” is read-only. 7-Zip can add files to 7z, zip and tar archives.")
            }
            return
        }
        add(urls, to: archiveURL)
    }

    func beginRename(_ entry: ArchiveEntry) {
        guard canModify else { return }
        renamingEntry = entry
        renameText = entry.name
    }

    func beginRenameSelected() {
        guard canModify, selection.count == 1, let entry = selectedEntries.first else { return }
        beginRename(entry)
    }

    func cancelRename() {
        renamingEntry = nil
    }

    func commitRename() {
        guard let archiveURL, let entry = renamingEntry else { return }
        let trimmed = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        renamingEntry = nil
        guard !trimmed.isEmpty, trimmed != entry.name, !trimmed.contains("/") else { return }
        let newPath = entry.parentPath.isEmpty ? trimmed : "\(entry.parentPath)/\(trimmed)"
        perform { [weak self] password, _ in
            guard let self else { return }
            try await self.service.rename(from: entry.path, to: newPath, in: archiveURL, password: password)
            try await self.reloadEntries(password: password)
        }
    }

    func deleteSelected() {
        guard let archiveURL, canModify else { return }
        let pathsToDelete = selectedEntries.map(\.path)
        guard !pathsToDelete.isEmpty else { return }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = pathsToDelete.count == 1
            ? String(localized: "Delete “\(selectedEntries[0].name)” immediately?")
            : String(localized: "Delete \(pathsToDelete.count) items immediately?")
        alert.informativeText = String(localized: "This permanently removes the selected items from “\(archiveDisplayName)”. This action cannot be undone.")
        alert.addButton(withTitle: String(localized: "Delete"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.buttons.first?.hasDestructiveAction = true
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        perform { [weak self] password, _ in
            guard let self else { return }
            try await self.service.delete(paths: pathsToDelete, from: archiveURL, password: password)
            try await self.reloadEntries(password: password)
        }
    }

    // MARK: - Extracting

    func quickLookSelected() {
        if QuickLookCoordinator.shared.isVisible {
            QuickLookCoordinator.shared.close()
            return
        }
        guard let archiveURL else { return }
        let files = selectedEntries.filter { !$0.isDirectory && $0.isSafePath }
        guard !files.isEmpty else { return }
        perform { [weak self] password, progress in
            guard let self else { return }
            let directory = try TempWorkspace.makeDirectory()
            do {
                try await self.service.extract(paths: files.map(\.path), from: archiveURL, to: directory,
                                               password: password, progress: progress)
            } catch {
                try? FileManager.default.removeItem(at: directory)
                throw error
            }
            // The previous preview's files are no longer shown; drop them.
            if let previous = self.previewDirectory {
                try? FileManager.default.removeItem(at: previous)
            }
            self.previewDirectory = directory
            let urls = files
                .map { directory.appendingPathComponent($0.path) }
                .filter { FileManager.default.fileExists(atPath: $0.path) }
            QuickLookCoordinator.shared.preview(urls: urls)
        }
    }

    func extractSelected() {
        guard let archiveURL else { return }
        let paths = selectedEntries.map(\.path)
        guard let destination = chooseExtractionFolder(prompt: String(localized: "Extract")) else { return }
        extract(paths: paths.isEmpty ? nil : paths, from: archiveURL, to: destination)
    }

    func extractAll() {
        guard let archiveURL, let destination = chooseExtractionFolder(prompt: String(localized: "Extract All")) else { return }
        extract(paths: nil, from: archiveURL, to: destination)
    }

    private func chooseExtractionFolder(prompt: String) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = prompt
        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }

    private func extract(paths: [String]?, from archiveURL: URL, to destination: URL) {
        perform({ [weak self] password, progress in
            try await self?.service.extract(paths: paths, from: archiveURL, to: destination,
                                            password: password, progress: progress)
        }, onSuccess: {
            NSWorkspace.shared.activateFileViewerSelecting([destination])
        })
    }

    /// A drag-out ran into an encrypted entry. Drags can't stop to ask, so ask
    /// now and let the user drag again.
    func dragNeedsPassword() {
        guard let entered = promptForPassword(wrong: password != nil) else { return }
        password = entered
        infoMessage = String(localized: "Password saved. Drag the items out again.")
    }

    // MARK: - New archive

    enum NewArchiveFormat: Int, CaseIterable {
        case sevenZip = 0
        case zip = 1
        case tar = 2

        var fileExtension: String {
            switch self {
            case .sevenZip: return "7z"
            case .zip: return "zip"
            case .tar: return "tar"
            }
        }

        var displayName: String {
            switch self {
            case .sevenZip: return "7-Zip (.7z)"
            case .zip: return "ZIP (.zip)"
            case .tar: return "TAR (.tar)"
            }
        }

        var supportsCompressionAndPassword: Bool {
            self != .tar
        }
    }

    enum CompressionPreset: Int, CaseIterable {
        case store = 0
        case fast = 1
        case normal = 5
        case maximum = 7
        case ultra = 9

        var title: String {
            switch self {
            case .store: return String(localized: "Store (No compression)")
            case .fast: return String(localized: "Fast")
            case .normal: return String(localized: "Normal")
            case .maximum: return String(localized: "Maximum")
            case .ultra: return String(localized: "Ultra")
            }
        }
    }

    func newArchive(initialFiles: [URL]? = nil) {
        let savePanel = NSSavePanel()
        savePanel.allowedContentTypes = [
            UTType(filenameExtension: "7z") ?? .archive,
            .zip,
            UTType(filenameExtension: "tar") ?? .archive
        ]
        let baseName = initialFiles?.count == 1
            ? initialFiles![0].deletingPathExtension().lastPathComponent
            : "Archive"
        savePanel.nameFieldStringValue = "\(baseName).7z"
        savePanel.canSelectHiddenExtension = true

        let formatPopup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 220, height: 26), pullsDown: false)
        for format in NewArchiveFormat.allCases {
            formatPopup.addItem(withTitle: format.displayName)
            formatPopup.lastItem?.tag = format.rawValue
        }

        let levelPopup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 220, height: 26), pullsDown: false)
        for preset in CompressionPreset.allCases {
            levelPopup.addItem(withTitle: preset.title)
            levelPopup.lastItem?.tag = preset.rawValue
        }
        levelPopup.selectItem(withTag: CompressionPreset.normal.rawValue)

        let passwordField = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 220, height: 22))
        passwordField.placeholderString = String(localized: "Optional")

        let handler = SavePanelFormatHandler(savePanel: savePanel, levelPopup: levelPopup, passwordField: passwordField)
        formatPopup.target = handler
        formatPopup.action = #selector(SavePanelFormatHandler.formatChanged(_:))

        let grid = NSGridView(views: [
            [NSTextField(labelWithString: String(localized: "Format:")), formatPopup],
            [NSTextField(labelWithString: String(localized: "Compression:")), levelPopup],
            [NSTextField(labelWithString: String(localized: "Password:")), passwordField]
        ])
        grid.column(at: 0).xPlacement = .trailing
        grid.rowSpacing = 8
        grid.columnSpacing = 10
        let accessory = NSStackView(views: [grid])
        accessory.edgeInsets = NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12)
        savePanel.accessoryView = accessory

        let response = withExtendedLifetime(handler) { savePanel.runModal() }
        guard response == .OK, let url = savePanel.url else { return }

        let selectedFormat = NewArchiveFormat(rawValue: formatPopup.selectedTag()) ?? .sevenZip
        let selectedLevel = selectedFormat.supportsCompressionAndPassword ? levelPopup.selectedTag() : nil
        let newPassword = (selectedFormat.supportsCompressionAndPassword && !passwordField.stringValue.isEmpty)
            ? passwordField.stringValue
            : nil

        let files: [URL]
        if let initialFiles, !initialFiles.isEmpty {
            files = initialFiles
        } else {
            let openPanel = NSOpenPanel()
            openPanel.allowsMultipleSelection = true
            openPanel.canChooseDirectories = true
            openPanel.canChooseFiles = true
            openPanel.prompt = String(localized: "Add")
            guard openPanel.runModal() == .OK, !openPanel.urls.isEmpty else { return }
            files = openPanel.urls
        }

        perform({ [weak self] _, progress in
            try await self?.service.createArchive(
                at: url,
                adding: files,
                password: newPassword,
                compressionLevel: selectedLevel,
                progress: progress
            )
        }, onSuccess: { [weak self] in
            self?.load(url: url, password: newPassword)
        })
    }
}

@MainActor
private final class SavePanelFormatHandler: NSObject {
    weak var savePanel: NSSavePanel?
    weak var levelPopup: NSPopUpButton?
    weak var passwordField: NSSecureTextField?

    init(savePanel: NSSavePanel, levelPopup: NSPopUpButton, passwordField: NSSecureTextField) {
        self.savePanel = savePanel
        self.levelPopup = levelPopup
        self.passwordField = passwordField
    }

    @objc func formatChanged(_ sender: NSPopUpButton) {
        guard let format = ArchiveViewModel.NewArchiveFormat(rawValue: sender.selectedTag()) else { return }
        if let savePanel {
            let current = savePanel.nameFieldStringValue
            let stem = (current as NSString).deletingPathExtension
            let cleanStem = stem.isEmpty ? "Archive" : stem
            savePanel.nameFieldStringValue = "\(cleanStem).\(format.fileExtension)"
        }
        levelPopup?.isEnabled = format.supportsCompressionAndPassword
        passwordField?.isEnabled = format.supportsCompressionAndPassword
        if !format.supportsCompressionAndPassword {
            passwordField?.stringValue = ""
        }
    }
}
