import Foundation

/// Normal builds remain gated until actual WebKit/native/disk acceptance. The
/// explicitly marked image candidate uses the existing RAM-settings/no-login
/// candidate launch path; no persisted preference or loose command-line flag.
enum ImageFeaturePolicy {
    static var enabled: Bool { enabled(info:Bundle.main.infoDictionary) }
    static func enabled(info:[String:Any]?) -> Bool {
        info?["ScribbitMilkdownCandidate"] as? Bool == true && info?["ScribbitImageCandidate"] as? Bool == true
    }
}
