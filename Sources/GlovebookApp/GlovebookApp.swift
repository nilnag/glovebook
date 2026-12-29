import SwiftUI
import GlovebookCore

@main
struct GlovebookApp: App {
    var body: some Scene {
        WindowGroup {
            RootTabView()
        }
    }
}

private struct RootTabView: View {
    var body: some View {
        TabView {
            NavigationStack {
                ContentUnavailableView(
                    "Garage",
                    systemImage: "car",
                    description: Text("Glovebox quick-specs and date/odometer maintenance reminders.")
                )
                .navigationTitle("Glovebook")
            }
            .tabItem {
                Label("Garage", systemImage: "car")
            }

            NavigationStack {
                ContentUnavailableView(
                    "Log",
                    systemImage: "fuelpump",
                    description: Text("10-second fill-up, BEV charge session, and service receipt logging.")
                )
                .navigationTitle("Log")
            }
            .tabItem {
                Label("Log", systemImage: "fuelpump")
            }

            NavigationStack {
                List {
                    Section("Privacy & Sync") {
                        LabeledContent("Background GPS", value: "None")
                        LabeledContent("Data Collected", value: "None")
                        LabeledContent("Unit Modes", value: "\(FuelUnitSystem.allCases.count) presets")
                    }
                }
                .navigationTitle("Trends & Binder")
            }
            .tabItem {
                Label("Trends", systemImage: "chart.line.uptrend.xyaxis")
            }
        }
    }
}
