import AppKit
import SwiftUI
import ApplicationServices

/// Overhead's features that rely on private or permission-gated macOS behavior, whether each is
/// working on this Mac right now, and what Overhead does instead when it isn't. A macOS update
/// can break any of the private ones; this shows it rather than failing silently.
struct CompatibilityCheck: Identifiable {
    enum Status {case working, limited, off}
    let id: String
    let status: Status
    let detail: String

    static func current(_ desk: Desk) -> [CompatibilityCheck] {
        let health = desk.nowPlaying.health
        let trusted = AXIsProcessTrusted()
        return [
            CompatibilityCheck(id:"Now Playing for any app",
                status:health.isWorking ? .working : (health == .starting ? .limited : .off),
                detail:health.isWorking ? "Follows whichever app is playing."
                    : "\(health.summary). Overhead reads Spotify, Apple Music and Chrome directly instead."),
            CompatibilityCheck(id:"Lock screen player",
                status:LockScreenLayer.isAvailable ? .working : .off,
                detail:LockScreenLayer.isAvailable ? "Shows above the macOS lock screen."
                    : "This macOS doesn't allow it. The notch player still works."),
            CompatibilityCheck(id:"Brightness",
                status:BuiltInBrightness.available ? .working : .off,
                detail:BuiltInBrightness.available ? "Reads and sets the built-in display's brightness."
                    : "Unavailable (no built-in display, or macOS changed). macOS shows its own brightness pop-up."),
            CompatibilityCheck(id:"Volume and brightness keys",
                status:MediaKeys.isActive ? .working : .limited,
                detail:MediaKeys.isActive ? "Overhead handles the keys, so only its pop-ups appear."
                    : trusted ? "Off, or waiting for a restart. macOS shows its own pop-ups."
                              : "Needs Accessibility access. macOS shows its own pop-ups."),
            CompatibilityCheck(id:"Accessibility access",
                status:trusted ? .working : .off,
                detail:trusted ? "Granted." : "Not granted: the media keys and Apple Music's Go to Current Song need it."),
        ]
    }
}

struct CompatibilityList: View {
    @ObservedObject var desk: Desk

    var body: some View {
        TimelineView(.periodic(from:.now,by:2)) { _ in
            VStack(alignment:.leading,spacing:10) {
                ForEach(CompatibilityCheck.current(desk)) { check in
                    HStack(alignment:.firstTextBaseline,spacing:8) {
                        Image(systemName:icon(check.status)).foregroundStyle(color(check.status))
                            .accessibilityLabel(label(check.status))
                        VStack(alignment:.leading,spacing:2) {
                            Text(check.id).fontWeight(.semibold)
                            Text(check.detail).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                if !AXIsProcessTrusted() {
                    Button("Open Accessibility Settings") {
                        NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                    }
                }
            }
        }
    }

    private func icon(_ status: CompatibilityCheck.Status) -> String {
        switch status {case .working: "checkmark.circle.fill"; case .limited: "exclamationmark.circle.fill"; case .off: "xmark.circle.fill"}
    }
    private func color(_ status: CompatibilityCheck.Status) -> Color {
        switch status {case .working: .green; case .limited: .orange; case .off: .secondary}
    }
    private func label(_ status: CompatibilityCheck.Status) -> String {
        switch status {case .working: "Working"; case .limited: "Limited"; case .off: "Unavailable"}
    }
}
