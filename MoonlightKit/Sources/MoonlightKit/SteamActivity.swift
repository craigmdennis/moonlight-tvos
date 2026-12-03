import Foundation

/// One Steam game as Apollo reports it. `at` is Unix seconds.
public struct Game: Codable, Equatable, Sendable {
    public let appId: Int
    public let name: String
    public let at: Int
    /// The host's own ID for the app, which `/appasset` takes for its box art.
    public let hostAppId: String?

    public init(appId: Int, name: String, at: Int, hostAppId: String? = nil) {
        self.appId = appId
        self.name = name
        self.at = at
        self.hostAppId = hostAppId
    }

    public var playedAt: Date { Date(timeIntervalSince1970: TimeInterval(at)) }
}

/// The full body of `GET /moonlight/steam`.
public struct SteamActivity: Codable, Equatable, Sendable {
    public var version: Int
    public var steamInstalled: Bool
    /// 64-bit Steam ID. Never shown in the interface.
    public var account: String?
    public var runningAppId: Int?
    public var runningName: String?
    public var lastPlayed: Game?
    public var recent: [Game]
    public var updatedAt: Int

    public init(
        version: Int = 1, steamInstalled: Bool = true, account: String? = nil,
        runningAppId: Int? = nil, runningName: String? = nil, lastPlayed: Game? = nil,
        recent: [Game] = [], updatedAt: Int = 0
    ) {
        self.version = version
        self.steamInstalled = steamInstalled
        self.account = account
        self.runningAppId = runningAppId
        self.runningName = runningName
        self.lastPlayed = lastPlayed
        self.recent = recent
        self.updatedAt = updatedAt
    }
}

/// Apollo answers with one of three shapes.
public enum ActivityResponse: Equatable, Sendable {
    /// The host switch or this client's permission withholds activity: `{"version":1,"sharing":false}`.
    case withheld
    /// Steam is not installed: `{"version":1,"steamInstalled":false}`.
    case noSteam
    case activity(SteamActivity)
}

extension ActivityResponse: Codable {
    private struct Probe: Decodable {
        var sharing: Bool?
        var steamInstalled: Bool?
    }

    public init(from decoder: Decoder) throws {
        let probe = try Probe(from: decoder)
        if probe.sharing == false {
            self = .withheld
        } else if probe.steamInstalled == false {
            self = .noSteam
        } else {
            self = .activity(try SteamActivity(from: decoder))
        }
    }

    public func encode(to encoder: Encoder) throws {
        switch self {
        case .withheld:
            var c = encoder.container(keyedBy: AnyKey.self)
            try c.encode(1, forKey: AnyKey("version"))
            try c.encode(false, forKey: AnyKey("sharing"))
        case .noSteam:
            var c = encoder.container(keyedBy: AnyKey.self)
            try c.encode(1, forKey: AnyKey("version"))
            try c.encode(false, forKey: AnyKey("steamInstalled"))
        case .activity(let a):
            try a.encode(to: encoder)
        }
    }
}

private struct AnyKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init(_ s: String) { stringValue = s }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

/// Vibepollo gives each synced Steam app a UUID that ends with the Steam app ID in hex.
private let steamUUIDPrefix = "53544541-4d00-5000-8000-"

/// The copy of the running game that Vibepollo puts first in the list for a client that does not own the
/// session, padded with leading spaces. `/serverinfo` reports no game to such a client.
private let runningGameUUID = "9a1c5a25-58fe-40e0-b9aa-7d3f00000007"

/// The Steam app ID in a synced Steam app's UUID, or `nil` for any other app.
public func steamAppId(fromUUID uuid: String) -> Int? {
    let uuid = uuid.lowercased()
    guard uuid.hasPrefix(steamUUIDPrefix) else { return nil }
    return Int(uuid.dropFirst(steamUUIDPrefix.count), radix: 16)
}

public enum AppListError: Error, Equatable {
    case unreadable
    case status(Int)
}

extension SteamActivity {
    /// Reads Vibepollo's `/applist`: synced Steam apps that carry a `LastPlayed` time, newest first, at most five,
    /// and the name of the game that is running, if Vibepollo lists one.
    /// Throws when the document is unreadable or its status is not 200, so the caller keeps its cache.
    public static func fromAppList(_ xml: Data, now: Date = Date()) throws -> SteamActivity {
        let reader = AppListReader()
        let parser = XMLParser(data: xml)
        parser.delegate = reader
        guard parser.parse(), let status = reader.status else { throw AppListError.unreadable }
        guard status == 200 else { throw AppListError.status(status) }
        let games = reader.apps.compactMap { app -> Game? in
            guard let id = steamAppId(fromUUID: app["UUID"] ?? ""), let at = Int(app["LastPlayed"] ?? "") else { return nil }
            return Game(appId: id, name: app["AppTitle"] ?? "", at: at, hostAppId: app["ID"])
        }
        let recent = Array(games.sorted { ($0.at, $1.appId) > ($1.at, $0.appId) }.prefix(5))
        let running = reader.apps.first { $0["UUID"]?.lowercased() == runningGameUUID }?["AppTitle"]?
            .trimmingCharacters(in: .whitespaces)
        return SteamActivity(runningName: running?.isEmpty == false ? running : nil, lastPlayed: recent.first,
                             recent: recent, updatedAt: Int(now.timeIntervalSince1970))
    }
}

/// Collects each `<App>`'s child elements as strings, and the root's `status_code`.
private final class AppListReader: NSObject, XMLParserDelegate {
    var status: Int?
    var apps: [[String: String]] = []
    private var app: [String: String]?
    private var text = ""

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        if name == "root" { status = attributes["status_code"].flatMap { Int($0) } }
        if name == "App" { app = [:] }
        text = ""
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if name == "App" {
            if let app { apps.append(app) }
            app = nil
        } else if app != nil {
            app?[name] = text
        }
    }
}
