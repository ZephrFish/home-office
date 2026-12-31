import SwiftUI

/// Shown at the first launch, and from the gear menu.
struct WelcomeView: View {
    let model: AppModel
    let close: () -> Void
    @Environment(\.openURL) private var openURL

    private enum Access {
        case granted, denied, undecided
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Welcome to Home Office").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    Text("Everything here is optional, and you can come back to it from the gear menu.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Divider()
            row("speaker.wave.2", "Volume of monitors and apps",
                "Uses the permission for system audio recording. Nothing is recorded or stored.",
                audio, "Privacy_ScreenCapture") { model.audio.requestPermission() }
            row("keyboard", "Keys for monitors and windows",
                "Uses the Accessibility permission. The volume and brightness keys then work on monitors, and \(HotKeys.modifiers) with an arrow key arranges windows.",
                keys, "Privacy_Accessibility") {
                model.mediaKeys.controlsVolume = true
                model.mediaKeys.controlsBrightness = true
                if model.mediaKeys.needsPermission { model.mediaKeys.requestPermission() }
            }
            row("calendar", "Next meeting", "Reads your calendars to show it, with a button to join.",
                calendar, "Privacy_Calendars") { Task { await model.calendar.requestAccess() } }
            row("bell", "Alerts", "For low batteries, and for meetings and breaks once you turn those on in Settings.",
                notifications, nil) { Task { await model.notifier.requestPermission() } }
            Divider()
            Toggle("Open at login", isOn: Binding(
                get: { model.system.opensAtLogin }, set: model.system.setOpensAtLogin))
            Toggle("Check for updates once a day, by asking GitHub", isOn: Bindable(model.updates).isOn)
            Label {
                Text("The widget sits on your desktop, behind your windows. Press **\(HotKeys.modifiers)W** to bring it to the front, or click the slider icon in the menu bar.")
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "slider.horizontal.3").foregroundStyle(.tint)
            }
            HStack {
                Spacer()
                Button("Done", action: close).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 500)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func row(
        _ symbol: String, _ title: String, _ detail: String, _ access: Access, _ pane: String?, allow: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.title3).frame(width: 28).foregroundStyle(.tint).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            switch access {
            case .granted:
                Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(.green)
                    .accessibilityLabel("\(title): allowed")
            case .undecided:
                Button("Allow…", action: allow).accessibilityLabel("Allow: \(title)")
            case .denied:
                Button("Settings…") {
                    let settings = pane.map { "com.apple.preference.security?\($0)" }
                        ?? "com.apple.Notifications-Settings.extension"
                    openURL(URL(string: "x-apple.systempreferences:" + settings)!)
                }
                .accessibilityLabel("Open System Settings: \(title)")
            }
        }
    }

    private var audio: Access {
        switch model.audio.permission {
        case .granted: .granted
        case .denied: .denied
        case .undecided: .undecided
        }
    }

    private var keys: Access {
        model.mediaKeys.controlsVolume && !model.mediaKeys.needsPermission ? .granted : .undecided
    }

    private var calendar: Access {
        switch model.calendar.status {
        case .fullAccess: .granted
        case .notDetermined: .undecided
        default: .denied
        }
    }

    private var notifications: Access {
        switch model.notifier.status {
        case .authorized, .provisional: .granted
        case .denied: .denied
        default: .undecided
        }
    }
}
