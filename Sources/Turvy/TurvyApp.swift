import SwiftUI

@main
struct TurvyApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        MenuBarExtra {
            MenuView(model: model)
        } label: {
            Image(systemName: model.isTrusted && model.isEnabled ? "computermouse.fill" : "computermouse")
        }
        .menuBarExtraStyle(.window)

        Window("Welcome to Turvy", id: Self.onboarding) {
            OnboardingView(model: model)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(model.isTrusted ? .suppressed : .presented)
        .restorationBehavior(.disabled)
    }

    static let onboarding = "onboarding"
}
