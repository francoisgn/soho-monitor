import Dispatch
import Network
import Synchronization

/// Follows the primary network interface with `NWPathMonitor` (event driven, no polling, no permission asked). Kept
/// running for the whole life of the app: it costs nothing between two changes of the network.
///
/// The path is asked without virtual interfaces (`.other`: VPN tunnels) and loopback, so with a VPN up it still names
/// the physical interface that carries the tunnel.
public final class NetworkLinkMonitor: Sendable {
    private let latest = Mutex<NetworkLink?>(nil)
    private let monitor = NWPathMonitor(prohibitedInterfaceTypes: [.other, .loopback])

    public init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let link = NetworkLink(
                satisfied: path.status == .satisfied, interfaces: path.availableInterfaces.map(NetworkInterface.init))
            self?.latest.withLock { $0 = link }
        }
        monitor.start(queue: .global(qos: .utility))
    }

    deinit {
        monitor.cancel()
    }

    /// The latest link, nil until the first path arrives (a few milliseconds after the start).
    public var link: NetworkLink? { latest.withLock { $0 } }
}

extension NetworkInterface {
    init(_ interface: NWInterface) {
        let kind: Kind =
            switch interface.type {
            case .wifi: .wifi
            case .wiredEthernet: .ethernet
            case .cellular: .cellular
            case .other, .loopback: .other
            @unknown default: .other
            }
        self.init(kind: kind, name: interface.name)
    }
}
