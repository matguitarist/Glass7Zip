import SwiftUI

struct SidebarView: View {
    @Environment(ArchiveViewModel.self) private var model

    var body: some View {
        List(selection: Binding<String?>(
            get: { model.currentPath },
            set: { model.navigate(toFolder: $0 ?? "") }
        )) {
            Section("Favorites") {
                ForEach(ArchiveViewModel.favoriteLocations) { favorite in
                    Button {
                        model.openArchive(startingAt: favorite.url)
                    } label: {
                        Label(favorite.name, systemImage: favorite.icon)
                            .symbolRenderingMode(.multicolor)
                    }
                    .buttonStyle(.plain)
                }
            }

            if model.archiveURL != nil {
                Section("Archive") {
                    Label("Root", systemImage: "archivebox")
                        .tag("" as String?)

                    OutlineGroup(model.folderTree, children: \.children) { node in
                        Label(node.name, systemImage: "folder")
                            .symbolRenderingMode(.multicolor)
                            .tag(node.id as String?)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .navigationTitle(model.archiveURL?.lastPathComponent ?? "Glass7Zip")
    }
}
