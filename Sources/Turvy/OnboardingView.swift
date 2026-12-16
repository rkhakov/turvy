import SwiftUI

struct OnboardingView: View {
    let model: AppModel
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        VStack(spacing: 22) {
            illustration

            VStack(spacing: 8) {
                Text(model.isTrusted ? "You're all set" : "Each device, its own direction")
                    .font(.title2.weight(.semibold))
                    .contentTransition(.opacity)
                Text(model.isTrusted
                     ? "Turvy lives in the menu bar. Click its icon to pick the wheel direction."
                     : "Turvy reverses only the mouse wheel and leaves the trackpad as it is. To change scroll events, macOS needs you to allow Turvy in Accessibility settings.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if model.isTrusted {
                Button("Done") { dismissWindow(id: TurvyApp.onboarding) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)
            } else {
                VStack(spacing: 10) {
                    Button("Allow Access…", action: model.requestAccess)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .keyboardShortcut(.defaultAction)
                    Text("Then turn on Turvy in the list. This window updates by itself.")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .padding(.horizontal, 40)
        .padding(.top, 36)
        .padding(.bottom, 28)
        .frame(width: 440)
        .animation(.smooth, value: model.isTrusted)
        .onAppear { NSApp.activate() }
        .task(id: model.isTrusted) {
            guard model.isTrusted else { return }
            NSApp.activate()
            try? await Task.sleep(for: .seconds(3))
            dismissWindow(id: TurvyApp.onboarding)
        }
    }

    private var illustration: some View {
        ZStack {
            Circle()
                .fill(.tint.opacity(0.12))
                .frame(width: 132, height: 132)

            if model.isTrusted {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 64))
                    .foregroundStyle(.green)
                    .symbolEffect(.bounce, options: .nonRepeating, value: model.isTrusted)
                    .transition(.scale.combined(with: .opacity))
            } else {
                HStack(spacing: 14) {
                    Image(systemName: "computermouse")
                        .font(.system(size: 40, weight: .light))
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.tint)
                        .symbolEffect(.wiggle.up, options: .repeat(.periodic(delay: 1.5)))
                    Image(systemName: "rectangle.and.hand.point.up.left")
                        .font(.system(size: 34, weight: .light))
                }
                .transition(.scale.combined(with: .opacity))
            }
        }
    }
}
