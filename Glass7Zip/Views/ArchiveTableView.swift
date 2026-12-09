import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Native NSTableView wrapper. SwiftUI's Table couldn't reliably distinguish
/// "drag a row out to Finder" from "extend selection across rows" on this OS,
/// so row dragging is implemented via a genuine NSFilePromiseProvider drag
/// source, which operates entirely outside SwiftUI's gesture arbitration.
struct ArchiveTableView: NSViewRepresentable {
    @Environment(ArchiveViewModel.self) private var model
    let archiveURL: URL

    func makeCoordinator() -> Coordinator {
        Coordinator(model: model, archiveURL: archiveURL)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let tableView = RowActionTableView()
        tableView.coordinator = context.coordinator
        tableView.dataSource = context.coordinator
        tableView.delegate = context.coordinator
        tableView.style = .inset
        tableView.allowsMultipleSelection = true
        tableView.allowsColumnResizing = true
        tableView.usesAlternatingRowBackgroundColors = false
        tableView.backgroundColor = .clear
        tableView.doubleAction = #selector(Coordinator.handleDoubleClick)
        tableView.target = context.coordinator
        tableView.setDraggingSourceOperationMask(.copy, forLocal: false)
        tableView.setDraggingSourceOperationMask(.copy, forLocal: true)
        tableView.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle

        let nameColumn = NSTableColumn(identifier: .init("name"))
        nameColumn.title = String(localized: "Name")
        nameColumn.minWidth = 150
        nameColumn.width = 320
        nameColumn.sortDescriptorPrototype = NSSortDescriptor(key: "name", ascending: true)
        tableView.addTableColumn(nameColumn)

        let sizeColumn = NSTableColumn(identifier: .init("size"))
        sizeColumn.title = String(localized: "Size")
        sizeColumn.width = 90
        sizeColumn.sortDescriptorPrototype = NSSortDescriptor(key: "size", ascending: false)
        tableView.addTableColumn(sizeColumn)

        let compressedColumn = NSTableColumn(identifier: .init("compressed"))
        compressedColumn.title = String(localized: "Compressed")
        compressedColumn.width = 100
        compressedColumn.sortDescriptorPrototype = NSSortDescriptor(key: "compressed", ascending: false)
        tableView.addTableColumn(compressedColumn)

        let modifiedColumn = NSTableColumn(identifier: .init("modified"))
        modifiedColumn.title = String(localized: "Modified")
        modifiedColumn.width = 170
        modifiedColumn.sortDescriptorPrototype = NSSortDescriptor(key: "modified", ascending: false)
        tableView.addTableColumn(modifiedColumn)

        tableView.sortDescriptors = [nameColumn.sortDescriptorPrototype!]

        let scrollView = NSScrollView()
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false

        context.coordinator.tableView = tableView
        context.coordinator.reload()
        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        context.coordinator.model = model
        context.coordinator.archiveURL = archiveURL
        context.coordinator.reload()
    }

    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSFilePromiseProviderDelegate, NSTextFieldDelegate {
        var model: ArchiveViewModel
        var archiveURL: URL
        var entries: [ArchiveEntry] = []
        private var rowByID: [ArchiveEntry.ID: Int] = [:]
        private var lastRevision: String = ""
        private var lastSelection: Set<ArchiveEntry.ID> = []
        private var activeSortDescriptor: NSSortDescriptor = NSSortDescriptor(key: "name", ascending: true)
        weak var tableView: NSTableView?

        private let byteFormatter: ByteCountFormatter = {
            let formatter = ByteCountFormatter()
            formatter.countStyle = .file
            return formatter
        }()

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
            guard let tableView else { return }
            guard tableView.currentEditor() == nil else { return }

            let revision = model.entriesRevision
            if revision != lastRevision {
                lastRevision = revision
                applyEntries(model.currentEntries)
                tableView.reloadData()
                lastSelection = []
            }
            syncSelection()
            syncRenameState()
        }

        @MainActor
        private func applyEntries(_ raw: [ArchiveEntry]) {
            entries = sorted(raw, by: activeSortDescriptor)
            rowByID.removeAll(keepingCapacity: true)
            for (idx, entry) in entries.enumerated() {
                rowByID[entry.id] = idx
            }
        }

