import AppKit
import Quartz

final class PreviewViewController: NSViewController {
    private let headerLabel = NSTextField(labelWithString: "")
    private let subheaderLabel = NSTextField(labelWithString: "")
    private let scrollView = NSScrollView()
    private let tableView = NSTableView()
    private var entries: [ArchiveEntry] = []

    private let byteFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter
    }()

    private let folderIcon = NSImage(systemSymbolName: "folder.fill", accessibilityDescription: nil)
    private let docIcon = NSImage(systemSymbolName: "doc.fill", accessibilityDescription: nil)

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 640, height: 480))
        view = root

        headerLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        headerLabel.lineBreakMode = .byTruncatingMiddle

        subheaderLabel.font = .systemFont(ofSize: 11)
        subheaderLabel.textColor = .secondaryLabelColor

        let nameColumn = NSTableColumn(identifier: .init("name"))
        nameColumn.title = "Name"
        nameColumn.width = 340

        let sizeColumn = NSTableColumn(identifier: .init("size"))
        sizeColumn.title = "Size"
        sizeColumn.width = 90

        let dateColumn = NSTableColumn(identifier: .init("date"))
        dateColumn.title = "Modified"
        dateColumn.width = 150

        tableView.addTableColumn(nameColumn)
        tableView.addTableColumn(sizeColumn)
        tableView.addTableColumn(dateColumn)
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.dataSource = self
        tableView.delegate = self
        tableView.headerView = NSTableHeaderView()

        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true

        for subview in [headerLabel, subheaderLabel, scrollView] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(subview)
        }

        NSLayoutConstraint.activate([
            headerLabel.topAnchor.constraint(equalTo: root.topAnchor, constant: 16),
            headerLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            headerLabel.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),

            subheaderLabel.topAnchor.constraint(equalTo: headerLabel.bottomAnchor, constant: 2),
            subheaderLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            subheaderLabel.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),

            scrollView.topAnchor.constraint(equalTo: subheaderLabel.bottomAnchor, constant: 10),
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])
    }
}

extension PreviewViewController: @MainActor QLPreviewingController {
    func preparePreviewOfFile(at url: URL, completionHandler handler: @escaping (Error?) -> Void) {
        Task { @MainActor in
            do {
                let sorted = try await Task.detached(priority: .userInitiated) {
                    let listed = try LibarchiveReader.listEntries(at: url)
                    return listed.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
                }.value
                self.entries = sorted
                self.updateUI(fileName: url.lastPathComponent)
                handler(nil)
            } catch {
                handler(error)
            }
        }
    }

    private func updateUI(fileName: String) {
        headerLabel.stringValue = fileName
        let totalSize = entries.filter { !$0.isDirectory }.reduce(Int64(0)) { $0 &+ $1.size }
        subheaderLabel.stringValue = "\(entries.count) item\(entries.count == 1 ? "" : "s") — "
            + byteFormatter.string(fromByteCount: totalSize)
        tableView.reloadData()
    }
}

private final class NameCellView: NSTableCellView {
    var leadingConstraint: NSLayoutConstraint?
}

extension PreviewViewController: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int {
        entries.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let identifier = tableColumn?.identifier, row < entries.count else { return nil }
        let entry = entries[row]

        switch identifier.rawValue {
        case "name":
            let cell: NameCellView
            if let reused = tableView.makeView(withIdentifier: identifier, owner: self) as? NameCellView {
                cell = reused
            } else {
                cell = NameCellView()
                cell.identifier = identifier

                let imageView = NSImageView()
                imageView.translatesAutoresizingMaskIntoConstraints = false
                let field = NSTextField(labelWithString: "")
                field.lineBreakMode = .byTruncatingMiddle
                field.translatesAutoresizingMaskIntoConstraints = false

                cell.addSubview(imageView)
                cell.addSubview(field)
                cell.imageView = imageView
                cell.textField = field

                let leading = imageView.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 0)
                cell.leadingConstraint = leading
                NSLayoutConstraint.activate([
                    leading,
                    imageView.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                    imageView.widthAnchor.constraint(equalToConstant: 16),
                    imageView.heightAnchor.constraint(equalToConstant: 16),

                    field.leadingAnchor.constraint(equalTo: imageView.trailingAnchor, constant: 6),
                    field.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -4),
                    field.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
                ])
            }
            let depth = max(0, entry.path.split(separator: "/").count - 1)
            cell.leadingConstraint?.constant = CGFloat(depth) * 14
            cell.imageView?.image = entry.isDirectory ? folderIcon : docIcon
            cell.imageView?.contentTintColor = entry.isDirectory ? .systemBlue : .secondaryLabelColor
            cell.textField?.stringValue = entry.name
            return cell

        default:
            let cell: NSTableCellView
            if let reused = tableView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView {
                cell = reused
            } else {
                cell = NSTableCellView()
                cell.identifier = identifier
                let field = NSTextField(labelWithString: "")
                field.lineBreakMode = .byTruncatingMiddle
                field.translatesAutoresizingMaskIntoConstraints = false
                cell.addSubview(field)
                cell.textField = field
                NSLayoutConstraint.activate([
                    field.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
                    field.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: identifier.rawValue == "size" ? -8 : -4),
                    field.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
                ])
            }
            if identifier.rawValue == "size" {
                cell.textField?.alignment = .right
                cell.textField?.textColor = .labelColor
                cell.textField?.stringValue = entry.isDirectory ? "--" : byteFormatter.string(fromByteCount: entry.size)
            } else {
                cell.textField?.alignment = .left
                cell.textField?.textColor = .secondaryLabelColor
                cell.textField?.stringValue = entry.modified?.formatted(date: .abbreviated, time: .shortened) ?? "--"
            }
            return cell
        }
    }
}
