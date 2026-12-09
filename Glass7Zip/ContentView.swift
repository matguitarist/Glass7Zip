import SwiftUI

struct ContentView: View {
    @Environment(ArchiveViewModel.self) private var model
    @State private var isDropTargeted = false

    var body: some View {
        @Bindable var bindableModel = model
        NavigationSplitView {
            SidebarView()
        } detail: {
            Group {
                if let archiveURL = model.archiveURL {
                    VStack(spacing: 0) {
                        BreadcrumbBar()
                        Divider()
                        Group {
                            switch model.viewMode {
                            case .list:
                                ArchiveTableView(archiveURL: archiveURL)
                            case .grid:
                                ArchiveGridView(archiveURL: archiveURL)
                            }
                        }
                        Divider()
                        StatusBarView()
                    }
                    .searchable(text: $bindableModel.searchQuery, prompt: Text("Search archive"))
                } else {
                    EmptyStateView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .toolbar {
                ArchiveToolbarContent()
            }
            .overlay(alignment: .top) {
                if model.isBusy {
                    BusyIndicator()
                        .padding(.top, 8)
                }
            }
            .overlay {
                if isDropTargeted {
                    RoundedRectangle(cornerRadius: 20)
                        .strokeBorder(.tint, lineWidth: 3)
                        .padding(8)
                        .allowsHitTesting(false)
                }
            }
            .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                model.handleDrop(providers: providers)
            }
        }
        .navigationSplitViewStyle(.balanced)
        .onReceive(NotificationCenter.default.publisher(for: .archiveDragExportFailed).receive(on: DispatchQueue.main)) { note in
            if note.userInfo?[DragExport.needsPasswordKey] as? Bool == true {
                model.dragNeedsPassword()
                return
            }
            let message = (note.userInfo?["message"] as? String) ?? String(localized: "Unknown error")
            model.errorMessage = String(localized: "Drag export failed: \(message)")
        }
        .alert(
            "Error",
            isPresented: Binding(
                get: { model.errorMessage != nil },
                set: { if !$0 { model.errorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
        .alert(
            "Glass7Zip",
            isPresented: Binding(
                get: { model.infoMessage != nil },
                set: { if !$0 { model.infoMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) { model.infoMessage = nil }
        } message: {
            Text(model.infoMessage ?? "")
        }
    }
}

/// Spinner, or a progress bar once 7-Zip reports a percentage, with a way to stop.
private struct BusyIndicator: View {
    @Environment(ArchiveViewModel.self) private var model

    var body: some View {
        HStack(spacing: 8) {
            if let progress = model.progress {
                ProgressView(value: progress)
                    .frame(width: 140)
                Text(progress, format: .percent.precision(.fractionLength(0)))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            } else {
                ProgressView()
                    .controlSize(.small)
            }
            Button {
                model.cancelCurrentOperation()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Cancel")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .glassEffect(in: .capsule)
    }
}