        private func sorted(_ list: [ArchiveEntry], by descriptor: NSSortDescriptor) -> [ArchiveEntry] {
            let asc = descriptor.ascending
            switch descriptor.key {
            case "size":
                return list.sorted { a, b in
                    if a.isDirectory != b.isDirectory { return a.isDirectory }
                    if a.size != b.size { return asc ? a.size < b.size : a.size > b.size }
                    return ArchiveIndex.finderOrder(a, b)
                }
            case "compressed":
                return list.sorted { a, b in
                    if a.isDirectory != b.isDirectory { return a.isDirectory }
                    if a.compressedSize != b.compressedSize {
                        return asc ? a.compressedSize < b.compressedSize : a.compressedSize > b.compressedSize
                    }
                    return ArchiveIndex.finderOrder(a, b)
                }
            case "modified":
                return list.sorted { a, b in
                    if a.isDirectory != b.isDirectory { return a.isDirectory }
                    let d1 = a.modified ?? .distantPast
                    let d2 = b.modified ?? .distantPast
                    if d1 != d2 { return asc ? d1 < d2 : d1 > d2 }
                    return ArchiveIndex.finderOrder(a, b)
                }
            default:
                return list.sorted { a, b in
                    if a.isDirectory != b.isDirectory { return a.isDirectory }
                    let cmp = a.name.localizedStandardCompare(b.name)
                    return asc ? cmp == .orderedAscending : cmp == .orderedDescending
                }
            }
        }

        @MainActor
        private func syncSelection() {
            guard let tableView else { return }
            guard model.selection != lastSelection else { return }
            lastSelection = model.selection
            var desiredRows = IndexSet()
            for id in model.selection {
                if let row = rowByID[id] {
                    desiredRows.insert(row)
                }
            }
            if tableView.selectedRowIndexes != desiredRows {
                tableView.selectRowIndexes(desiredRows, byExtendingSelection: false)
            }
        }

        @MainActor
        private func syncRenameState() {
            guard let tableView else { return }
            guard let renamingEntry = model.renamingEntry,
                  let row = rowByID[renamingEntry.id] else { return }
            guard tableView.editedRow != row else { return }
            DispatchQueue.main.async { [weak self, weak tableView] in
                guard let self, let tableView,
                      let cell = tableView.view(atColumn: 0, row: row, makeIfNecessary: false) as? NSTableCellView,
                      let field = cell.textField else { return }
                field.isEditable = true
                field.delegate = self
                tableView.editColumn(0, row: row, with: nil, select: true)
            }
        }

        // MARK: - Data source

        func numberOfRows(in tableView: NSTableView) -> Int {
            entries.count
        }

