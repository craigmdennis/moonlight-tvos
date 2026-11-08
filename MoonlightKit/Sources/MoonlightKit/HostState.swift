import Foundation

/// Why a pairing attempt failed, as far as Apollo reports it.
public enum PairFailure: Equatable, Sendable {
    case incorrectPIN
    case anotherPairing
    case unknown
}

/// Why a start attempt failed.
public enum HostError: Equatable, Sendable {
    case wakeFailed
    case connectionFailed
    case streamDropped
    case notAllowed
    case noDisplay
    case other
}

/// Every state a host tile can be in. Taking over a stream and sleeping are cut from version 1.
public enum HostCardState: Equatable, Sendable {
    case offline
    case waking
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
        case .online, .connecting: .online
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
        case .waking, .connecting, .joining, .pairing: true
        default: false
        }
    }

    var pressAction: PressAction {
        switch self {
        case .offline: .wakeThenStart
        case .online, .error: .start
        case .inUse: .askWatchOrCancel
        case .notPaired, .pairingFailed: .startPairing
        case .waking, .connecting, .joining, .pairing: .none
        }
    }
}

public enum HoldMenuItem: Hashable, Sendable {
    case openBigPicture
    case openDesktop
    case quit(appName: String)
    case testNetwork
    case removeComputer
}

/// Items of the hold menu. Holding the Add tile opens nothing.
public func holdMenu(for state: HostCardState, runningAppName: String?) -> [HoldMenuItem] {
    guard state.isPaired else { return [.testNetwork, .removeComputer] }
    var items: [HoldMenuItem] = [.openBigPicture, .openDesktop]
    if let name = runningAppName, state == .online || state == .inUse {
        items.append(.quit(appName: name))
    }
    return items + [.testNetwork, .removeComputer]
}

/// Maps a `launch` or `resume` failure to a row of the error table. 403 also means "Encryption is
/// mandatory", so the message decides, not the code alone.
public func classifyLaunchFailure(statusCode: Int, message: String) -> HostError {
    if statusCode == 403, message == "Permission denied" { return .notAllowed }
    if statusCode == 503, message.hasPrefix("Failed to initialize video capture/encoding") { return .noDisplay }
    return .other
}

/// A saved computer, as far as spotting a changed host ID needs it.
public struct SavedHost: Equatable, Sendable {
    public var id: String
    public var name: String
    /// The LAN address it was last seen at, such as `10.0.0.25:47989`.
    public var localAddress: String?
    /// `00:00:00:00:00:00` or `nil` when the host does not report one.
    public var mac: String?
    public var online: Bool
    public var paired: Bool
    /// The address it is answering at right now. `nil` while it is not online.
    public var activeAddress: String?

    public init(id: String, name: String, localAddress: String?, mac: String? = nil, online: Bool, paired: Bool,
                activeAddress: String?) {
        self.id = id
        self.name = name
        self.localAddress = localAddress
        self.mac = mac
        self.online = online
        self.paired = paired
        self.activeAddress = activeAddress
    }
}

private func knownMAC(_ mac: String?) -> String? {
    guard let mac = mac?.lowercased(), !mac.isEmpty, mac != "00:00:00:00:00:00" else { return nil }
    return mac
}

/// Two records for one PC under different host IDs, as after the host software is reinstalled: the same LAN address,
/// and the same MAC address, or the same name when either MAC is unknown.
public func sameMachine(_ a: SavedHost, _ b: SavedHost) -> Bool {
    guard a.id != b.id, let address = a.localAddress, !address.isEmpty, address == b.localAddress else { return false }
    if let macA = knownMAC(a.mac), let macB = knownMAC(b.mac) { return macA == macB }
    return a.name == b.name
}

/// Records to leave off the home screen so each PC shows once. Of the records for one PC, the one shown is the one
/// online, then the paired one, so pairing from that tile pairs the host ID the PC answers to.
public func hiddenDuplicates(_ hosts: [SavedHost]) -> Set<String> {
    func rank(_ h: SavedHost) -> (Int, Int, String) { (h.online ? 1 : 0, h.paired ? 1 : 0, h.id) }
    return Set(hosts.filter { host in
        hosts.contains { other in sameMachine(host, other) && rank(other) > rank(host) }
    }.map(\.id))
}
