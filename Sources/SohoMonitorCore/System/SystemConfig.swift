import Yams

/// `system:` section: options of the system cards. Optional, as is every key.
public struct SystemConfig: Sendable, Equatable {
    public var network: NetworkConfig

    public init(network: NetworkConfig = NetworkConfig()) {
        self.network = network
    }
}

/// `system.network:` options of the network card.
public struct NetworkConfig: Sendable, Equatable {
    public var rateUnit: NetworkRateUnit

    public init(rateUnit: NetworkRateUnit = .bytes) {
        self.rateUnit = rateUnit
    }
}

extension Reader {
    mutating func readSystem(_ node: Node) -> SystemConfig {
        var config = SystemConfig()
        guard case .mapping(let mapping) = node else {
            error(node, "system", "expected a mapping (network)")
            return config
        }
        if let network = entries(mapping, at: "system", known: ["network"])["network"] {
            config.network = readNetwork(network)
        }
        return config
    }

    private mutating func readNetwork(_ node: Node) -> NetworkConfig {
        var config = NetworkConfig()
        guard case .mapping(let mapping) = node else {
            error(node, "system.network", "expected a mapping (rate_unit)")
            return config
        }
        if let node = entries(mapping, at: "system.network", known: ["rate_unit"])["rate_unit"] {
            if let unit = nonEmptyString(node).flatMap(NetworkRateUnit.init(rawValue:)) {
                config.rateUnit = unit
            } else {
                let names = NetworkRateUnit.allCases.map(\.rawValue).joined(separator: ", ")
                error(node, "system.network.rate_unit", "must be one of: \(names)")
            }
        }
        return config
    }
}
