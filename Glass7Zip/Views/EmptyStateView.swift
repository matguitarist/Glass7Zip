import SwiftUI

struct EmptyStateView: View {
    @Environment(ArchiveViewModel.self) private var model

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "shippingbox")
                .font(.system(size: 56))
                .foregroundStyle(.secondary)
            Text("No Archive Open")
                .font(.title2)
            Text("Drop an archive to browse it, or drop files to create one.")
                .font(.callout)
                .foregroundStyle(.secondary)
            HStack {
                Button("Open Archive…") { model.openArchive() }
                    .buttonStyle(.glassProminent)
                Button("New Archive…") { model.newArchive() }
                    .buttonStyle(.glass)
            }
        }
        .padding(32)
        .glassEffect(in: .rect(cornerRadius: 24))
    }
}
