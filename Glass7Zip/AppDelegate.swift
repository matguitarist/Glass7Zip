import AppKit
import AppShellUpdates
import LogKit

/// Bridges AppKit's "open these files" event (double-click in Finder, drag onto
/// the Dock icon, `open -a Glass7Zip file.7z`) into per-window SwiftUI view models.
/// URLs that arrive before a window registers are buffered and handed out as
/// windows appear; additional URLs open new windows so multiple archives can be
/// viewed side by side.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private final class WeakModel {
        weak var value: ArchiveViewModel?
        init(_ value: ArchiveViewModel) { self.value = value }
    }

    private var windowModels: [WeakModel] = []
    private var openNewWindow: (() -> Void)?
    private var pendingURLs: [URL] = []

    func register(windowModel: ArchiveViewModel, openNewWindow: @escaping () -> Void) {
        self.openNewWindow = openNewWindow
        windowModels.removeAll { $0.value == nil || $0.value === windowModel }
        windowModels.append(WeakModel(windowModel))
    }

    func unregister(windowModel: ArchiveViewModel) {
        windowModels.removeAll { $0.value == nil || $0.value === windowModel }
    }

    func takeNextPendingURL() -> URL? {
        guard !pendingURLs.isEmpty else { return nil }
        return pendingURLs.removeFirst()
    }

    var hasBusyWindow: Bool {
        windowModels.compactMap(\.value).contains(where: \.isBusy)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        TempWorkspace.removeAll()
        AppUpdater.shared.isBusy = { [weak self] in self?.hasBusyWindow ?? false }
    }

    func applicationWillTerminate(_ notification: Notification) {
        TempWorkspace.removeAll()
        LogStore.app.flushFile()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        windowModels.removeAll { $0.value == nil }
        for url in urls {
            // Reuse an already-open empty window if one exists; otherwise open a new window.
            if let empty = windowModels.compactMap(\.value).first(where: { $0.archiveURL == nil }) {
                empty.load(url: url)
            } else if let openNewWindow {
                pendingURLs.append(url)
                openNewWindow()
            } else {
                pendingURLs.append(url)
            }
        }
    }
}
