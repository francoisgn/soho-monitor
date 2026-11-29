import Foundation

/// A system command or its output could not be used.
public enum ProbeError: Error, Sendable, Equatable, CustomStringConvertible {
    case commandFailed(String)
    case unreadable(String)

    public var description: String {
        switch self {
        case .commandFailed(let message), .unreadable(let message): message
        }
    }
}

/// Output of a finished command.
public struct CommandOutput: Sendable {
    public var stdout: Data
    public var stderr: Data
    public var status: Int32

    public init(stdout: Data, stderr: Data, status: Int32) {
        self.stdout = stdout
        self.stderr = stderr
        self.status = status
    }
}

/// Runs a command to completion. Injected so that tests play back canned outputs and never touch the disk.
public protocol CommandRunning: Sendable {
    func run(_ executable: String, _ arguments: [String]) async throws -> CommandOutput
}

/// Runs a command with exactly the given environment (the app's own is not inherited).
public protocol EnvironmentCommandRunning: Sendable {
    func run(_ executable: String, _ arguments: [String], environment: [String: String]) async throws
        -> CommandOutput
}

/// Parsers of `diskutil` and `simctl` outputs.
public enum SystemProbeParser {
    /// `diskutil info -plist /`: volume name, APFS container size and free space, container reference.
    public static func volume(fromInfoPlist data: Data) throws(ProbeError) -> VolumeInfo {
        guard let dict = plistDictionary(data),
            let total = int64(dict["APFSContainerSize"]), let free = int64(dict["APFSContainerFree"]),
            let reference = dict["APFSContainerReference"] as? String
        else {
            throw .unreadable("diskutil info: no APFS container figures for /")
        }
        let name = (dict["VolumeName"] as? String) ?? "Startup disk"
        return VolumeInfo(name: name, total: total, free: free, containerReference: reference)
    }

    /// `diskutil apfs list -plist <container>`: bytes used by every volume of the container except the Data one
    /// (System, Preboot, Recovery, VM, Update): what System Settings calls macOS.
    public static func macOSBytes(fromApfsListPlist data: Data) throws(ProbeError) -> Int64 {
        guard let dict = plistDictionary(data), let containers = dict["Containers"] as? [[String: Any]],
            let volumes = containers.first?["Volumes"] as? [[String: Any]]
        else {
            throw .unreadable("diskutil apfs list: no container volumes")
        }
        return volumes.reduce(Int64(0)) { sum, volume in
            let roles = volume["Roles"] as? [String] ?? []
            return roles.contains("Data") ? sum : sum + (int64(volume["CapacityInUse"]) ?? 0)
        }
    }

    /// `xcrun simctl runtime list -j`: a JSON object of runtimes, each with its `sizeBytes`.
    public static func runtimeBytes(fromSimctlJSON data: Data) throws(ProbeError) -> Int64 {
        guard let object = try? JSONSerialization.jsonObject(with: data), let runtimes = object as? [String: Any]
        else {
            throw .unreadable("simctl runtime list: unexpected output")
        }
        return runtimes.values.reduce(Int64(0)) { sum, runtime in
            sum + (int64((runtime as? [String: Any])?["sizeBytes"]) ?? 0)
        }
    }

    private static func plistDictionary(_ data: Data) -> [String: Any]? {
        (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
    }

    private static func int64(_ value: Any?) -> Int64? {
        switch value {
        case let n as NSNumber: n.int64Value
        case let i as Int: Int64(i)
        default: nil
        }
    }
}
