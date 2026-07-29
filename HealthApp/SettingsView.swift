import SwiftUI

struct SettingsView: View {
    var body: some View {
        NavigationStack {
            Form {
                NavigationLink("Display") {
                    DisplaySettingsView()
                }
            }
            .navigationTitle("Settings")
        }
    }
}

struct DisplaySettingsView: View {
    @AppStorage("netCarbsEnabled") private var netCarbsEnabled = true
    @AppStorage("displayFiberEnabled") private var displayFiberEnabled = false
    @AppStorage("displaySugarEnabled") private var displaySugarEnabled = false

    var body: some View {
        Form {
            Section {
                Toggle("Net Carbs", isOn: $netCarbsEnabled)
            } footer: {
                Text("Show Net Carbs (carbs minus fiber) instead of total carbs.")
            }
            Section {
                Toggle("Display Fiber", isOn: $displayFiberEnabled)
            } footer: {
                Text("Show Fiber in the Nutrition details for items and combos.")
            }
            Section {
                Toggle("Display Sugar", isOn: $displaySugarEnabled)
            } footer: {
                Text("Show Sugar in the Nutrition details for items and combos.")
            }
        }
        .navigationTitle("Display")
        .navigationBarTitleDisplayMode(.inline)
    }
}

#Preview {
    SettingsView()
}
