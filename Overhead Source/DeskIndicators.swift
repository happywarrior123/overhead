import SwiftUI
import Intents
import UniformTypeIdentifiers
import CoreImage
import CoreLocation
import Combine
import CoreAudio
import MediaPlayer

/// Routing volume, brightness, charger, Focus and accessory changes to the right overlay.
extension Desk {
    func repositionSideVolumeHUD(_ anchor: NotchHUDAnchor) {
        sideVolumeHUD.moveBesideNotch(anchor)
    }

    func showIndicator(_ indicator: NotchIndicator) {
        let defaults = UserDefaults.standard
        let preference: String?
        switch indicator.kind {
        case .general: preference = nil
        case .brightness: preference = "brightnessOverlay"
        case .volume: preference = "volumeOverlay"
        case .charger: preference = "chargerOverlay"
        case .output: preference = "outputOverlay"
        case .accessory: preference = "accessoryOverlay"
        case .listeningMode: preference = "listeningModeOverlay"
        case .focus: preference = "focusOverlay"
        }
        if let preference, !(defaults.object(forKey:preference) as? Bool ?? (indicator.kind != .focus)) {return}
        if focus == "On",let preference = indicator.kind.focusPreference,
           !(defaults.object(forKey:preference) as? Bool ?? true) {return}
        let (durationKey,defaultDuration): (String,Double)
        switch indicator.kind {
        case .charger: (durationKey,defaultDuration) = ("chargerOverlayDuration",2)
        case .accessory,.listeningMode: (durationKey,defaultDuration) = ("accessoryOverlayDuration",2)
        default: (durationKey,defaultDuration) = ("overlayDuration",2)
        }
        let duration = min(8,max(1,defaults.object(forKey:durationKey) as? Double ?? defaultDuration))
        let style: String?
        switch indicator.kind {
        case .brightness:
            style = defaults.string(forKey:"brightnessStyle").flatMap { $0.isEmpty ? nil : $0 }
                ?? ((defaults.object(forKey:"edgeBrightnessHUD") as? Bool ?? true) ? "Screen Edge" : "Notch")
        case .volume: style = defaults.string(forKey:"volumeStyle") ?? "Beside Notch"
        case .charger: style = defaults.string(forKey:"chargerStyle")
        case .accessory: style = defaults.string(forKey:"accessoryStyle")
        default: style = nil
        }
        let accent = defaults.bool(forKey:"sensorySongColor") ? songColor : nil
        if indicator.kind.isSensory,style == "Beside Notch",
           sideVolumeHUD.show(indicator,duration:duration,accent:accent,anchor:notchHUDAnchor?()) {
            if hud?.kind == indicator.kind {
                hideHUD?.cancel()
                hud = nil
            }
            return
        }
        if style == "Screen Edge",indicator.kind == .brightness || indicator.kind == .volume {
            brightnessHUD.show(indicator,duration:duration,accent:accent)
            return
        }
        var display = indicator
        if style == "Compact" {
            display.compact = true
            if indicator.kind == .charger {
                display.label = indicator.label.components(separatedBy:" · ").first ?? indicator.label
            }
            if indicator.kind == .accessory,display.label.hasSuffix(" connected") {
                display.label.removeLast(" connected".count)
            }
        }
        if notchLevelDragging,hud?.kind == display.kind {
            // Keep the dragged level; monitoring lags slightly behind it.
            display.level = hud?.level
            if hud != display {hud = display}
            return
        }
        if hud != display { hud = display }
        notchLevelDuration = duration
        scheduleHUDHide(after:duration)
    }

    /// Hides the notch overlay after a delay, or later while the pointer is on the notch showing a
    /// level (so it can be dragged).
    func scheduleHUDHide(after delay: TimeInterval) {
        hideHUD?.cancel()
        let task = DispatchWorkItem { [weak self] in
            guard let self else {return}
            if self.notchLevelDragging || (self.hud?.kind.isSensory == true && self.pointerIsOnNotch) {
                self.scheduleHUDHide(after:0.4)
                return
            }
            self.hud = nil
        }
        hideHUD = task
        DispatchQueue.main.asyncAfter(deadline:.now() + delay,execute:task)
    }

    var pointerIsOnNotch: Bool {
        guard let notch = notchHUDAnchor?()?.notch else {return false}
        return notch.insetBy(dx:-6,dy:-6).contains(NSEvent.mouseLocation)
    }

    /// The volume or brightness level in the notch was dragged or scrolled with the mouse.
    func scrubNotchLevel(_ value: Double,ended: Bool) {
        guard let current = hud,current.kind.isSensory else {return}
        let value = min(1,max(0,value))
        notchLevelDragging = !ended
        LevelHUDController.apply(current.kind,value)
        let percent = Int((value * 100).rounded())
        var updated = current
        updated.level = percent
        if current.kind == .volume {
            updated = NotchIndicator(label:"Volume",icon:volumeIcon(level:percent),
                                     level:percent,kind:.volume,compact:current.compact,previousLevel:current.previousLevel)
        }
        if hud != updated {hud = updated}
        if ended {scheduleHUDHide(after:min(notchLevelDuration,1.5))} else {hideHUD?.cancel()}
    }

    /// Shows the screen edge slider at the current level, so a change to its look can be seen.
    func previewEdgeSlider(volume: Bool) {
        let indicator: NotchIndicator
        if volume {
            let output = OutputState()
            let level = output.muted ? 0 : output.volume.map(NotchIndicator.percent) ?? 50
            indicator = NotchIndicator(label:"Volume",icon:volumeIcon(level:level),level:level,kind:.volume)
        } else {
            let level = BuiltInBrightness.current.map(NotchIndicator.percent) ?? 50
            indicator = NotchIndicator(label:"Brightness",icon:"sun.max.fill",level:level,kind:.brightness)
        }
        brightnessHUD.show(indicator,duration:2,accent:nil)
    }

    func checkAccessories(){
        guard !accessoryCheckPending else { return }
        accessoryCheckPending = true
        if accessories.isEmpty { accessories = "Checking Bluetooth…" }
        DispatchQueue.global(qos:.utility).async {let result = accessoryReport();DispatchQueue.main.async {self.accessories = result; self.accessoryCheckPending = false; self.lastAccessoryCheck = Date()}}
    }

    func refreshAccessoryStatus() {
        if Date().timeIntervalSince(lastAccessoryCheck) > 30 { checkAccessories() }
    }
}
