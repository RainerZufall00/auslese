import Foundation

/// Der App-Name steht an genau einer Stelle: im Build-Setting `APP_DISPLAY_NAME` des Projekts.
enum AppInfo {
    static var displayName: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Nextgen RSS"
    }
}
