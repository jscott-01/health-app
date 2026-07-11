import SwiftUI

@main
struct HealthApp: App {
    @StateObject private var mealPlanning = MealPlanningCoordinator()
    @StateObject private var healthViewModel = HealthViewModel()

    var body: some Scene {
        WindowGroup {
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
            .environmentObject(mealPlanning)
            .environmentObject(healthViewModel)
        }
    }
}
