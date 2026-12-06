import SwiftUI

struct SettingsView: View {
    @AppStorage("netCarbsEnabled") private var netCarbsEnabled = true

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Net Carbs", isOn: $netCarbsEnabled)
                } footer: {
                    Text("Show Net Carbs (carbs minus fiber) instead of total carbs.")
                }
            }
            .navigationTitle("Settings")
        }
    }
}

#Preview {
    SettingsView()
}
