import Foundation

/// Why a pairing attempt failed, as far as Apollo reports it.
public enum PairFailure: Equatable, Sendable {
    case incorrectPIN
    case anotherPairing
    /// The host's own sentence, shown as sent.
    case hostMessage(String)
    case unknown
}

/// Why a start attempt failed.
public enum HostError: Equatable, Sendable {
    case wakeFailed
    case connectionFailed
    case streamDropped
    case notAllowed
    case noDisplay
    /// The host's own sentence, shown as sent.
    case hostMessage(String)
    case other
}

/// Every state a host tile can be in. Taking over a stream and sleeping are cut from version 1.
public enum HostCardState: Equatable, Sendable {
    case offline
    case waking
    /// Asked to sleep; waiting to see whether the host goes offline.
    case sleeping
    case online
    case connecting
    case inUse
    /// Joining a stream another device is running ("Watch Alongside").
    case joining
    case notPaired
    case pairing
    case pairingFailed(PairFailure)
    case error(HostError)
}

public enum Badge: String, Equatable, Sendable {
    case online = "Online"
    case offline = "Offline"
    case inUse = "In Use"
    case error = "Error"
    case notPaired = "Not Paired"

    /// Colours from the brief, as hex.
    public var hex: UInt32 {
        switch self {
        case .online: 0x30D158
        case .offline: 0x8E8E93
        case .inUse: 0xBF5AF2
        case .error: 0xFF9F0A
        case .notPaired: 0xFFFFFF
        }
    }
}

public enum PressAction: Equatable, Sendable {
    /// Wake-on-LAN, then start Steam Big Picture.
    case wakeThenStart
    /// Start Steam Big Picture, or resume whatever runs.
    case start
    /// Ask: Watch Alongside or Cancel.
    case askWatchOrCancel
    case startPairing
    /// Nothing to do while something is in progress.
    case none
}

public extension HostCardState {
    var badge: Badge {
        switch self {
        case .offline, .waking: .offline
        case .online, .connecting, .sleeping: .online
        case .inUse, .joining: .inUse
        case .error: .error
        case .notPaired, .pairing, .pairingFailed: .notPaired
        }
    }

    var isPaired: Bool {
        switch self {
        case .notPaired, .pairing, .pairingFailed: false
        default: true
        }
    }

    /// True while a spinner replaces the badge.
    var isBusy: Bool {
        switch self {
        case .waking, .sleeping, .connecting, .joining, .pairing: true
        default: false
        }
    }

    var pressAction: PressAction {
        switch self {
        case .offline: .wakeThenStart
        case .online, .error: .start
        case .inUse: .askWatchOrCancel
        case .notPaired, .pairingFailed: .startPairing
        case .waking, .sleeping, .connecting, .joining, .pairing: .none
        }
    }
}

public enum HoldMenuItem: Hashable, Sendable {
    case openBigPicture
    case openDesktop
    /// Quits whatever is retained for Resume, then suspends the PC.
    case sleep
    case quit(appName: String)
    case testNetwork
    case removeComputer
}

/// What the host's paired `/serverinfo` says about native sleep. Busy is not part of this:
/// availability is learned from the capabilities request and can change between actions.
public enum SleepCapability: Equatable, Sendable {
    /// The host has not been asked yet this session.
    case unknown
    /// The host supports native sleep and allows this Apple TV to use it.
    case available
    /// The host has no native sleep, or reports it as unavailable hardware.
    case unsupported
    /// The host supports sleep but the grant is off for this paired client.
    case notAllowed
}

extension HoldMenuItem {
    public var title: String {
        switch self {
        case .openBigPicture: "Open Steam Big Picture"
        case .openDesktop: "Open Desktop"
        // The host refuses sleep while an app is retained for Resume, so the action quits first.
        case .sleep: "Quit and Sleep"
        case .quit(let app): "Quit \(app)"
        case .testNetwork: "Test Network"
        case .removeComputer: "Remove Computer"
        }
    }

    public var symbol: String {
        switch self {
        case .openBigPicture: "gamecontroller"
        case .openDesktop: "display"
        case .sleep: "moon.zzz.fill"
        case .quit: "xmark.circle"
        case .testNetwork: "wifi"
        case .removeComputer: "trash"
        }
    }
}

/// Items of the hold menu. Holding the Add tile opens nothing.
public func holdMenu(for state: HostCardState, runningAppName: String?) -> [HoldMenuItem] {
    guard state.isPaired else { return [.testNetwork, .removeComputer] }
    var items: [HoldMenuItem] = [.openBigPicture, .openDesktop]
    if let name = runningAppName, state == .online || state == .inUse {
        items.append(.quit(appName: name))
    }
    // Kept in the menu for every paired host so the order never changes under the remote,
    // and disabled while the host cannot answer.
    return items + [.sleep, .testNetwork, .removeComputer]
}

/// Whether a hold menu item can be chosen. A disabled item stays visible but is skipped
/// when moving through the menu.
public func isEnabled(_ item: HoldMenuItem, in state: HostCardState,
                      sleep: SleepCapability = .unknown) -> Bool {
    switch item {
    case .sleep:
        // The host must answer, and its paired /serverinfo must offer sleep to this client.
        // Busy is not checked here: it is only known once the capabilities request answers.
        state == .online && (sleep == .available || sleep == .unknown)
    default: true
    }
}

/// The stream screen knows which stage failed but not the status code. `connect` carries the
/// client's own stage and error text, which names internals, so that keeps the local copy.
public func classifyStreamFailure(kind: String, message: String?) -> HostError {
    if kind == "dropped" { return .streamDropped }
    guard kind == "launch" else { return .connectionFailed }

    let message = message ?? ""
    if message.hasPrefix("Permission denied") { return .notAllowed }
    if message.hasPrefix("Failed to initialize video capture/encoding") { return .noDisplay }
    if let sentence = shortHostMessage(message) { return .hostMessage(sentence) }
    return .connectionFailed
}

/// A failure outside the stream screen, such as `/applist` or `/quit`, that Apollo explained.
public func classifyRequestFailure(message: String, fallback: HostError = .other) -> HostError {
    if message.hasPrefix("Permission denied") { return .notAllowed }
    if let sentence = shortHostMessage(message) { return .hostMessage(sentence) }
    return fallback
}

/// Pairing failures arrive as the host's status message. The two the client recognises keep
/// their own wording; everything else is shown as Apollo sent it.
public func classifyPairFailure(_ message: String) -> PairFailure {
    if message == "Incorrect PIN" { return .incorrectPIN }
    if message.contains("already in progress") { return .anotherPairing }
    if let sentence = shortHostMessage(message) { return .hostMessage(sentence) }
    return .unknown
}

/// Host failures are rendered on one line of a 31 pt status row, so collapse them to a single
/// short sentence and clip anything longer rather than let the row truncate mid-word.
/// Anything that is not a sentence (a token, or a client-side status such as
/// "Host is unreachable") is rejected, so the caller can show its own line instead.
public func shortHostMessage(_ message: String) -> String? {
    var collapsed = message
        .split(whereSeparator: { $0.isWhitespace || $0.isNewline })
        .joined(separator: " ")
        .trimmingCharacters(in: .whitespacesAndNewlines)
    guard collapsed.count >= 8,
          let last = collapsed.last,
          ".!?…".contains(last) else { return nil }

    let limit = 120
    guard collapsed.count > limit else { return collapsed }
    let clipped = collapsed.prefix(limit)
    if let space = clipped.lastIndex(of: " ") {
        collapsed = String(clipped[..<space])
    } else {
        collapsed = String(clipped)
    }
    return collapsed + "…"
}
