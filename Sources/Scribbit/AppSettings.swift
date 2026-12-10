import Foundation
import ScribbitCore

/// Isolated GUI tests use RAM-only settings. They must never register login items
/// or read/write a production bookmark through the normal startup flow.
@MainActor
final class AppSettings {
    private let defaults: UserDefaults?
    private var memory: [String: Any] = [:]
    init(isolated: Bool) { defaults = isolated ? nil : .standard }
    private func value(_ key: String) -> Any? { defaults?.object(forKey: key) ?? memory[key] }
    /// Only Scribbit-owned keys. Never remove an entire defaults domain.
    /// showNotchIndicator (the frog is always shown) and imageFolderBookmarks
    /// (images need no folder grant) are retired; Reset still clears values
    /// left by older versions.
    func reset() {
        for key in ["noteBookmark", "imageFolderBookmarks", "didOfferLogin", "showNotchIndicator", "animationSpeed", "hoverDelay", "noteHeight", "dismissMargin", "dismissFullSpeed"] {
            if let defaults { defaults.removeObject(forKey: key) }
            else { memory.removeValue(forKey: key) }
        }
    }
    private func set(_ value: Any?, key: String) {
        if let defaults { defaults.set(value, forKey: key) }
        else { memory[key] = value }
    }
    var bookmark: Data? {
        get { value("noteBookmark") as? Data }
        set { set(newValue, key: "noteBookmark") }
    }
    // Independent directory bookmarks. Never infer sibling authority from the
    // selected note bookmark, and remove grants (not assets) on Reset.
    var didOfferLogin: Bool {
        get { value("didOfferLogin") as? Bool ?? false }
        set { set(newValue, key: "didOfferLogin") }
    }
    var animationSpeed: Double {
        get { AnimationSpeed.normalized(value("animationSpeed") as? Double ?? 1) }
        set { set(AnimationSpeed.normalized(newValue), key: "animationSpeed") }
    }
    var hoverDelay: Double {
        get { HoverDelay.normalized(value("hoverDelay") as? Double ?? HoverDelay.defaultValue) }
        set { set(HoverDelay.normalized(newValue), key: "hoverDelay") }
    }
    var dismissZone: DismissZone {
        get {
            DismissZone(margin: CGFloat(value("dismissMargin") as? Double ?? Double(DismissZone.standard.margin)),
                        fullSpeed: CGFloat(value("dismissFullSpeed") as? Double ?? Double(DismissZone.standard.fullSpeed)))
        }
        set {
            let zone = DismissZone(margin: newValue.margin, fullSpeed: newValue.fullSpeed)
            set(Double(zone.margin), key: "dismissMargin"); set(Double(zone.fullSpeed), key: "dismissFullSpeed")
        }
    }
    var noteHeight: Double {
        get { NoteHeight.normalized(value("noteHeight") as? Double ?? NoteHeight.defaultValue) }
        set { set(NoteHeight.normalized(newValue), key: "noteHeight") }
    }

}
