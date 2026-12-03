import Foundation
import Testing
@testable import MoonlightKit

@Suite struct ActivityResponseTests {
    @Test func decodesTheFullObject() throws {
        let json = """
        {"version":1,"steamInstalled":true,"account":"76561198000000000","runningAppId":null,"runningName":null,
         "lastPlayed":{"appId":100,"name":"Control Resonant","at":1793500000},
         "recent":[{"appId":100,"name":"Control Resonant","at":1793500000}],"updatedAt":1793540000}
        """
        let r = try JSONDecoder().decode(ActivityResponse.self, from: Data(json.utf8))
        guard case .activity(let a) = r else { Issue.record("expected activity"); return }
        #expect(a.lastPlayed == Game(appId: 100, name: "Control Resonant", at: 1_793_500_000))
        #expect(a.runningAppId == nil)
        #expect(a.account == "76561198000000000")
    }

    @Test func decodesTheTwoShortShapes() throws {
        let withheld = try JSONDecoder().decode(ActivityResponse.self, from: Data(#"{"version":1,"sharing":false}"#.utf8))
        let noSteam = try JSONDecoder().decode(ActivityResponse.self, from: Data(#"{"version":1,"steamInstalled":false}"#.utf8))
        #expect(withheld == .withheld)
        #expect(noSteam == .noSteam)
    }

    @Test func decodesANullLastPlayedAndNullAccount() throws {
        let json = #"{"version":1,"steamInstalled":true,"account":null,"runningAppId":null,"runningName":null,"lastPlayed":null,"recent":[],"updatedAt":5}"#
        let r = try JSONDecoder().decode(ActivityResponse.self, from: Data(json.utf8))
        guard case .activity(let a) = r else { Issue.record("expected activity"); return }
        #expect(a.lastPlayed == nil)
        #expect(a.account == nil)
    }

    @Test func roundTripsEveryShape() throws {
        let shapes: [ActivityResponse] = [
            .withheld, .noSteam,
            .activity(SteamActivity(account: "1", runningAppId: 7, runningName: "X", lastPlayed: Game(appId: 7, name: "X", at: 9), recent: [Game(appId: 7, name: "X", at: 9)], updatedAt: 10)),
        ]
        for shape in shapes {
            let data = try JSONEncoder().encode(shape)
            #expect(try JSONDecoder().decode(ActivityResponse.self, from: data) == shape)
        }
    }

    @Test func rejectsABodyThatIsNotActivity() {
        #expect(throws: (any Error).self) {
            try JSONDecoder().decode(ActivityResponse.self, from: Data(#"{"hello":"world"}"#.utf8))
        }
    }
}

@Suite struct TextTests {
    let now = Date(timeIntervalSince1970: 1_793_540_000)

    @Test func capitalisesTheRelativeTime() {
        #expect(relativeWhen(now.addingTimeInterval(-86_400), now: now) == "Yesterday")
        #expect(relativeWhen(now.addingTimeInterval(-7_200), now: now) == "2 hours ago")
    }

    @Test func formatsTheCountdown() {
        #expect(clockText(seconds: 30) == "0:30")
        #expect(clockText(seconds: 125) == "2:05")
        #expect(clockText(seconds: -4) == "0:00")
    }
}

@Suite struct HostStateTests {
    @Test func mapsStatesToBadges() {
        #expect(HostCardState.offline.badge == .offline)
        #expect(HostCardState.waking.badge == .offline)
        #expect(HostCardState.online.badge == .online)
        #expect(HostCardState.connecting.badge == .online)
        #expect(HostCardState.inUse.badge == .inUse)
        #expect(HostCardState.joining.badge == .inUse)
        #expect(HostCardState.error(.other).badge == .error)
        #expect(HostCardState.pairing.badge == .notPaired)
        #expect(HostCardState.pairingFailed(.incorrectPIN).badge == .notPaired)
        #expect(Badge.inUse.hex == 0xBF5AF2)
    }

    @Test func choosesThePressAction() {
        #expect(HostCardState.offline.pressAction == .wakeThenStart)
        #expect(HostCardState.online.pressAction == .start)
        #expect(HostCardState.error(.connectionFailed).pressAction == .start)
        #expect(HostCardState.inUse.pressAction == .askWatchOrCancel)
        #expect(HostCardState.notPaired.pressAction == .startPairing)
        #expect(HostCardState.pairingFailed(.unknown).pressAction == .startPairing)
        #expect(HostCardState.waking.pressAction == PressAction.none)
        #expect(HostCardState.pairing.pressAction == PressAction.none)
    }

    @Test func buildsTheHoldMenu() {
        #expect(holdMenu(for: .online, runningAppName: nil) == [.openBigPicture, .openDesktop, .testNetwork, .removeComputer])
        #expect(holdMenu(for: .online, runningAppName: "Steam Big Picture") == [.openBigPicture, .openDesktop, .quit(appName: "Steam Big Picture"), .testNetwork, .removeComputer])
        #expect(holdMenu(for: .inUse, runningAppName: "Desktop").contains(.quit(appName: "Desktop")))
        #expect(!holdMenu(for: .offline, runningAppName: "x").contains(.quit(appName: "x")))
        #expect(holdMenu(for: .notPaired, runningAppName: nil) == [.testNetwork, .removeComputer])
    }

    @Test func classifiesLaunchFailuresByMessage() {
        #expect(classifyStreamFailure(kind: "launch", message: "Permission denied") == .notAllowed)
        #expect(classifyStreamFailure(kind: "launch", message: "Permission denied: this device isn't allowed to start apps.") == .notAllowed)
        #expect(classifyStreamFailure(kind: "launch", message: "Failed to initialize video capture/encoding. Check that a display is connected and turned on.") == .noDisplay)
        #expect(classifyStreamFailure(kind: "launch", message: "There's no running app on the PC to resume.") == .hostMessage("There's no running app on the PC to resume."))
        #expect(classifyStreamFailure(kind: "launch", message: "") == .connectionFailed)
    }

    @Test func showsWhatApolloExplainedInsteadOfAGenericLine() {
        let host = "The PC couldn't start its video encoder. Choose another encoder in Apollo and try again."
        #expect(classifyStreamFailure(kind: "launch", message: host) == .hostMessage(host))
        #expect(classifyRequestFailure(message: host) == .hostMessage(host))
    }

    @Test func keepsTheLocalLineForFailuresWithoutAHostSentence() {
        #expect(classifyStreamFailure(kind: "connect", message: "video setup failed with error -1") == .connectionFailed)
        #expect(classifyStreamFailure(kind: "launch", message: nil) == .connectionFailed)
        #expect(classifyStreamFailure(kind: "launch", message: "Host is unreachable") == .connectionFailed)
        #expect(classifyStreamFailure(kind: "dropped", message: "ignored") == .streamDropped)
        #expect(classifyRequestFailure(message: "", fallback: .other) == .other)
        #expect(classifyRequestFailure(message: "Request cancelled", fallback: .other) == .other)
    }

    @Test func collapsesAHostSentenceToOneShortLine() {
        #expect(shortHostMessage("  The PC\ncouldn’t   wake its display.  ") == "The PC couldn’t wake its display.")
        #expect(shortHostMessage(" \n ") == nil)
        // Client-side statuses and host jargon are not sentences, so the local line stays
        #expect(shortHostMessage("Host is unreachable") == nil)
        #expect(shortHostMessage("x") == nil)
        let long = String(repeating: "word ", count: 40) + "end."
        let clipped = shortHostMessage(long)!
        #expect(clipped.hasSuffix("…"))
        #expect(clipped.count <= 121)
    }

    @Test func classifiesPairingFailures() {
        #expect(classifyPairFailure("Incorrect PIN") == .incorrectPIN)
        #expect(classifyPairFailure("Pairing with this PC is already in progress") == .anotherPairing)
        #expect(classifyPairFailure("Pairing is turned off on this PC. Turn it on in Apollo and try again.") == .hostMessage("Pairing is turned off on this PC. Turn it on in Apollo and try again."))
        #expect(classifyPairFailure("") == .unknown)
    }
}

@Suite struct StatusLineTests {
    let now = Date(timeIntervalSince1970: 1_793_540_000)
    func game() -> SteamActivity {
        SteamActivity(runningAppId: 5, runningName: "Hogwarts Legacy", lastPlayed: Game(appId: 5, name: "Control Resonant", at: 1_793_540_000 - 86_400))
    }

    @Test func showsLastPlayedForAnOnlineOrOfflineHost() {
        for state in [HostCardState.online, .offline] {
            let line = statusLine(for: HostSnapshot(name: "PC", state: state, activity: .activity(game())), now: now)
            #expect(line == StatusLine(.clock, "Last played Control Resonant · Yesterday"))
        }
    }

    @Test func showsTheNoSteamLineOnlyWhenSteamIsMissing() {
        #expect(statusLine(for: HostSnapshot(name: "PC", state: .online, activity: .noSteam)) == StatusLine(.none, "No Steam library on this PC"))
        #expect(statusLine(for: HostSnapshot(name: "PC", state: .online, activity: .withheld)) == StatusLine(.none, ""))
        #expect(statusLine(for: HostSnapshot(name: "PC", state: .offline, activity: nil)) == StatusLine(.none, ""))
    }

    @Test func describesAHostInUse() {
        let full = HostSnapshot(name: "PC", state: .inUse, activity: .activity(game()), activeClient: "Louise’s MacBook", currentAppName: "Steam Big Picture")
        #expect(statusLine(for: full) == StatusLine(.controller, "Currently playing Hogwarts Legacy · Louise’s MacBook"))
        let noSteamGame = HostSnapshot(name: "PC", state: .inUse, activity: .noSteam, activeClient: "iPad", currentAppName: "Desktop")
        #expect(statusLine(for: noSteamGame) == StatusLine(.controller, "Currently playing Desktop · iPad"))
        let withheld = HostSnapshot(name: "PC", state: .inUse, activity: .withheld, activeClient: "", currentAppName: "Steam Big Picture")
        #expect(statusLine(for: withheld) == StatusLine(.controller, "Currently playing Steam Big Picture"))
        #expect(statusLine(for: HostSnapshot(name: "PC", state: .inUse)) == StatusLine(.controller, "In use by another device"))
    }

    @Test func describesProgressAndPairing() {
        #expect(statusLine(for: HostSnapshot(name: "Den", state: .waking)) == StatusLine(.spinner, "Waking Den…"))
        #expect(statusLine(for: HostSnapshot(name: "Den", state: .connecting)) == StatusLine(.spinner, "Starting Steam Big Picture…"))
        #expect(statusLine(for: HostSnapshot(name: "Den", state: .joining)) == StatusLine(.spinner, "Joining the stream…"))
        #expect(statusLine(for: HostSnapshot(name: "Den", state: .pairing, pinSecondsLeft: 65)) == StatusLine(.spinner, "Enter the PIN in Apollo on the PC · New PIN in 1:05"))
        #expect(statusLine(for: HostSnapshot(name: "Den", state: .notPaired)) == StatusLine(.lock, "Found on your network · Not paired with this Apple TV yet"))
        #expect(statusLine(for: HostSnapshot(name: "Den", state: .pairingFailed(.anotherPairing))) == StatusLine(.lockCross, "The PC is pairing with another device · Press OK to try again"))
        #expect(statusLine(for: HostSnapshot(name: "Den", state: .pairingFailed(.unknown))).text == "Pairing didn’t finish · Press OK to try again")
        // Apollo's own sentence is shown whole, without the local retry hint
        let pairing = "Pairing is turned off on this PC. Turn it on in Apollo and try again."
        #expect(statusLine(for: HostSnapshot(name: "Den", state: .pairingFailed(.hostMessage(pairing)))) == StatusLine(.lockCross, pairing))
    }

    @Test func describesEveryError() {
        #expect(statusLine(for: HostSnapshot(name: "PC", state: .error(.notAllowed))).text == "Apollo hasn’t allowed this Apple TV to start apps · Change it in Apollo on the PC")
        #expect(statusLine(for: HostSnapshot(name: "PC", state: .error(.noDisplay))).text == "The PC has no display to stream · Turn on a virtual display in Apollo")
        #expect(statusLine(for: HostSnapshot(name: "PC", state: .error(.wakeFailed))).icon == .warning)
        #expect(errorText(.other) == "Couldn’t reach this computer · Press OK to try again")
        let host = "Apollo couldn’t start its video encoder. Choose another encoder in Apollo and try again."
        #expect(statusLine(for: HostSnapshot(name: "PC", state: .error(.hostMessage(host)))) == StatusLine(.warning, host))
    }

    @Test func aNetworkTestResultReplacesTheLine() {
        let h = HostSnapshot(name: "PC", state: .online, activity: .activity(game()), networkTest: "Network test: ports open")
        #expect(statusLine(for: h) == StatusLine(.none, "Network test: ports open"))
    }

    @Test func addFlowLines() {
        #expect(StatusLine.notFound("10.0.0.42").text == "Couldn’t find a computer at 10.0.0.42 · Check the address and try again")
        #expect(StatusLine.lookingFor("10.0.0.42").text == "Looking for 10.0.0.42…")
    }
}

@Suite struct BackdropTests {
    let played = ActivityResponse.activity(SteamActivity(lastPlayed: Game(appId: 100, name: "X", at: 1)))

    @Test func triesHeroThenCapsuleThenWallpaperThenColour() {
        let s = backdropSources(paired: true, activity: played)
        #expect(s.first == .apollo(appId: 100, kind: .hero))
        #expect(s[1] == .steamCDN(URL(string: "https://cdn.cloudflare.steamstatic.com/steam/apps/100/library_hero.jpg")!))
        #expect(s.contains(.apollo(appId: 100, kind: .capsule)))
        #expect(Array(s.suffix(2)) == [.wallpaper, .colourAndSymbol])
    }

    @Test func usesTheWallpaperWithoutAGame() {
        #expect(backdropSources(paired: true, activity: .noSteam) == [.wallpaper, .colourAndSymbol])
        #expect(backdropSources(paired: true, activity: nil) == [.wallpaper, .colourAndSymbol])
        #expect(backdropSources(paired: true, activity: .activity(SteamActivity())) == [.wallpaper, .colourAndSymbol])
    }

    @Test func withheldAndUnpairedHostsGetNoWallpaper() {
        #expect(backdropSources(paired: true, activity: .withheld) == [.colourAndSymbol])
        #expect(backdropSources(paired: false, activity: played) == [.bundledGeneric])
    }

    @Test func buildsCDNAddresses() {
        #expect(steamCDNURLs(appId: 7, kind: .logo).map(\.absoluteString) == ["https://cdn.cloudflare.steamstatic.com/steam/apps/7/logo.png"])
        #expect(steamCDNURLs(appId: 7, kind: .capsule).count == 3)
    }
}

@Suite struct NetworkTests {
    @Test func buildsHostAddresses() {
        #expect(URLSessionHostAPI.baseURL(host: "10.0.0.5", port: 47984)?.absoluteString == "https://10.0.0.5:47984")
        #expect(URLSessionHostAPI.baseURL(host: "fe80::1", port: 47984)?.absoluteString == "https://[fe80::1]:47984")
        #expect(URLSessionHostAPI.baseURL(host: "[fe80::1]", port: 47984)?.absoluteString == "https://[fe80::1]:47984")
    }
}

@Suite struct AppListTests {
    private func app(_ title: String, uuid: String, lastPlayed: Int? = nil) -> String {
        "<App><IsHdrSupported>1</IsHdrSupported><AppTitle>\(title)</AppTitle><UUID>\(uuid)</UUID><ID>1</ID>"
            + (lastPlayed.map { "<LastPlayed>\($0)</LastPlayed>" } ?? "") + "</App>"
    }

    private func list(_ apps: [String], status: Int = 200) -> Data {
        Data("<?xml version=\"1.0\" encoding=\"utf-8\"?><root status_code=\"\(status)\">\(apps.joined())</root>".utf8)
    }

    @Test func readsTheSteamAppIdFromASyncedUUID() {
        #expect(steamAppId(fromUUID: "53544541-4d00-5000-8000-0000000004d2") == 1234)
        #expect(steamAppId(fromUUID: "53544541-4D00-5000-8000-0000000004D2") == 1234)
        #expect(steamAppId(fromUUID: "0f1e2d3c-4b5a-6978-8796-a5b4c3d2e1f0") == nil)
    }

    @Test func picksTheNewestSteamGameAndSkipsOtherApps() throws {
        let xml = list([
            app("Desktop", uuid: "0f1e2d3c-4b5a-6978-8796-a5b4c3d2e1f0", lastPlayed: 1_800_000_000),
            app("Older", uuid: "53544541-4d00-5000-8000-000000000064", lastPlayed: 1_700_000_000),
            app("Never played", uuid: "53544541-4d00-5000-8000-0000000000c8"),
            app("Newest", uuid: "53544541-4d00-5000-8000-00000000012c", lastPlayed: 1_700_000_500),
        ])
        let a = try SteamActivity.fromAppList(xml, now: Date(timeIntervalSince1970: 5))
        #expect(a.lastPlayed == Game(appId: 300, name: "Newest", at: 1_700_000_500, hostAppId: "1"))
        #expect(a.recent.map(\.appId) == [300, 100])
        #expect(a.updatedAt == 5)
    }

    @Test func keepsAtMostFive() throws {
        let apps = (1...7).map { app("G\($0)", uuid: String(format: "53544541-4d00-5000-8000-%012x", $0), lastPlayed: 1000 + $0) }
        #expect(try SteamActivity.fromAppList(list(apps)).recent.map(\.appId) == [7, 6, 5, 4, 3])
    }

    @Test func readsTheRunningGameVibepolloListsForAnotherClient() throws {
        let a = try SteamActivity.fromAppList(list([
            app("     Control Resonant", uuid: "9a1c5a25-58fe-40e0-b9aa-7d3f00000007"),
            app("  Resume", uuid: "9a1c5a25-58fe-40e0-b9aa-7d3f00000001"),
            app(" Terminate", uuid: "9a1c5a25-58fe-40e0-b9aa-7d3f00000004"),
        ]))
        #expect(a.runningName == "Control Resonant")
        #expect(try SteamActivity.fromAppList(list([app("Desktop", uuid: "0f1e2d3c-4b5a-6978-8796-a5b4c3d2e1f0")])).runningName == nil)
    }

    @Test func aHostWithoutLastPlayedHasNoRecentGames() throws {
        let a = try SteamActivity.fromAppList(list([app("Game", uuid: "53544541-4d00-5000-8000-000000000064")]))
        #expect(a.lastPlayed == nil)
        #expect(a.recent.isEmpty)
    }

    @Test func throwsOnAnErrorOrUnreadableDocument() {
        #expect(throws: AppListError.status(401)) { try SteamActivity.fromAppList(list([], status: 401)) }
        #expect(throws: AppListError.unreadable) { try SteamActivity.fromAppList(Data("not xml".utf8)) }
    }
}
