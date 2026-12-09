import SwiftUI

struct ArchiveInspectorView: View {
    @Environment(ArchiveViewModel.self) private var model

    var body: some View {
        Form {
            Section("Archive") {
                LabeledContent("Name", value: model.archiveDisplayName)
                LabeledContent("Format", value: model.archiveFormatLabel)
                LabeledContent("Access", value: model.isEditable ? String(localized: "Read & Write") : String(localized: "Read-only"))
                LabeledContent("Encryption", value: model.password != nil ? String(localized: "Encrypted (unlocked)") : String(localized: "None / Unknown"))
            }

            Section("Contents") {
                LabeledContent("Files", value: model.index.totalFileCount.formatted())
                LabeledContent("Folders", value: model.index.totalFolderCount.formatted())
                LabeledContent("Archive Size", value: formattedBytes(model.archiveFileSizeOnDisk))
                LabeledContent("Uncompressed", value: formattedBytes(model.index.totalUncompressedSize))
                if model.index.totalCompressedSize > 0 {
                    LabeledContent("Compressed", value: formattedBytes(model.index.totalCompressedSize))
                }
                if let savings = model.compressionSavingsText {
                    LabeledContent("Space Saved", value: savings)
                }
            }

            if let url = model.archiveURL {
                Section("Location") {
                    Text(url.deletingLastPathComponent().path)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 340)
    }

    private func formattedBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