        @MainActor
        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            guard let first = tableView.sortDescriptors.first else { return }
            activeSortDescriptor = first
            applyEntries(model.currentEntries)
            tableView.reloadData()
            lastSelection = []
            syncSelection()
        }

        @MainActor
        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
            guard row < entries.count else { return nil }
            let entry = entries[row]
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
        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let identifier = tableColumn?.identifier, row < entries.count else { return nil }
            let entry = entries[row]
            let columnID = identifier.rawValue

            if let reused = tableView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView {
                configure(reused, for: entry, columnID: columnID)
                return reused
            }

            let cellView = NSTableCellView()
            cellView.identifier = identifier

            let textField = NSTextField(labelWithString: "")
            textField.isEditable = false
            textField.isBordered = false
            textField.drawsBackground = false
            textField.lineBreakMode = .byTruncatingTail
            textField.translatesAutoresizingMaskIntoConstraints = false
            cellView.addSubview(textField)
            cellView.textField = textField

            if columnID == "name" {
                let imageView = NSImageView()
                imageView.translatesAutoresizingMaskIntoConstraints = false
                imageView.imageScaling = .scaleProportionallyUpOrDown
                cellView.addSubview(imageView)
                cellView.imageView = imageView
                NSLayoutConstraint.activate([
                    imageView.leadingAnchor.constraint(equalTo: cellView.leadingAnchor, constant: 2),
                    imageView.centerYAnchor.constraint(equalTo: cellView.centerYAnchor),
                    imageView.widthAnchor.constraint(equalToConstant: 16),
                    imageView.heightAnchor.constraint(equalToConstant: 16),

                    textField.leadingAnchor.constraint(equalTo: imageView.trailingAnchor, constant: 6),
                    textField.trailingAnchor.constraint(equalTo: cellView.trailingAnchor, constant: -4),
                    textField.centerYAnchor.constraint(equalTo: cellView.centerYAnchor)
                ])
            } else {
                NSLayoutConstraint.activate([
                    textField.leadingAnchor.constraint(equalTo: cellView.leadingAnchor, constant: 4),
                    textField.trailingAnchor.constraint(equalTo: cellView.trailingAnchor, constant: -4),
                    textField.centerYAnchor.constraint(equalTo: cellView.centerYAnchor)
                ])
            }

            configure(cellView, for: entry, columnID: columnID)
            return cellView
        }

        @MainActor
        private func configure(_ cellView: NSTableCellView, for entry: ArchiveEntry, columnID: String) {
            switch columnID {
            case "name":
                cellView.textField?.stringValue = entry.name
                cellView.textField?.alignment = .left
                cellView.textField?.isEditable = false
                cellView.imageView?.image = FileIconCache.icon(for: entry)
            case "size":
                cellView.textField?.stringValue = entry.isDirectory
                    ? "--" : byteFormatter.string(fromByteCount: entry.size)
                cellView.textField?.alignment = .right
                cellView.textField?.textColor = .secondaryLabelColor
            case "compressed":
                cellView.textField?.stringValue = entry.isDirectory
                    ? "--" : byteFormatter.string(fromByteCount: entry.compressedSize)
                cellView.textField?.alignment = .right
                cellView.textField?.textColor = .secondaryLabelColor
            case "modified":
                cellView.textField?.stringValue = entry.modified?.formatted(date: .abbreviated, time: .shortened) ?? "--"
                cellView.textField?.alignment = .left
                cellView.textField?.textColor = .secondaryLabelColor
            default:
                break
            }
        }

        @MainActor
        func tableViewSelectionDidChange(_ notification: Notification) {
            guard let tableView else { return }
            let selectedIDs = Set(tableView.selectedRowIndexes.compactMap { idx -> ArchiveEntry.ID? in
                idx < entries.count ? entries[idx].id : nil
            })
            lastSelection = selectedIDs
            if model.selection != selectedIDs {
                model.selection = selectedIDs
            }
        }

        @MainActor
        @objc func handleDoubleClick() {
            guard let tableView, tableView.clickedRow >= 0, tableView.clickedRow < entries.count else { return }
            model.activate(entries[tableView.clickedRow])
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
                model.cancelRename()
                tableView?.window?.makeFirstResponder(tableView)
                return true
            }
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                (control as? NSTextField)?.isEditable = false
                model.renameText = control.stringValue
                model.commitRename()
                tableView?.window?.makeFirstResponder(tableView)
                return true
            }
            return false
        }

        @MainActor
        func controlTextDidEndEditing(_ obj: Notification) {
            guard let textField = obj.object as? NSTextField else { return }
            textField.isEditable = false
            guard model.renamingEntry != nil else { return }
            model.renameText = textField.stringValue
            model.commitRename()
        }

        // MARK: - Context menu

        @MainActor
        func buildContextMenu(forRow row: Int) -> NSMenu {
            let menu = NSMenu()
            let selectedRows = tableView?.selectedRowIndexes ?? IndexSet()
            let canModify = model.canModify

            if canModify, selectedRows.count == 1, let idx = selectedRows.first, idx < entries.count {
                let entry = entries[idx]
                let renameItem = NSMenuItem(title: String(localized: "Rename"), action: #selector(renameAction(_:)), keyEquivalent: "")
                renameItem.target = self
                renameItem.representedObject = entry.path
                menu.addItem(renameItem)
            }

            if !selectedRows.isEmpty {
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
                  let row = rowByID[path], row < entries.count else { return }
            model.beginRename(entries[row])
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

private final class RowActionTableView: NSTableView {
    weak var coordinator: ArchiveTableView.Coordinator?

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        let clickedRow = row(at: point)
        if clickedRow >= 0, !selectedRowIndexes.contains(clickedRow) {
            selectRowIndexes(IndexSet(integer: clickedRow), byExtendingSelection: false)
        } else if clickedRow < 0 {
            deselectAll(nil)
        }
        return coordinator?.buildContextMenu(forRow: clickedRow)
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
        // Return key: Finder-style rename for a single selected item.
        if event.keyCode == 36 || event.keyCode == 76 {
            if model.selection.count == 1, model.canModify {
                model.beginRenameSelected()
                return
            }
        }
        // Backspace / Forward Delete
        if event.keyCode == 51 || event.keyCode == 117 {
            if !model.selection.isEmpty, model.canModify {
                model.deleteSelected()
                return
            }
        }
        // Cmd+Up: navigate to parent folder
        if event.modifierFlags.contains(.command), event.keyCode == 126 {
            model.navigateUp()
            return
        }
        super.keyDown(with: event)
    }
}
