import SwiftUI

@main
struct HealthApp: App {
    var body: some Scene {
        WindowGroup {
            TabView {
                ContentView()
                    .tabItem {
                        Label("food", systemImage: "fork.knife")
                    }
                DiscoverView()
                    .tabItem {
                        Label("discover", systemImage: "sparkles")
                    }
            }
        }
    }
}
