import Foundation

/// Presentation only. Bundle ID, preferences, account storage and update signatures keep their original keys.
public enum AppIdentity {
    public static let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Nous"
}
