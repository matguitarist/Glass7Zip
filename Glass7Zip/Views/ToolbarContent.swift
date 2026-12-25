import SwiftUI

struct ArchiveToolbarContent: ToolbarContent {
    @Environment(ArchiveViewModel.self) private var model

    var body: some ToolbarContent {
        @Bindable var bindableModel = model

        ToolbarItemGroup(placement: .navigation) {
            Button {
                model.goBack()
            } label: {
                Image(systemName: "chevron.left")
            }
            .disabled(!model.canGoBack)
            .keyboardShortcut("[", modifiers: .command)
            .help("Go back")

            Button {
                model.goForward()
            } label: {
                Image(systemName: "chevron.right")
            }
            .disabled(!model.canGoForward)
            .keyboardShortcut("]", modifiers: .command)
            .help("Go forward")
        }

        // The builder in Xcode 26 takes 10 items at most, so these count as one.
        Group {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    model.openArchive()
                } label: {
                    Label("Open…", systemImage: "folder.badge.plus")
                }
                .help("Open an existing archive")
            }

            ToolbarItem(placement: .primaryAction) {
                Button {
                    model.newArchive()
                } label: {
                    Label("New…", systemImage: "doc.badge.plus")
                }
                .help("Create a new archive")
            }

            ToolbarSpacer(.fixed, placement: .primaryAction)

            ToolbarItem(placement: .primaryAction) {
                Button {
                    model.addFiles()
                } label: {
                    Label("Add…", systemImage: "plus")
                }
                .disabled(!model.canModify)
                .help(model.archiveURL != nil && !model.isEditable ? "This archive format is read-only" : "Add files to this archive")
            }

            ToolbarItem(placement: .primaryAction) {
                Button {
                    model.deleteSelected()
                } label: {
                    Label("Delete Immediately", systemImage: "minus")
                }
                .disabled(model.selection.isEmpty || !model.canModify)
                .help("Permanently delete the selected items from this archive")
            }
        }

        ToolbarSpacer(.fixed, placement: .primaryAction)

        ToolbarItem(placement: .primaryAction) {
            Button {
                model.extractSelected()
            } label: {
                Label("Extract…", systemImage: "square.and.arrow.down")
            }
            .disabled(model.selection.isEmpty || model.isBusy)
            .help("Extract the selected items to a folder")
        }

        ToolbarItem(placement: .primaryAction) {
            Button {
                model.extractAll()
            } label: {
                Label("Extract All…", systemImage: "tray.and.arrow.down")
            }
            .disabled(model.archiveURL == nil || model.isBusy)
            .help("Extract everything in this archive to a folder")
        }

        ToolbarItem(placement: .primaryAction) {
            Button {
                model.testArchive()
            } label: {
                Label("Test", systemImage: "checkmark.shield")
            }
            .disabled(model.archiveURL == nil || model.isBusy)
            .help("Verify archive integrity")
        }

        ToolbarItem(placement: .primaryAction) {
            Button {
                model.isShowingInspector.toggle()
            } label: {
                Label("Info", systemImage: "info.circle")
            }
            .disabled(model.archiveURL == nil)
            .help("Show archive information")
            .popover(isPresented: $bindableModel.isShowingInspector, arrowEdge: .bottom) {
                ArchiveInspectorView()
                    .environment(model)
            }
        }

        ToolbarSpacer(.flexible, placement: .primaryAction)

        ToolbarItem(placement: .primaryAction) {
            Picker("View", selection: $bindableModel.viewMode) {
                Image(systemName: "list.bullet").tag(ArchiveViewMode.list)
                Image(systemName: "square.grid.2x2").tag(ArchiveViewMode.grid)
            }
            .pickerStyle(.segmented)
            .disabled(model.archiveURL == nil)
            .help("Change the item view mode")
        }
    }
}
