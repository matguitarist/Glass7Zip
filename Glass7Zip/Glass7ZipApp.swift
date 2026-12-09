import AppShellUpdates
import LogKitUI
import SwiftUI

private struct ArchiveViewModelKey: FocusedValueKey {
    typealias Value = ArchiveViewModel
}

extension FocusedValues {
    var archiveViewModel: ArchiveViewModel? {
        get { self[ArchiveViewModelKey.self] }
        set { self[ArchiveViewModelKey.self] = newValue }
    }
}

@main
struct Glass7ZipApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var logModel = LogViewerModel(store: .app)

    init() {
        #if DEBUG
        AppUpdater.isAllowed = false
        #endif
        _ = AppUpdater.shared
    }

    var body: some Scene {
        WindowGroup(id: "archive") {
            ArchiveWindowRoot(appDelegate: appDelegate)
        }
        .commands {
            ArchiveCommands()
        }

        Window("Log", id: "log") {
            LogViewer(model: logModel)
                .navigationTitle(String(localized: "Log"))
                .frame(minWidth: 640, minHeight: 400)
                .noInitialFocus()
        }

        Settings {
            SettingsView()
        }
    }
}

private struct ArchiveWindowRoot: View {
    let appDelegate: AppDelegate
    @State private var model = ArchiveViewModel()
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        ContentView()
            .environment(model)
            .focusedSceneValue(\.archiveViewModel, model)
            .frame(minWidth: 720, minHeight: 460)
            .noInitialFocus()
            .onAppear {
                if let pending = appDelegate.takeNextPendingURL() {
                    model.load(url: pending)
                }
                appDelegate.register(windowModel: model) { [openWindow] in
                    openWindow(id: "archive")
                }
            }
            .onDisappear {
                appDelegate.unregister(windowModel: model)
            }
    }
}

private struct ArchiveCommands: Commands {
    @FocusedValue(\.archiveViewModel) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            CheckForUpdatesButton()
        }

        CommandGroup(replacing: .newItem) {
            Button("New Archive…") { model?.newArchive() }
                .keyboardShortcut("n")
                .disabled(model == nil)
            Button("Open Archive…") { model?.openArchive() }
                .keyboardShortcut("o")
                .disabled(model == nil)
            Divider()
            Button("New Window") { openWindow(id: "archive") }
                .keyboardShortcut("n", modifiers: [.command, .shift])
        }

        CommandMenu("Archive") {
            Button("Extract Selected…") { model?.extractSelected() }
                .keyboardShortcut("e")
                .disabled(model?.archiveURL == nil || (model?.selection.isEmpty ?? true) || (model?.isBusy ?? false))

            Button("Extract All…") { model?.extractAll() }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(model?.archiveURL == nil || (model?.isBusy ?? false))

            Divider()

            Button("Add Files…") { model?.addFiles() }
                .disabled(!(model?.canModify ?? false))

            Button("New Folder") { model?.createNewFolder() }
                .keyboardShortcut("n", modifiers: [.command, .option])
                .disabled(!(model?.canModify ?? false))

            Button("Rename") { model?.beginRenameSelected() }
                .disabled(!(model?.canModify ?? false) || model?.selection.count != 1)

            Button("Delete Immediately…") { model?.deleteSelected() }
                .disabled(!(model?.canModify ?? false) || (model?.selection.isEmpty ?? true))

            Divider()

            Button("Get Info") { model?.isShowingInspector.toggle() }
                .keyboardShortcut("i")
                .disabled(model?.archiveURL == nil)

            Button("Test Archive Integrity") { model?.testArchive() }
                .keyboardShortcut("t", modifiers: [.command, .shift])
                .disabled(model?.archiveURL == nil || (model?.isBusy ?? false))

            Button("Refresh") { model?.refresh() }
                .keyboardShortcut("r")
                .disabled(model?.archiveURL == nil || (model?.isBusy ?? false))
        }

        CommandGroup(after: .windowArrangement) {
            Button("Log") { openWindow(id: "log") }
                .keyboardShortcut("l", modifiers: [.command, .option])
        }
    }
}
