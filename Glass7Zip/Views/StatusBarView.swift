import SwiftUI

struct StatusBarView: View {
    @Environment(ArchiveViewModel.self) private var model

    var body: some View {
        HStack(spacing: 0) {
            pathBar
            Spacer(minLength: 12)
            Text(model.statusText)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private var pathBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(Array(model.archiveDiskPathComponents.enumerated()), id: \.offset) { index, name in
                    pathSegment(icon: "folder.fill", title: name) {
                        model.revealInFinder(diskPathUpTo: index)
                    }
                    chevron
                }

                pathSegment(icon: "archivebox.fill", title: model.archiveDisplayName) {
                    model.navigateToRoot()
                }

                ForEach(Array(model.breadcrumbs.enumerated()), id: \.offset) { index, name in
                    chevron
                    pathSegment(icon: "folder.fill", title: name) {
                        model.navigateToBreadcrumb(index: index)
                    }
                }
            }
        }
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(.tertiary)
    }

    private func pathSegment(icon: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 11))
                    .symbolRenderingMode(.multicolor)
                Text(title)
            }
        }
        .buttonStyle(.plain)
    }
}
