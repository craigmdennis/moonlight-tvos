import Foundation
import Testing
@testable import MoonlightKit

private actor Calls {
    var art: [String] = []
    var cdn: [String] = []
    var wallpaper = 0
    func addArt(_ s: String) { art.append(s) }
    func addCDN(_ s: String) { cdn.append(s) }
    func addWallpaper() { wallpaper += 1 }
}

private final class FakeAPI: HostAPI, @unchecked Sendable {
    var response: Result<ActivityResponse, Error> = .failure(URLError(.notConnectedToInternet))
    var boxArts: [String: Data] = [:]   // host app ID -> data
    var wallpaperData: Data? = Data("wall".utf8)
    let calls = Calls()

    func activity() async throws -> ActivityResponse { try response.get() }
    func boxArt(hostAppId: String) async throws -> Data? {
        await calls.addArt(hostAppId)
        return boxArts[hostAppId]
    }
    func wallpaper() async throws -> Data? {
        await calls.addWallpaper()
        return wallpaperData
    }
}

private final class FakeCDN: ArtCDN, @unchecked Sendable {
    /// Keyed by file name, or by the whole path when two games need different files.
    var files: [String: Data] = [:]
    /// What Steam's store API answers.
    var storeItem: Data?
    let calls: Calls
    init(calls: Calls) { self.calls = calls }
    func data(from url: URL) async throws -> Data? {
        await calls.addCDN(url.path)
        if url.host == "api.steampowered.com" { return storeItem }
        return files[url.path] ?? files[url.lastPathComponent]
    }
}

private func activity(_ appId: Int, name: String = "Game", hostAppId: String? = nil) -> ActivityResponse {
    .activity(SteamActivity(lastPlayed: Game(appId: appId, name: name, at: 5, hostAppId: hostAppId)))
}

private func storeItem(hero: String) -> Data {
    Data(#"{"response":{"store_items":[{"assets":{"library_hero":"\#(hero)"}}]}}"#.utf8)
}

private func hero(_ s: String) -> FakeCDN {
    let cdn = FakeCDN(calls: Calls()); cdn.files["library_hero.jpg"] = Data(s.utf8); return cdn
}

private func makeStore(_ api: FakeAPI, _ cdn: FakeCDN, dir: URL, host: String = "host-1") -> SteamActivityStore {
    SteamActivityStore(hostID: host, directory: dir, api: api, cdn: cdn, now: { Date(timeIntervalSince1970: 1_000) })
}

private func tempDir() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("mk-\(UUID().uuidString)")
}

@Suite struct SteamActivityStoreTests {
    @Test func cachesTheActivityAndTheHero() async {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let api = FakeAPI(); api.response = .success(activity(100))
        let store = makeStore(api, hero("hero"), dir: dir)
        let snap = await store.refresh(includeWallpaper: true)
        #expect(snap.activity == activity(100))
        #expect(snap.hero == Data("hero".utf8))
        #expect(snap.fetchedAt == Date(timeIntervalSince1970: 1_000))
        #expect(snap.wallpaper == nil)
        #expect(await api.calls.wallpaper == 0)   // a hero exists, so no wallpaper is fetched
    }

    @Test func findsAHashedHeroThroughTheStoreAPI() async {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let api = FakeAPI(); api.response = .success(activity(100))
        let cdn = FakeCDN(calls: api.calls)
        cdn.storeItem = storeItem(hero: "6800d1c9/library_hero.jpg")
        cdn.files["/store_item_assets/steam/apps/100/6800d1c9/library_hero.jpg"] = Data("hashed".utf8)
        let snap = await makeStore(api, cdn, dir: dir).refresh(includeWallpaper: false)
        #expect(snap.hero == Data("hashed".utf8))
        #expect(await !api.calls.cdn.contains("/steam/apps/100/library_hero.jpg"))
    }

