import Foundation

public enum ArtKind: String, Sendable {
    case hero, logo, capsule
}

/// Where the full-screen backdrop can come from, in the order the client tries them.
public enum BackdropSource: Equatable, Sendable {
    case apollo(appId: Int, kind: ArtKind)
    case steamCDN(URL)
    /// The signed-in user's desktop wallpaper. Backdrop only, never the tile.
    case wallpaper
    /// The host colour with the desktopcomputer symbol.
    case colourAndSymbol
    /// One generic image bundled with the app, for hosts that have not paired.
    case bundledGeneric
}

/// Steam's content delivery network addresses for an app. Newer games use hashed paths, so a 404 is expected for some.
public func steamCDNURLs(appId: Int, kind: ArtKind) -> [URL] {
    let base = "https://cdn.cloudflare.steamstatic.com/steam/apps/\(appId)/"
    let files: [String] = switch kind {
    case .hero: ["library_hero.jpg"]
    case .logo: ["logo.png"]
    case .capsule: ["library_600x900_2x.jpg", "library_600x900.jpg", "header.jpg"]
    }
    return files.compactMap { URL(string: base + $0) }
}

public func backdropSources(paired: Bool, activity: ActivityResponse?) -> [BackdropSource] {
    guard paired else { return [.bundledGeneric] }
    switch activity {
    case .activity(let a)? where a.lastPlayed != nil:
        let id = a.lastPlayed!.appId
        return [.apollo(appId: id, kind: .hero)]
            + steamCDNURLs(appId: id, kind: .hero).map(BackdropSource.steamCDN)
            + [.apollo(appId: id, kind: .capsule)]
            + steamCDNURLs(appId: id, kind: .capsule).map(BackdropSource.steamCDN)
            + [.wallpaper, .colourAndSymbol]
    case .withheld?:
        return [.colourAndSymbol]
    default:
        return [.wallpaper, .colourAndSymbol]
    }
}

/// Steam's store API, which names each game's art files. Without the context it answers 200 with an empty response.
public func steamStoreItemURL(appId: Int) -> URL {
    let input = #"{"ids":[{"appid":\#(appId)}],"context":{"language":"english","country_code":"US"},"data_request":{"include_assets":true}}"#
    var url = URLComponents(string: "https://api.steampowered.com/IStoreBrowseService/GetItems/v1/")!
    url.queryItems = [URLQueryItem(name: "input_json", value: input)]
    return url.url!
}

/// Addresses named by a store API response, best first. Newer games keep their art under a hashed
/// folder that only this response names, so the unhashed `steamCDNURLs` return 404 for them.
public func steamAssetURLs(appId: Int, kind: ArtKind, storeItem: Data) -> [URL] {
    let json = try? JSONSerialization.jsonObject(with: storeItem) as? [String: Any]
    let items = (json?["response"] as? [String: Any])?["store_items"] as? [[String: Any]]
    let assets = items?.first?["assets"] as? [String: Any] ?? [:]
    let keys: [String] = switch kind {
    case .hero: ["library_hero"]
    case .capsule: ["library_capsule_2x", "library_capsule", "header"]
    case .logo: []
    }
    // A relative path such as "6800d1c9…/library_hero.jpg". Anything else is not used as a path.
    return keys.compactMap { assets[$0] as? String }
        .filter { path in
            path.hasSuffix(".jpg") && !path.hasPrefix("/") && !path.contains("..")
                && path.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "_-/.".contains($0)) }
        }
        .compactMap { URL(string: "https://shared.akamai.steamstatic.com/store_item_assets/steam/apps/\(appId)/\($0)") }
}
