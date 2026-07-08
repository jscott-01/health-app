import SwiftUI

@main
struct HealthApp: App {
    var body: some Scene {
        WindowGroup {
            TabView {
                CalendarView()
                    .tabItem {
                        Label("calendar", systemImage: "calendar")
                    }
                ContentView()
                    .tabItem {
                        Label("food", systemImage: "fork.knife")
                    }
                SettingsView()
                    .tabItem {
                        Label("settings", systemImage: "gearshape")
                    }
            }
        }
    }
}
