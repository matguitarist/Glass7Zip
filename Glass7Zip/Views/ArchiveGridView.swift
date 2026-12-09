import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Icon grid, mirroring Finder's Icon View. Built on NSCollectionView (the same
/// component Finder itself uses) rather than a SwiftUI grid, for the same reason
/// ArchiveTableView moved to NSTableView: native AppKit drag sources are reliable
/// here in a way SwiftUI's higher-level gesture handling was not on this OS.
struct ArchiveGridView: NSViewRepresentable {
    @Environment(ArchiveViewModel.self) private var model
    let archiveURL: URL

    func makeCoordinator() -> Coordinator {
        Coordinator(model: model, archiveURL: archiveURL)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let layout = NSCollectionViewFlowLayout()
        layout.itemSize = NSSize(width: 96, height: 100)
        layout.minimumInteritemSpacing = 12
        layout.minimumLineSpacing = 16
        layout.sectionInset = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)

        let collectionView = RowActionCollectionView()
        collectionView.coordinator = context.coordinator
        collectionView.collectionViewLayout = layout
        collectionView.dataSource = context.coordinator
        collectionView.delegate = context.coordinator
        collectionView.isSelectable = true
        collectionView.allowsMultipleSelection = true
        collectionView.backgroundColors = [.clear]
        collectionView.register(ArchiveGridItem.self, forItemWithIdentifier: ArchiveGridItem.identifier)
        collectionView.setDraggingSourceOperationMask(.copy, forLocal: false)
        collectionView.setDraggingSourceOperationMask(.copy, forLocal: true)

        let scrollView = NSScrollView()
        scrollView.documentView = collectionView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false

