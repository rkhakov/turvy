import SwiftUI

struct MenuView: View {
    @Bindable var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 14) {
            header

            if model.isTrusted {
                HStack(spacing: 10) {
                    DeviceTile(
                        symbol: "computermouse",
                        title: "Mouse wheel",
                        direction: model.isEnabled ? model.wheel : model.system
                    )
                    DeviceTile(
                        symbol: "rectangle.and.hand.point.up.left",
                        title: "Trackpad",
                        direction: model.system
                    )
                }
                .opacity(model.isEnabled ? 1 : 0.6)

                settings
                driverNote
            } else {
                accessCard
            }

            Divider()
            footer
        }
        .padding(16)
        .frame(width: 320)
        .animation(.smooth, value: model.isTrusted)
        .animation(.smooth, value: model.isEnabled)
        .onAppear(perform: model.refreshLaunchAtLogin)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "computermouse.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(
                    LinearGradient(colors: [.indigo, .teal], startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: .rect(cornerRadius: 8)
                )
                .symbolEffect(.bounce, value: model.isEnabled)

            VStack(alignment: .leading, spacing: 1) {
                Text("Turvy").font(.headline)
                Text(status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .contentTransition(.opacity)
            }

            Spacer()

            Toggle("Turvy", isOn: $model.isEnabled)
                .toggleStyle(.switch)
                .labelsHidden()
                .disabled(!model.isTrusted)
        }
    }

    private var status: String {
        if !model.isTrusted { return "Needs Accessibility access" }
        if !model.isEnabled { return "Paused" }
        return model.reversesWheel ? "Reversing the mouse wheel" : "Wheel already matches the system"
    }

    private var settings: some View {
        VStack(spacing: 0) {
            row("Mouse wheel") {
                Picker("Mouse wheel", selection: $model.wheel) {
                    ForEach(ScrollDirection.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 150)
                .disabled(!model.isEnabled)
            }
            Divider().padding(.leading, 12)
            row("Trackpad") {
                Text(model.system.title).foregroundStyle(.secondary)
                Button("Change…", action: model.openTrackpadSettings)
                    .controlSize(.small)
                    .help("Trackpad direction is the Natural scrolling setting in System Settings")
            }
            Divider().padding(.leading, 12)
            row("Open at login") {
                Toggle(
                    "Open at login",
                    isOn: Binding(get: { model.launchesAtLogin }, set: { model.setLaunchesAtLogin($0) })
                )
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
            }
        }
        .background(.fill.quaternary, in: .rect(cornerRadius: 12))
    }

    private func row(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        HStack(spacing: 8) {
            Text(title)
            Spacer()
            content()
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 36)
    }

    private var driverNote: some View {
        DisclosureGroup("Using Logitech Options+ or a similar driver?") {
            Text("Drivers with smooth scrolling send wheel events that look like trackpad events. Turvy leaves those alone, so turn smooth scrolling off in the driver to let Turvy handle the wheel.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
        }
        .font(.caption)
    }

    private var accessCard: some View {
        VStack(spacing: 10) {
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 28))
                .foregroundStyle(.orange)
                .symbolEffect(.wiggle, options: .nonRepeating)
            Text("Turvy needs Accessibility access to change scroll direction.")
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button("Allow Access…") {
                openWindow(id: TurvyApp.onboarding)
                NSApp.activate()
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .background(.fill.quaternary, in: .rect(cornerRadius: 12))
    }

    private var footer: some View {
        HStack {
            Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")")
                .font(.caption)
                .foregroundStyle(.tertiary)
            Spacer()
            Button("Quit Turvy") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
    }
}
