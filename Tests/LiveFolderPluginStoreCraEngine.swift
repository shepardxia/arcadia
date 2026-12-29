import Foundation

@MainActor
public enum CraEngineRuntime {
    public static func fetchPluginURL(
        _ url: String,
        headers: [String: String]?,
        profilePath: String?,
        completion: @escaping (Int, String, String, String) -> Void
    ) {
        completion(0, url, "", "")
    }

    public static func postPluginURL(
        _ url: String,
        json: String,
        headers: [String: String]?,
        profilePath: String?,
        completion: @escaping (Int, String, String, String) -> Void
    ) {
        completion(0, url, "", "")
    }
}
