import SwiftUI

@main
struct HealthApp: App {
    @StateObject private var mealPlanning = MealPlanningCoordinator()
    @StateObject private var healthViewModel = HealthViewModel()

    var body: some Scene {
        WindowGroup {
            rootView
            .environmentObject(mealPlanning)
            .environmentObject(healthViewModel)
        }
    }

    /// Unit tests run inside the app. The real screens would load from the
    /// server alongside them, so a test run gets an empty one instead.
    @ViewBuilder
    private var rootView: some View {
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            Color.clear
        } else {
            TabView(selection: $mealPlanning.activeTab) {
                CalendarView()
                    .tabItem {
                        Label("calendar", systemImage: "calendar")
                    }
                    .tag(AppTab.calendar)
                ContentView()
                    .tabItem {
                        Label("food", systemImage: "fork.knife")
                    }
                    .tag(AppTab.food)
                SettingsView()
                    .tabItem {
                        Label("settings", systemImage: "gearshape")
                    }
                    .tag(AppTab.settings)
            }
        }
    }
}
