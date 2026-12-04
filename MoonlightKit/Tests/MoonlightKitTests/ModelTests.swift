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
        #expect(holdMenu(for: .online, runningAppName: nil) == [.openBigPicture, .openDesktop, .quit(appName: nil), .sleep, .testNetwork, .removeComputer])
        #expect(holdMenu(for: .online, runningAppName: "Steam Big Picture") == [.openBigPicture, .openDesktop, .quit(appName: "Steam Big Picture"), .sleep, .testNetwork, .removeComputer])
        #expect(holdMenu(for: .inUse, runningAppName: "Desktop").contains(.quit(appName: "Desktop")))
        #expect(HoldMenuItem.quit(appName: "Desktop").title == "Terminate Desktop")
        #expect(HoldMenuItem.quit(appName: nil).title == "Terminate Session")
        // Offered for every paired host, and choosable only while the host can answer
        #expect(isEnabled(.quit(appName: nil), in: .online))
        #expect(isEnabled(.quit(appName: nil), in: .inUse))
        #expect(isEnabled(.quit(appName: nil), in: .error(.other)))
        #expect(!isEnabled(.quit(appName: nil), in: .offline))
        #expect(!isEnabled(.quit(appName: nil), in: .sleeping))
        #expect(holdMenu(for: .notPaired, runningAppName: nil) == [.testNetwork, .removeComputer])
    }

    @Test func sleepIsOfferedButDisabledWhileTheHostCannotAnswer() {
        // An offline PC keeps the item, so the menu never reorders, but it cannot be chosen
        #expect(holdMenu(for: .offline, runningAppName: nil).contains(.sleep))
        #expect(!isEnabled(.sleep, in: .offline))
        #expect(!isEnabled(.sleep, in: .waking))
        #expect(!isEnabled(.sleep, in: .sleeping))
        #expect(!isEnabled(.sleep, in: .inUse))
        #expect(!isEnabled(.sleep, in: .error(.other)))
        #expect(isEnabled(.sleep, in: .online))

        // Everything else stays choosable
        for state in [HostCardState.offline, .inUse, .error(.other)] {
            #expect(isEnabled(.openBigPicture, in: state))
            #expect(isEnabled(.testNetwork, in: state))
        }
    }

    @Test func sleepIsDisabledWhenTheHostCannotOrMayNotSleep() {
        // The item keeps its place in the menu either way; only whether it can be chosen changes
        #expect(isEnabled(.sleep, in: .online, sleep: .available))
        // Not yet asked this session, so the capabilities request will decide
        #expect(isEnabled(.sleep, in: .online, sleep: .unknown))
        #expect(!isEnabled(.sleep, in: .online, sleep: .unsupported))
        #expect(!isEnabled(.sleep, in: .online, sleep: .notAllowed))
        // A busy host is still choosable: busy is only learned from the capabilities request
        #expect(isEnabled(.sleep, in: .online, sleep: .available))

        #expect(holdMenu(for: .online, runningAppName: nil).contains(.sleep))
        #expect(HoldMenuItem.sleep.title == "Quit and Sleep")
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

@Suite struct PowerActionTests {
    private func xml(_ body: String, status: Int = 200) -> Data {
        Data("""
        <?xml version="1.0" encoding="utf-8"?>
        <root status_code="\(status)" status_message="">\(body)</root>
        """.utf8)
    }

    private var token: String { String(repeating: "a", count: 64) }

    @Test func readsAnIdleHostThatAllowsSleep() throws {
        let capabilities = try #require(PowerActionCapabilities(xml: xml("""
        <PowerActionVersion>1</PowerActionVersion><SleepSupported>1</SleepSupported><SleepAllowed>1</SleepAllowed><SleepAvailable>1</SleepAvailable><SleepActiveSessionPolicy>idle-only</SleepActiveSessionPolicy><SleepToken>\(token)</SleepToken><SleepTokenLifetimeSeconds>30</SleepTokenLifetimeSeconds><SleepAccepted>0</SleepAccepted>
        """)))
        #expect(capabilities.version == 1)
        #expect(capabilities.isOffered)
        #expect(capabilities.canSleepNow)
        #expect(capabilities.token == token)
        #expect(capabilities.tokenLifetimeSeconds == 30)
        #expect(capabilities.activeSessionPolicy == "idle-only")
        #expect(!capabilities.accepted)
    }

    @Test func aBusyHostHasNothingToSpend() throws {
        // The flag-only answer is still a 200 and still version 1; the empty token is the busy signal
        let capabilities = try #require(PowerActionCapabilities(xml: xml("""
        <PowerActionVersion>1</PowerActionVersion><SleepSupported>1</SleepSupported><SleepAllowed>1</SleepAllowed><SleepAvailable>0</SleepAvailable><SleepActiveSessionPolicy>idle-only</SleepActiveSessionPolicy><SleepToken></SleepToken><SleepTokenLifetimeSeconds>30</SleepTokenLifetimeSeconds><SleepAccepted>0</SleepAccepted>
        """)))
        #expect(capabilities.version == 1)
        #expect(capabilities.isOffered)
        #expect(!capabilities.available)
        #expect(capabilities.token == nil)
        #expect(!capabilities.canSleepNow)
    }

    @Test func aHostThatCannotSleepStillReportsVersionOne() throws {
        let unsupported = try #require(PowerActionCapabilities(xml: xml(
            "<PowerActionVersion>1</PowerActionVersion><SleepSupported>0</SleepSupported><SleepAllowed>1</SleepAllowed>"
            + "<SleepAvailable>0</SleepAvailable><SleepToken></SleepToken><SleepAccepted>0</SleepAccepted>")))
        #expect(unsupported.version == 1)
        #expect(!unsupported.supported)
        #expect(!unsupported.isOffered)

        let notAllowed = try #require(PowerActionCapabilities(xml: xml(
            "<PowerActionVersion>1</PowerActionVersion><SleepSupported>1</SleepSupported><SleepAllowed>0</SleepAllowed>"
            + "<SleepAvailable>0</SleepAvailable><SleepToken></SleepToken><SleepAccepted>0</SleepAccepted>")))
        #expect(notAllowed.supported)
        #expect(!notAllowed.allowed)
        #expect(!notAllowed.isOffered)
    }

    @Test func readsAcceptanceFromTheSleepResponse() throws {
        let accepted = try #require(PowerActionCapabilities(xml: xml("""
        <PowerActionVersion>1</PowerActionVersion><SleepSupported>1</SleepSupported><SleepAllowed>1</SleepAllowed><SleepAvailable>1</SleepAvailable><SleepToken></SleepToken><SleepAccepted>1</SleepAccepted>
        """, status: 202)))
        #expect(accepted.accepted)

        // A 200 is not success for the sleep request, so the flag stays 0
        let notAccepted = try #require(PowerActionCapabilities(xml: xml(
            "<PowerActionVersion>1</PowerActionVersion><SleepAccepted>0</SleepAccepted>")))
        #expect(!notAccepted.accepted)
    }

    @Test func aHostWithoutTheExtensionIsNotParseable() {
        #expect(PowerActionCapabilities(xml: xml("<hostname>PC</hostname><uniqueid>abc</uniqueid>")) == nil)
        #expect(PowerActionCapabilities(xml: Data()) == nil)
    }

    @Test func mapsRefusalsByStatusCode() {
        #expect(classifySleepRefusal(statusCode: 401) == .identityLost)
        #expect(classifySleepRefusal(statusCode: 403) == .notAllowed)
        #expect(classifySleepRefusal(statusCode: 409) == .busy)
        #expect(classifySleepRefusal(statusCode: 501) == .unsupported)
        #expect(classifySleepRefusal(statusCode: 503) == .hostBusy)
        #expect(classifySleepRefusal(statusCode: 202) == .other)
        #expect(classifySleepRefusal(statusCode: 0) == .other)
        #expect(classifySleepRefusal(statusCode: -1009) == .other)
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
        #expect(statusLine(for: HostSnapshot(name: "Den", state: .sleeping)) == StatusLine(.spinner, "Sleeping…"))
        #expect(HostCardState.sleeping.isBusy)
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
        let h = HostSnapshot(name: "PC", state: .online, activity: .activity(game()), notice: "Network test: ports open")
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

@Suite struct SameMachineTests {
    private func host(_ id: String, _ name: String = "Craig's Gaming PC", local: String? = "10.0.0.25:47989",
                      mac: String? = "00:00:00:00:00:00", online: Bool = false, paired: Bool = true,
                      active: String? = nil) -> SavedHost {
        SavedHost(id: id, name: name, localAddress: local, mac: mac, online: online, paired: paired, activeAddress: active)
    }

    private let louise = SavedHost(id: "LOUISE", name: "Louise's Gaming PC", localAddress: "10.0.0.91:47989",
                                   online: false, paired: true, activeAddress: nil)

    @Test func treatsOneAddressAndNameAsOneMachineWhenTheMACIsUnknown() {
        #expect(sameMachine(host("OLD"), host("NEW")))
        #expect(!sameMachine(host("OLD"), host("NEW", "Louise's Gaming PC")))
        #expect(!sameMachine(host("OLD"), host("NEW", local: "10.0.0.26:47989")))
        #expect(!sameMachine(host("OLD", local: nil), host("NEW", local: nil)))
    }

    @Test func letsAKnownMACDecide() {
        #expect(sameMachine(host("OLD", mac: "AA:BB:CC:DD:EE:FF"), host("NEW", "Renamed PC", mac: "aa:bb:cc:dd:ee:ff")))
        #expect(!sameMachine(host("OLD", mac: "AA:BB:CC:DD:EE:FF"), host("NEW", mac: "11:22:33:44:55:66")))
    }

    @Test func showsTheRecordThePCAnswersTo() {
        // Before pairing: the old record is paired but offline, the new one is online but not paired
        let hosts = [host("OLD"), host("NEW", online: true, paired: false, active: "10.0.0.25:47989"), louise]
        #expect(hiddenDuplicates(hosts) == ["OLD"])
    }

    @Test func showsTheOnlineRecordEvenWhenBothArePaired() {
        #expect(hiddenDuplicates([host("OLD"), host("NEW", online: true, active: "10.0.0.25:47989")]) == ["OLD"])
    }

    @Test func showsThePairedRecordWhileThePCIsAsleep() {
        #expect(hiddenDuplicates([host("OLD"), host("NEW", paired: false), louise]) == ["NEW"])
    }

    @Test func keepsAnotherPCThatTookTheSameAddress() {
        let hosts = [host("OLD"), host("NEW", "Louise's Gaming PC", online: true, active: "10.0.0.25:47989")]
        #expect(hiddenDuplicates(hosts).isEmpty)
    }
}
