import AppShellUpdates
import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") {
                Form {
                    Section("Language") {
                        LanguagePicker()
                    }
                }
                .formStyle(.grouped)
                .fitsContent()
            }

            Tab("Updates", systemImage: "arrow.triangle.2.circlepath") {
                Form {
                    UpdatesSection()
                }
                .formStyle(.grouped)
                .fitsContent()
            }
        }
        .frame(width: 440)
        .noInitialFocus()
    }
}