    @Test func fallsBackToTheUnhashedAddressAndNeverUsesTheCapsuleAsHero() async {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let api = FakeAPI(); api.response = .success(activity(100))
        let a = await makeStore(api, hero("cdn-hero"), dir: dir, host: "a").refresh(includeWallpaper: false)
        #expect(a.hero == Data("cdn-hero".utf8))

        let cdn = FakeCDN(calls: api.calls); cdn.files = ["header.jpg": Data("header".utf8)]
        let b = await makeStore(api, cdn, dir: dir, host: "b").refresh(includeWallpaper: false)
        #expect(b.hero == nil)
        #expect(b.poster == Data("header".utf8))
    }

    @Test func usesTheHostsBoxArtForThePoster() async {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let api = FakeAPI(); api.response = .success(activity(100, hostAppId: "7")); api.boxArts["7"] = Data("box".utf8)
        let cdn = hero("hero"); cdn.files["library_600x900_2x.jpg"] = Data("steam".utf8)
        let snap = await makeStore(api, cdn, dir: dir).refresh(includeWallpaper: false)
        #expect(snap.poster == Data("box".utf8))
        #expect(snap.hero == Data("hero".utf8))
    }

    @Test func keepsTheSavedGameWhileASessionRuns() async {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let api = FakeAPI(); api.response = .success(activity(100))
        let store = makeStore(api, hero("hero"), dir: dir)
        _ = await store.refresh(includeWallpaper: false)
        // Vibepollo's list during a session: the running app and its controls, no LastPlayed
        api.response = .success(.activity(SteamActivity(runningName: "Control")))
        let snap = await store.refresh(includeWallpaper: false)
        guard case .activity(let a)? = snap.activity else { Issue.record("expected activity"); return }
        #expect(a.lastPlayed?.appId == 100)
        #expect(a.runningName == "Control")
        #expect(snap.hero == Data("hero".utf8))

        // The session ends: the saved game stays, the running game goes
        api.response = .success(.activity(SteamActivity()))
        guard case .activity(let after)? = await store.refresh(includeWallpaper: false).activity else { return }
        #expect(after.runningName == nil)
        #expect(after.lastPlayed?.appId == 100)
    }

    @Test func cachesThePortraitPosterForTheTile() async {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let api = FakeAPI(); api.response = .success(activity(100))
        let cdn = FakeCDN(calls: api.calls)
        cdn.files = ["library_hero.jpg": Data("hero".utf8), "library_600x900_2x.jpg": Data("poster".utf8),
                     "library_600x900.jpg": Data("small".utf8)]
        let store = makeStore(api, cdn, dir: dir)
        let snap = await store.refresh(includeWallpaper: false)
        #expect(snap.hero == Data("hero".utf8))
        #expect(snap.poster == Data("poster".utf8))

        api.response = .success(.withheld)
        #expect(await store.refresh(includeWallpaper: false).poster == nil)
    }

    @Test func keepsTheCacheWhenAFetchFails() async {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let api = FakeAPI(); api.response = .success(activity(100))
        let store = makeStore(api, hero("hero"), dir: dir)
        let first = await store.refresh(includeWallpaper: false)
        api.response = .failure(URLError(.timedOut))
        let second = await store.refresh(includeWallpaper: true)
        #expect(second == first)
    }

    @Test func fetchesArtAgainOnlyWhenTheGameChanges() async {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let api = FakeAPI(); api.response = .success(activity(100))
        let cdn = FakeCDN(calls: api.calls)
        cdn.files = ["/steam/apps/100/library_hero.jpg": Data("one".utf8), "/steam/apps/200/library_hero.jpg": Data("two".utf8)]
        let store = makeStore(api, cdn, dir: dir)
        let heroes = { await api.calls.cdn.filter { $0.hasSuffix("library_hero.jpg") } }
        _ = await store.refresh(includeWallpaper: false)
        _ = await store.refresh(includeWallpaper: false)
        #expect(await heroes() == ["/steam/apps/100/library_hero.jpg"])
        api.response = .success(activity(200))
        let snap = await store.refresh(includeWallpaper: false)
        #expect(snap.hero == Data("two".utf8))
        #expect(await heroes() == ["/steam/apps/100/library_hero.jpg", "/steam/apps/200/library_hero.jpg"])
    }

