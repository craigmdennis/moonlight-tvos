import Foundation

/// What the client asks of a paired host. The app adapts `HttpManager` to this; tests use a fake.
public protocol HostAPI: Sendable {
    /// The recent Steam games, read from `GET /applist`.
    func activity() async throws -> ActivityResponse
    /// The host's box art for one of its apps, from `/appasset`. `nil` when the host has none.
    func boxArt(hostAppId: String) async throws -> Data?
    /// The desktop wallpaper from the host. `nil` when the host has none.
    func wallpaper() async throws -> Data?
}

/// Steam's content delivery network. `nil` on 404.
public protocol ArtCDN: Sendable {
    func data(from url: URL) async throws -> Data?
}

/// What a tile draws from, read from the cache. An asleep host looks the same as when last seen.
public struct HostCacheSnapshot: Equatable, Sendable {
    public var activity: ActivityResponse?
    public var fetchedAt: Date?
    public var hero: Data?
    /// The game's portrait poster for the tile: the host's box art, else Steam's capsule.
    public var poster: Data?
    public var wallpaper: Data?
}

/// Files for one host: the last activity JSON, the hero, the poster, the wallpaper, and the fetch time.
struct HostCacheFiles {
    let dir: URL

    private struct Meta: Codable {
        var fetchedAt: Date?
        var heroAppId: Int?
        var posterAppId: Int?
    }

    private var activityURL: URL { dir.appendingPathComponent("activity.json") }
    private var heroURL: URL { dir.appendingPathComponent("hero.img") }
    private var posterURL: URL { dir.appendingPathComponent("poster.img") }
    private var wallpaperURL: URL { dir.appendingPathComponent("wallpaper.img") }
    private var metaURL: URL { dir.appendingPathComponent("meta.json") }

    private func meta() -> Meta {
        (try? Data(contentsOf: metaURL)).flatMap { try? JSONDecoder.iso.decode(Meta.self, from: $0) } ?? Meta()
    }

    private func saveMeta(_ m: Meta) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try JSONEncoder.iso.encode(m).write(to: metaURL, options: .atomic)
    }

    var heroAppId: Int? { meta().heroAppId }
    var posterAppId: Int? { meta().posterAppId }

    var activity: ActivityResponse? {
        (try? Data(contentsOf: activityURL)).flatMap { try? JSONDecoder().decode(ActivityResponse.self, from: $0) }
    }

    func snapshot() -> HostCacheSnapshot {
        HostCacheSnapshot(
            activity: activity,
            fetchedAt: meta().fetchedAt,
            hero: try? Data(contentsOf: heroURL),
            poster: try? Data(contentsOf: posterURL),
            wallpaper: try? Data(contentsOf: wallpaperURL))
    }

    func save(activity: ActivityResponse, at date: Date) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try JSONEncoder().encode(activity).write(to: activityURL, options: .atomic)
        var m = meta()
        m.fetchedAt = date
        try saveMeta(m)
    }

    func saveHero(_ data: Data?, appId: Int?) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data {
            try data.write(to: heroURL, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: heroURL)
        }
        var m = meta()
        m.heroAppId = data == nil ? nil : appId
        try saveMeta(m)
    }

    func savePoster(_ data: Data?, appId: Int?) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data {
            try data.write(to: posterURL, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: posterURL)
        }
        var m = meta()
        m.posterAppId = data == nil ? nil : appId
        try saveMeta(m)
    }

    func saveWallpaper(_ data: Data?) throws {
        if let data {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try data.write(to: wallpaperURL, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: wallpaperURL)
        }
    }

    func remove() {
        try? FileManager.default.removeItem(at: dir)
    }
}

private extension JSONEncoder {
    static var iso: JSONEncoder { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; return e }
}

private extension JSONDecoder {
    static var iso: JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }
}

/// Fetches Steam activity for one host and keeps the last answer on disk.
///
/// A failed fetch changes nothing. The cache is kept until the host is removed or reports a different game.
public actor SteamActivityStore {
    private let files: HostCacheFiles
    private let api: HostAPI
    private let cdn: ArtCDN
    private let now: @Sendable () -> Date

    public init(hostID: String, directory: URL, api: HostAPI, cdn: ArtCDN, now: @escaping @Sendable () -> Date = { Date() }) {
        self.files = HostCacheFiles(dir: directory.appendingPathComponent(hostID, isDirectory: true))
        self.api = api
        self.cdn = cdn
        self.now = now
    }

    public func snapshot() -> HostCacheSnapshot { files.snapshot() }

    /// Remove everything cached for this host.
    public func remove() { files.remove() }

    /// Fetch the activity and, when it changed, the art.
    /// - Parameter includeWallpaper: fetch the wallpaper too. Callers pass `true` when a host comes online or
    ///   the app returns to the foreground, not on the 60-second tick, because the file can be large.
    @discardableResult
    public func refresh(includeWallpaper: Bool) async -> HostCacheSnapshot {
        guard var response = try? await api.activity() else { return files.snapshot() }
        // While a session runs, Vibepollo lists only the running app and its controls, with no
        // LastPlayed. Keep the saved game so the tile keeps its art, and take the running game from the new list.
        if case .activity(let a) = response, a.lastPlayed == nil,
           case .activity(var saved)? = files.activity, saved.lastPlayed != nil {
            saved.runningName = a.runningName
            response = .activity(saved)
        }
        do {
            try files.save(activity: response, at: now())
            switch response {
            case .withheld:
                // The owner withholds activity from this client, so keep nothing.
                try files.saveHero(nil, appId: nil)
                try files.savePoster(nil, appId: nil)
                try files.saveWallpaper(nil)
            case .noSteam:
                try files.saveHero(nil, appId: nil)
                try files.savePoster(nil, appId: nil)
                if includeWallpaper { try await refreshWallpaper() }
            case .activity(let a):
                if let game = a.lastPlayed {
                    if files.heroAppId != game.appId || files.snapshot().hero == nil {
                        try files.saveHero(await fetchSteam(appId: game.appId, kind: .hero), appId: game.appId)
                    }
                    if files.posterAppId != game.appId || files.snapshot().poster == nil {
                        try files.savePoster(await fetchPoster(game), appId: game.appId)
                    }
                    if includeWallpaper, files.snapshot().hero == nil { try await refreshWallpaper() }
                } else {
                    try files.saveHero(nil, appId: nil)
                    try files.savePoster(nil, appId: nil)
                    if includeWallpaper { try await refreshWallpaper() }
                }
            }
        } catch {
            // A write failure leaves whatever was cached.
        }
        return files.snapshot()
    }

    private func refreshWallpaper() async throws {
        if let data = try? await api.wallpaper() { try files.saveWallpaper(data) }
    }

    /// The host's box art, the image its app grid shows, else Steam's portrait capsule.
    private func fetchPoster(_ game: Game) async -> Data? {
        if let id = game.hostAppId, let data = (try? await api.boxArt(hostAppId: id)) ?? nil { return data }
        return await fetchSteam(appId: game.appId, kind: .capsule)
    }

    /// The paths Steam's store API names first, then the old unhashed addresses.
    private func fetchSteam(appId: Int, kind: ArtKind) async -> Data? {
        let item = (try? await cdn.data(from: steamStoreItemURL(appId: appId))) ?? nil
        let urls = (item.map { steamAssetURLs(appId: appId, kind: kind, storeItem: $0) } ?? []) + steamCDNURLs(appId: appId, kind: kind)
        for url in urls {
            if let data = (try? await cdn.data(from: url)) ?? nil { return data }
        }
        return nil
    }
}