        context.coordinator.collectionView = collectionView
        context.coordinator.reload()
        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        context.coordinator.model = model
        context.coordinator.archiveURL = archiveURL
        context.coordinator.reload()
    }

    final class Coordinator: NSObject, NSCollectionViewDataSource, NSCollectionViewDelegate, NSFilePromiseProviderDelegate, NSTextFieldDelegate {
        var model: ArchiveViewModel
        var archiveURL: URL
        var entries: [ArchiveEntry] = []
        private var indexByID: [ArchiveEntry.ID: Int] = [:]
        private var lastRevision: String = ""
        private var lastSelection: Set<ArchiveEntry.ID> = []
        private var activeRenamingID: ArchiveEntry.ID?
        weak var collectionView: NSCollectionView?

        private static let filePromiseQueue: OperationQueue = {
            let queue = OperationQueue()
            queue.qualityOfService = .userInitiated
            return queue
        }()

        init(model: ArchiveViewModel, archiveURL: URL) {
            self.model = model
            self.archiveURL = archiveURL
        }

        @MainActor
        func reload() {
            guard let collectionView else { return }
            if collectionView.window?.firstResponder is NSTextView, activeRenamingID != nil {
                return
            }

            let revision = model.entriesRevision
            if revision != lastRevision {
                lastRevision = revision
                entries = model.currentEntries
                indexByID.removeAll(keepingCapacity: true)
                for (idx, entry) in entries.enumerated() {
                    indexByID[entry.id] = idx
                }
                collectionView.reloadData()
                lastSelection = []
            }
            syncSelection()
            syncRenameState()
        }

        @MainActor
        private func syncSelection() {
            guard let collectionView else { return }
            guard model.selection != lastSelection else { return }
            lastSelection = model.selection
            var desired = Set<IndexPath>()
            for id in model.selection {
                if let index = indexByID[id] {
                    desired.insert(IndexPath(item: index, section: 0))
                }
            }
            if collectionView.selectionIndexPaths != desired {
                collectionView.selectionIndexPaths = desired
            }
        }

        @MainActor
        private func syncRenameState() {
            guard let collectionView else { return }
            guard let renamingEntry = model.renamingEntry else {
                activeRenamingID = nil
                return
            }
            guard activeRenamingID != renamingEntry.id,
                  let index = indexByID[renamingEntry.id] else { return }
            activeRenamingID = renamingEntry.id
            let indexPath = IndexPath(item: index, section: 0)
            DispatchQueue.main.async {
                (collectionView.item(at: indexPath) as? ArchiveGridItem)?.beginEditing()
            }
        }

        // MARK: - Data source

        func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
            entries.count
        }

        @MainActor
        func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
            let item = collectionView.makeItem(withIdentifier: ArchiveGridItem.identifier, for: indexPath)
            if let gridItem = item as? ArchiveGridItem, indexPath.item < entries.count {
                gridItem.configure(entry: entries[indexPath.item], coordinator: self)
            }
            return item
        }

        @MainActor
        func collectionView(_ collectionView: NSCollectionView, pasteboardWriterForItemAt indexPath: IndexPath) -> NSPasteboardWriting? {
            guard indexPath.item < entries.count else { return nil }
            let entry = entries[indexPath.item]
            let ext = entry.fileExtension
            let typeIdentifier = ext.isEmpty
                ? UTType.data.identifier
                : (UTType(filenameExtension: ext)?.identifier ?? UTType.data.identifier)
            let provider = NSFilePromiseProvider(fileType: typeIdentifier, delegate: self)
            provider.userInfo = DragPayload(
                entryPath: entry.path,
                entryName: entry.name,
                isDirectory: entry.isDirectory,
                archiveURL: archiveURL,
                password: model.password
            )
            return provider
        }

        // MARK: - Delegate

        @MainActor
        func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
            syncModelSelectionFromView()
        }

        @MainActor
        func collectionView(_ collectionView: NSCollectionView, didDeselectItemsAt indexPaths: Set<IndexPath>) {
            syncModelSelectionFromView()
        }

        @MainActor
        func syncModelSelectionFromView() {
            guard let collectionView else { return }
            let ids = Set(collectionView.selectionIndexPaths.compactMap { indexPath -> ArchiveEntry.ID? in
                indexPath.item < entries.count ? entries[indexPath.item].id : nil
            })
            lastSelection = ids
            if model.selection != ids {
                model.selection = ids
            }
        }

        @MainActor
        func activate(_ entry: ArchiveEntry) {
            model.activate(entry)
        }

        // MARK: - Rename editing

        @MainActor
        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                if let field = control as? NSTextField {
                    field.isEditable = false
                    if let entry = model.renamingEntry {
                        field.stringValue = entry.name
                    }
                }
                activeRenamingID = nil
                model.cancelRename()
                collectionView?.window?.makeFirstResponder(collectionView)
                return true
            }
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                (control as? NSTextField)?.isEditable = false
                activeRenamingID = nil
                model.renameText = control.stringValue
                model.commitRename()
                collectionView?.window?.makeFirstResponder(collectionView)
                return true
            }
            return false
        }

        @MainActor
        func controlTextDidEndEditing(_ obj: Notification) {
            guard let textField = obj.object as? NSTextField else { return }
            textField.isEditable = false
            activeRenamingID = nil
            guard model.renamingEntry != nil else { return }
            model.renameText = textField.stringValue
            model.commitRename()
        }

        // MARK: - Context menu

        @MainActor
        func buildContextMenu() -> NSMenu {
            let menu = NSMenu()
            let selectedEntries = (collectionView?.selectionIndexPaths ?? [])
                .compactMap { $0.item < entries.count ? entries[$0.item] : nil }

            let canModify = model.canModify

            if canModify, selectedEntries.count == 1 {
                let renameItem = NSMenuItem(title: String(localized: "Rename"), action: #selector(renameAction(_:)), keyEquivalent: "")
                renameItem.target = self
                renameItem.representedObject = selectedEntries[0].path
                menu.addItem(renameItem)
            }

            if !selectedEntries.isEmpty {
                let quickLookItem = NSMenuItem(title: String(localized: "Quick Look"), action: #selector(quickLookAction(_:)), keyEquivalent: "")
                quickLookItem.target = self
                menu.addItem(quickLookItem)

                let extractItem = NSMenuItem(title: String(localized: "Extract…"), action: #selector(extractAction(_:)), keyEquivalent: "")
                extractItem.target = self
                menu.addItem(extractItem)

                if canModify {
                    let deleteItem = NSMenuItem(title: String(localized: "Delete Immediately…"), action: #selector(deleteAction(_:)), keyEquivalent: "")
                    deleteItem.target = self
                    menu.addItem(deleteItem)
                }
            }

            guard canModify else { return menu }
            if !menu.items.isEmpty {
                menu.addItem(.separator())
            }

            let newFolderItem = NSMenuItem(title: String(localized: "New Folder"), action: #selector(newFolderAction(_:)), keyEquivalent: "")
            newFolderItem.target = self
            menu.addItem(newFolderItem)

            let newFileItem = NSMenuItem(title: String(localized: "New File"), action: #selector(newFileAction(_:)), keyEquivalent: "")
            newFileItem.target = self
            menu.addItem(newFileItem)

            return menu
        }

        @MainActor
        @objc private func renameAction(_ sender: NSMenuItem) {
            guard let path = sender.representedObject as? String,
                  let index = indexByID[path], index < entries.count else { return }
            model.beginRename(entries[index])
        }

        @MainActor
        @objc private func quickLookAction(_ sender: NSMenuItem) {
            model.quickLookSelected()
        }

        @MainActor
        @objc private func extractAction(_ sender: NSMenuItem) {
            model.extractSelected()
        }

        @MainActor
        @objc private func deleteAction(_ sender: NSMenuItem) {
            model.deleteSelected()
        }

        @MainActor
        @objc private func newFolderAction(_ sender: NSMenuItem) {
            model.createNewFolder()
        }

        @MainActor
        @objc private func newFileAction(_ sender: NSMenuItem) {
            model.createNewFile()
        }

        // MARK: - NSFilePromiseProviderDelegate

        func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
            guard let payload = filePromiseProvider.userInfo as? DragPayload else {
                return "Untitled"
            }
            return payload.entryName
        }

        func filePromiseProvider(
            _ filePromiseProvider: NSFilePromiseProvider,
            writePromiseTo url: URL,
            completionHandler: @escaping (Error?) -> Void
        ) {
            guard let payload = filePromiseProvider.userInfo as? DragPayload else {
                completionHandler(CocoaError(.fileNoSuchFile))
                return
            }
            do {
                try DragExport.write(payload: payload, to: url)
                completionHandler(nil)
            } catch {
                completionHandler(error)
            }
        }

        func operationQueue(for filePromiseProvider: NSFilePromiseProvider) -> OperationQueue {
            Self.filePromiseQueue
        }
    }
}

/// Container view whose selection highlight dynamically tracks Light/Dark and accent changes.
private final class AdaptiveGridContainerView: NSView {
    var isSelectedItem = false {
        didSet { needsDisplay = true }
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.cornerRadius = 8
        layer?.backgroundColor = isSelectedItem
            ? NSColor.selectedContentBackgroundColor.withAlphaComponent(0.3).cgColor
            : NSColor.clear.cgColor
    }
}

private final class ArchiveGridItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("ArchiveGridItem")

    private let containerView = AdaptiveGridContainerView()
    private let iconImageView = NSImageView()
    private let nameField = NSTextField(labelWithString: "")
    private weak var coordinator: ArchiveGridView.Coordinator?
    private var entry: ArchiveEntry?

    override func loadView() {
        containerView.wantsLayer = true

        iconImageView.translatesAutoresizingMaskIntoConstraints = false
        iconImageView.imageScaling = .scaleProportionallyUpOrDown

        nameField.translatesAutoresizingMaskIntoConstraints = false
        nameField.alignment = .center
        nameField.lineBreakMode = .byTruncatingMiddle
        nameField.maximumNumberOfLines = 2
        nameField.font = .systemFont(ofSize: 12)
        nameField.isEditable = false
        nameField.isBordered = false
        nameField.drawsBackground = false
        nameField.usesSingleLineMode = false

        containerView.addSubview(iconImageView)
        containerView.addSubview(nameField)

        NSLayoutConstraint.activate([
            iconImageView.topAnchor.constraint(equalTo: containerView.topAnchor, constant: 6),
            iconImageView.centerXAnchor.constraint(equalTo: containerView.centerXAnchor),
            iconImageView.widthAnchor.constraint(equalToConstant: 48),
            iconImageView.heightAnchor.constraint(equalToConstant: 48),

            nameField.topAnchor.constraint(equalTo: iconImageView.bottomAnchor, constant: 4),
            nameField.leadingAnchor.constraint(equalTo: containerView.leadingAnchor, constant: 2),
            nameField.trailingAnchor.constraint(equalTo: containerView.trailingAnchor, constant: -2)
        ])

        view = containerView

        let doubleClick = NSClickGestureRecognizer(target: self, action: #selector(handleDoubleClick))
        doubleClick.numberOfClicksRequired = 2
        containerView.addGestureRecognizer(doubleClick)
    }

    @MainActor
    func configure(entry: ArchiveEntry, coordinator: ArchiveGridView.Coordinator) {
        self.entry = entry
        self.coordinator = coordinator
        nameField.stringValue = entry.name
        nameField.isEditable = false
        nameField.delegate = nil
        iconImageView.image = FileIconCache.icon(for: entry)
        containerView.isSelectedItem = isSelected
    }

    override var isSelected: Bool {
        didSet { containerView.isSelectedItem = isSelected }
    }

    @MainActor
    func beginEditing() {
        guard let entry, coordinator?.model.renamingEntry?.id == entry.id else { return }
        nameField.isEditable = true
        nameField.delegate = coordinator
        view.window?.makeFirstResponder(nameField)
        nameField.currentEditor()?.selectAll(nil)
    }

    @MainActor
    @objc private func handleDoubleClick() {
        guard let entry else { return }
        coordinator?.activate(entry)
    }
}

private final class RowActionCollectionView: NSCollectionView {
    weak var coordinator: ArchiveGridView.Coordinator?

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        if let indexPath = indexPathForItem(at: point) {
            if !selectionIndexPaths.contains(indexPath) {
                selectionIndexPaths = [indexPath]
            }
        } else {
            selectionIndexPaths = []
        }
        // Programmatic selectionIndexPaths updates don't notify NSCollectionViewDelegate.
        coordinator?.syncModelSelectionFromView()
        return coordinator?.buildContextMenu()
    }

    override func keyDown(with event: NSEvent) {
        guard let model = coordinator?.model, model.renamingEntry == nil else {
            super.keyDown(with: event)
            return
        }
        if event.charactersIgnoringModifiers == " " {
            model.quickLookSelected()
            return
        }
        if event.keyCode == 36 || event.keyCode == 76 {
            if model.selection.count == 1, model.canModify {
                model.beginRenameSelected()
                return
            }
        }
        if event.keyCode == 51 || event.keyCode == 117 {
            if !model.selection.isEmpty, model.canModify {
                model.deleteSelected()
                return
            }
        }
        if event.modifierFlags.contains(.command), event.keyCode == 126 {
            model.navigateUp()
            return
        }
        super.keyDown(with: event)
    }
}
