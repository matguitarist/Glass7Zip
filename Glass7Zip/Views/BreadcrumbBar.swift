import SwiftUI

struct BreadcrumbBar: View {
    @Environment(ArchiveViewModel.self) private var model

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            GlassEffectContainer {
                HStack(spacing: 4) {
                    Button {
                        model.navigateToRoot()
                    } label: {
                        Image(systemName: "house")
                    }
                    .buttonStyle(.glass)

                    ForEach(Array(model.breadcrumbs.enumerated()), id: \.offset) { index, name in
                        Image(systemName: "chevron.right")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Button(name) {
                            model.navigateToBreadcrumb(index: index)
                        }
                        .buttonStyle(.glass)
                    }

                    Spacer(minLength: 0)
                }
                .padding(8)
            }
        }
    }
}