    @Test func fetchesTheWallpaperWhenThereIsNoHero() async {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let api = FakeAPI(); api.response = .success(activity(100))   // no art anywhere
        let store = makeStore(api, FakeCDN(calls: api.calls), dir: dir)
        let snap = await store.refresh(includeWallpaper: true)
        #expect(snap.hero == nil)
        #expect(snap.wallpaper == Data("wall".utf8))
    }

    @Test func fetchesTheWallpaperWithoutSteamButOnlyWhenAsked() async {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let api = FakeAPI(); api.response = .success(.noSteam)
        let store = makeStore(api, FakeCDN(calls: api.calls), dir: dir)
        #expect(await store.refresh(includeWallpaper: false).wallpaper == nil)
        #expect(await store.refresh(includeWallpaper: true).wallpaper == Data("wall".utf8))
        #expect(await api.calls.wallpaper == 1)
    }

    @Test func clearsEverythingWhenActivityIsWithheld() async {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let api = FakeAPI(); api.response = .success(activity(100))
        let store = makeStore(api, hero("hero"), dir: dir)
        _ = await store.refresh(includeWallpaper: true)
        api.response = .success(.withheld)
        let snap = await store.refresh(includeWallpaper: true)
        #expect(snap.activity == .withheld)
        #expect(snap.hero == nil)
        #expect(snap.wallpaper == nil)
    }

    @Test func survivesARestartAndRemoval() async {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let api = FakeAPI(); api.response = .success(activity(100))
        let first = await makeStore(api, hero("hero"), dir: dir).refresh(includeWallpaper: false)
        let reopened = makeStore(FakeAPI(), FakeCDN(calls: api.calls), dir: dir)
        #expect(await reopened.snapshot() == first)
        await reopened.remove()
        let gone = await reopened.snapshot()
        #expect(gone.activity == nil)
        #expect(gone.hero == nil)
    }

    @Test func keepsHostsApart() async {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let api = FakeAPI(); api.response = .success(activity(100))
        _ = await makeStore(api, hero("hero"), dir: dir, host: "a").refresh(includeWallpaper: false)
        let other = makeStore(FakeAPI(), FakeCDN(calls: api.calls), dir: dir, host: "b")
        #expect(await other.snapshot().activity == nil)
    }
}

@Suite struct SteamStoreAPITests {
    @Test func readsAssetPathsAndRejectsAnythingElse() {
        let item = Data(#"{"response":{"store_items":[{"assets":{"library_hero":"../x.jpg","library_capsule_2x":"ab12/library_capsule_2x.jpg","library_capsule":"/etc/a.jpg","header":"header.jpg"}}]}}"#.utf8)
        #expect(steamAssetURLs(appId: 1, kind: .hero, storeItem: item).isEmpty)
        #expect(steamAssetURLs(appId: 1, kind: .capsule, storeItem: item).map(\.absoluteString) == [
            "https://shared.akamai.steamstatic.com/store_item_assets/steam/apps/1/ab12/library_capsule_2x.jpg",
            "https://shared.akamai.steamstatic.com/store_item_assets/steam/apps/1/header.jpg",
        ])
        // The empty answer Steam gives without a context
        #expect(steamAssetURLs(appId: 1, kind: .hero, storeItem: Data(#"{"response":{}}"#.utf8)).isEmpty)
    }

    @Test func asksWithAContext() {
        let query = URLComponents(url: steamStoreItemURL(appId: 570), resolvingAgainstBaseURL: false)?.queryItems?.first?.value ?? ""
        #expect(query.contains(#""appid":570"#))
        #expect(query.contains(#""country_code":"US""#))
    }
}
