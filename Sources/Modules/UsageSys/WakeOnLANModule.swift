import AppKit
import Foundation
import Darwin
import Combine
import Network

// MARK: - WoL Models

public enum WolReachabilityStatus: String, Sendable {
    case unknown
    case checking
    case waking
    case online
    case offline
}

public enum WolLocalNetworkStatus: String, Sendable {
    case unknown
    case checking
    case granted
    case denied
}

public struct WolTransmissionTarget: Equatable, Sendable {
    public let interfaceName: String?
    public let interfaceIndex: UInt32?
    public let sourceIP: String?
    public let destinationIP: String
    public let port: Int
    public let isBroadcast: Bool

    public init(
        interfaceName: String?,
        interfaceIndex: UInt32?,
        sourceIP: String?,
        destinationIP: String,
        port: Int,
        isBroadcast: Bool = true
    ) {
        self.interfaceName = interfaceName
        self.interfaceIndex = interfaceIndex
        self.sourceIP = sourceIP
        self.destinationIP = destinationIP
        self.port = port
        self.isBroadcast = isBroadcast
    }
}

public struct WolWakeSummary: Equatable, Sendable {
    public let interfaces: [String]
    public let destinations: [String]
    public let ports: [Int]
    public let repeatCount: Int
    public let formattedBanner: String

    public init(
        interfaces: [String],
        destinations: [String],
        ports: [Int],
        repeatCount: Int,
        formattedBanner: String
    ) {
        self.interfaces = interfaces
        self.destinations = destinations
        self.ports = ports
        self.repeatCount = repeatCount
        self.formattedBanner = formattedBanner
    }
}

public struct DiscoveredLANDevice: Identifiable, Equatable, Sendable {
    public var id: String { "\(ipAddress)|\(macAddress)" }
    public let hostname: String?
    public let ipAddress: String
    public let macAddress: String
    public let interfaceName: String
    public let broadcastIP: String

    public init(
        hostname: String?,
        ipAddress: String,
        macAddress: String,
        interfaceName: String,
        broadcastIP: String
    ) {
        self.hostname = hostname
        self.ipAddress = ipAddress
        self.macAddress = macAddress
        self.interfaceName = interfaceName
        self.broadcastIP = broadcastIP
    }

    public var displayName: String {
        if let hostname, !hostname.isEmpty, hostname != "?" {
            return hostname
        }
        return ipAddress
    }
}

public struct WolDevice: Identifiable, Codable, Equatable, Sendable {
    public let id: Int64
    public var name: String
    public var macAddress: String
    public var broadcastIP: String
    public var port: Int
    public var hostIP: String?
    public let createdTs: TimeInterval

    public init(
        id: Int64,
        name: String,
        macAddress: String,
        broadcastIP: String = "255.255.255.255",
        port: Int = 9,
        hostIP: String? = nil,
        createdTs: TimeInterval = Date().timeIntervalSince1970
    ) {
        self.id = id
        self.name = name
        self.macAddress = macAddress
        self.broadcastIP = broadcastIP
        self.port = port
        self.hostIP = hostIP
        self.createdTs = createdTs
    }
}

public struct LANBroadcastInterface: Equatable, Sendable {
    public let name: String
    public let interfaceIndex: UInt32
    public let address: String
    public let netmask: String
    public let broadcastAddress: String

    public init(
        name: String,
        interfaceIndex: UInt32,
        address: String,
        netmask: String,
        broadcastAddress: String
    ) {
        self.name = name
        self.interfaceIndex = interfaceIndex
        self.address = address
        self.netmask = netmask
        self.broadcastAddress = broadcastAddress
    }
}

// MARK: - WakeOnLANModule

/// Native Wake-on-LAN module replacing WakeyToo: SQLite persistence, physical-LAN `IP_BOUND_IF` 102-byte UDP
/// broadcast Magic Packet (bypassing Surge/Tailscale `utun*` tunnels), async reachability probe, hotkey, and MCP tools.
public final class WakeOnLANModule: ObservableObject, KKModule {
    public let id: String = KKModuleID.wol
    public let name: String = "局域网唤醒"
    public let icon: String = "power"

    @Published public private(set) var isRunning: Bool = false
    @Published public private(set) var devices: [WolDevice] = []
    @Published public private(set) var reachability: [Int64: WolReachabilityStatus] = [:]
    @Published public private(set) var wakeElapsedSeconds: [Int64: Int] = [:]
    @Published public private(set) var lastWakeMessage: String?
    @Published public private(set) var localNetworkBlocked: Bool = false
    @Published public private(set) var localNetworkStatus: WolLocalNetworkStatus = .unknown

    private let db: Database
    private var reachabilityTask: Task<Void, Never>?
    private let pollingLock = NSLock()
    private var wakePollingTasks: [Int64: (token: UUID, task: Task<Void, Never>)] = [:]
    private let permissionProbeLock = NSLock()
    private var activePermissionBrowser: NWBrowser?

    /// Common Windows / LAN TCP ports probed in parallel alongside ICMP ping so hosts with
    /// Windows Defender ICMP blocking still report online via TCP SYN/ACK or TCP RST (`ECONNREFUSED`).
    /// RDP (3389) is probed first to match Wake-Windows.command's readiness check.
    public static let tcpProbePorts: [Int] = [3389, 445, 135, 5985, 22, 80]

    private static let excludedInterfacePrefixes: [String] = [
        "lo", "utun", "awdl", "llw", "bridge", "gif", "stf", "ipsec", "ppp", "tun", "tap", "wg", "anpi", "vmnet", "vmenet"
    ]

    public init(database: Database = .shared) {
        self.db = database
        loadDevices()
    }

    deinit {
        reachabilityTask?.cancel()
        reachabilityTask = nil
        cancelAllWakePollingTasks()
        permissionProbeLock.withLock {
            activePermissionBrowser?.cancel()
            activePermissionBrowser = nil
        }
    }

    // MARK: - KKModule Lifecycle

    public func start() {
        loadDevices()
        publishOnMain {
            self.isRunning = true
        }
    }

    public func stop() {
        reachabilityTask?.cancel()
        reachabilityTask = nil
        cancelAllWakePollingTasks()
        permissionProbeLock.withLock {
            activePermissionBrowser?.cancel()
            activePermissionBrowser = nil
        }
        publishOnMain {
            self.isRunning = false
            self.wakeElapsedSeconds.removeAll()
        }
    }

    /// Immediately stops an active wake-polling loop for a specific device.
    public func cancelWake(for deviceId: Int64) {
        cancelWakePollingTask(for: deviceId)
        let devName = devices.first(where: { $0.id == deviceId })?.name
        publishOnMain {
            self.wakeElapsedSeconds.removeValue(forKey: deviceId)
            if self.reachability[deviceId] == .waking {
                self.reachability[deviceId] = .offline
            }
            if let devName {
                self.lastWakeMessage = "已停止等待「\(devName)」上线"
            } else {
                self.lastWakeMessage = "已停止唤醒轮询"
            }
        }
    }

    /// Stops all active wake-polling loops.
    public func cancelAllWakes() {
        cancelAllWakePollingTasks()
        publishOnMain {
            self.wakeElapsedSeconds.removeAll()
            for (id, status) in self.reachability where status == .waking {
                self.reachability[id] = .offline
            }
            self.lastWakeMessage = "已停止所有唤醒轮询"
        }
    }

    public var hasAnyWakingDevice: Bool {
        reachability.values.contains(.waking)
    }

    private func cancelWakePollingTask(for deviceId: Int64) {
        let existing: Task<Void, Never>? = pollingLock.withLock {
            wakePollingTasks.removeValue(forKey: deviceId)?.task
        }
        existing?.cancel()
    }

    private func cancelAllWakePollingTasks() {
        let all: [Task<Void, Never>] = pollingLock.withLock {
            let values = wakePollingTasks.values.map(\.task)
            wakePollingTasks.removeAll()
            return values
        }
        for task in all {
            task.cancel()
        }
    }

    private func hasActiveWakePollingTask(for deviceId: Int64) -> Bool {
        pollingLock.withLock {
            wakePollingTasks[deviceId] != nil
        }
    }

    private func storeWakePollingTask(_ task: Task<Void, Never>, token: UUID, for deviceId: Int64) {
        pollingLock.withLock {
            wakePollingTasks[deviceId] = (token: token, task: task)
        }
    }

    private func clearWakePollingTaskEntry(for deviceId: Int64, token: UUID) {
        pollingLock.withLock {
            if wakePollingTasks[deviceId]?.token == token {
                _ = wakePollingTasks.removeValue(forKey: deviceId)
            }
        }
    }

    public func clearLastWakeMessage() {
        publishOnMain {
            self.lastWakeMessage = nil
        }
    }

    // MARK: - Hotkeys & MCP

    public var hotkeyActions: [KKHotkeyAction] {
        [
            KKHotkeyAction(
                id: "wol.wake_default",
                title: "唤醒默认设备",
                defaultKeyCode: KKKeyCode.w,
                defaultModifiers: KKModifiers.control | KKModifiers.option,
                handler: { [weak self] in
                    self?.wakeDefaultDevice()
                }
            )
        ]
    }

    public var mcpTools: [KKMCPTool] {
        [
            KKMCPTool(
                name: "wol_list",
                description: "列出所有已保存的局域网唤醒（Wake-on-LAN）设备及其配置。",
                inputSchema: [
                    "type": "object",
                    "properties": [String: Any]()
                ],
                isWriteOperation: false,
                handler: { [weak self] _ in
                    guard let self else { throw KKError("WakeOnLANModule unavailable") }
                    let list = self.fetchDevicesFromDB()
                    let items: [[String: Any]] = list.map { dev in
                        var dict: [String: Any] = [
                            "id": dev.id,
                            "name": dev.name,
                            "mac_address": dev.macAddress,
                            "broadcast_ip": dev.broadcastIP,
                            "port": dev.port
                        ]
                        dict["host_ip"] = dev.hostIP ?? NSNull()
                        return dict
                    }
                    return [
                        "count": items.count,
                        "devices": items
                    ] as [String: Any]
                }
            ),
            KKMCPTool(
                name: "wol_wake",
                description: "向指定局域网设备发送 102 字节 Wake-on-LAN 魔术包（支持按设备名称或 MAC 地址匹配）。",
                inputSchema: [
                    "type": "object",
                    "properties": [
                        "target": [
                            "type": "string",
                            "description": "设备名称或 MAC 地址（例如 'MacMini' 或 'AA:BB:CC:DD:EE:FF'）"
                        ],
                        "broadcast_ip": [
                            "type": "string",
                            "description": "可选广播地址（仅当直接传未保存的 MAC 时使用，默认 255.255.255.255）"
                        ],
                        "port": [
                            "type": "integer",
                            "description": "可选 UDP 端口（默认 9）"
                        ]
                    ],
                    "required": ["target"]
                ],
                isWriteOperation: true,
                handler: { [weak self] args in
                    guard let self else { throw KKError("WakeOnLANModule unavailable") }
                    guard let target = (args["target"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                          !target.isEmpty else {
                        throw KKError("缺少必需参数 target（设备名称或 MAC 地址）", code: -32602)
                    }

                    // Match saved device first WITHOUT swallowing real UDP socket errors!
                    if let matched = self.findDevice(identifier: target) {
                        try self.wake(device: matched)
                        return [
                            "status": "sent",
                            "device_name": matched.name,
                            "mac_address": matched.macAddress,
                            "broadcast_ip": matched.broadcastIP,
                            "port": matched.port
                        ] as [String: Any]
                    }

                    // Only fall back to raw MAC parsing when `target` matches no saved device
                    let normalized = try Self.normalizeMACAddress(target)
                    let bip = (args["broadcast_ip"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                    let broadcast = (bip?.isEmpty == false) ? bip! : "255.255.255.255"
                    let port = (args["port"] as? Int) ?? (args["port"] as? Double).map(Int.init) ?? 9
                    try self.sendMagicPacket(macAddress: normalized, broadcastIP: broadcast, port: port)
                    return [
                        "status": "sent",
                        "mac_address": normalized,
                        "broadcast_ip": broadcast,
                        "port": port
                    ] as [String: Any]
                }
            ),
            KKMCPTool(
                name: "wol_add",
                description: "添加一台局域网唤醒设备到 kkTools 设备列表。",
                inputSchema: [
                    "type": "object",
                    "properties": [
                        "name": ["type": "string", "description": "设备名称"],
                        "mac_address": ["type": "string", "description": "MAC 地址（如 AA:BB:CC:DD:EE:FF）"],
                        "broadcast_ip": ["type": "string", "description": "广播地址，默认 255.255.255.255"],
                        "port": ["type": "integer", "description": "UDP 端口，默认 9"],
                        "host_ip": ["type": "string", "description": "可选局域网 IP，用于检测在线状态"]
                    ],
                    "required": ["name", "mac_address"]
                ],
                isWriteOperation: true,
                handler: { [weak self] args in
                    guard let self else { throw KKError("WakeOnLANModule unavailable") }
                    guard let name = (args["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty,
                          let mac = (args["mac_address"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !mac.isEmpty else {
                        throw KKError("缺少必需参数 name 或 mac_address", code: -32602)
                    }
                    let broadcast = ((args["broadcast_ip"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? "255.255.255.255"
                    let port = (args["port"] as? Int) ?? (args["port"] as? Double).map(Int.init) ?? 9
                    let hostIP = (args["host_ip"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                    let dev = try self.addDevice(
                        name: name,
                        macAddress: mac,
                        broadcastIP: broadcast,
                        port: port,
                        hostIP: (hostIP?.isEmpty == false) ? hostIP : nil
                    )
                    return [
                        "id": dev.id,
                        "name": dev.name,
                        "mac_address": dev.macAddress,
                        "broadcast_ip": dev.broadcastIP,
                        "port": dev.port,
                        "host_ip": dev.hostIP ?? NSNull()
                    ] as [String: Any]
                }
            )
        ]
    }

    // MARK: - Pure Testable Magic Packet, MAC & LAN Interface Utilities

    /// Parse a MAC address string (`AA:BB:CC:DD:EE:FF`, `AA-BB-CC-DD-EE-FF`, `AA BB CC DD EE FF`,
    /// Cisco `AABB.CCDD.EEFF`, macOS `arp -a` `0:1a:2b:3c:4:5f`, or bare 12-hex `AABBCCDDEEFF`) into 6 bytes.
    public static func parseMACAddress(_ mac: String) throws -> [UInt8] {
        var trimmed = mac.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasPrefix("0x") {
            trimmed = String(trimmed.dropFirst(2))
        }

        // Reject mixed separators (e.g. `AA:BB-CC:DD-EE:FF` or `AA:BB.CC.DD.EE.FF`)
        let hasColon = trimmed.contains(":")
        let hasDash = trimmed.contains("-")
        let hasDot = trimmed.contains(".")
        let hasSpace = trimmed.contains(where: { $0.isWhitespace })
        let separatorKindCount = [hasColon, hasDash, hasDot, hasSpace].filter { $0 }.count
        guard separatorKindCount <= 1 else {
            throw KKError("MAC 地址格式无效：不能混用不同分隔符")
        }

        // Handle 6-octet delimited formats (colon, dash, or whitespace — including macOS `arp -a` 1-nibble octets like `0:1a:2b:3c:4:5f`)
        if hasColon || hasDash || hasSpace {
            let parts: [Substring]
            if hasColon {
                parts = trimmed.split(separator: ":", omittingEmptySubsequences: false)
            } else if hasDash {
                parts = trimmed.split(separator: "-", omittingEmptySubsequences: false)
            } else {
                parts = trimmed.split(whereSeparator: { $0.isWhitespace })
            }
            guard parts.count == 6 else {
                throw KKError("MAC 地址格式无效：应为 6 组十六进制字节（如 AA:BB:CC:DD:EE:FF 或 AABBCCDDEEFF）")
            }
            var bytes: [UInt8] = []
            bytes.reserveCapacity(6)
            for part in parts {
                guard !part.isEmpty && part.count <= 2 else {
                    throw KKError("MAC 地址字节段长度无效：\(part)")
                }
                let hex = part.count == 1 ? "0\(part.uppercased())" : part.uppercased()
                guard let byte = UInt8(hex, radix: 16) else {
                    throw KKError("MAC 地址包含非法十六进制字符：\(part)")
                }
                bytes.append(byte)
            }
            return bytes
        }

        // Handle Cisco dot-grouped (`AABB.CCDD.EEFF`) and bare 12-hex (`AABBCCDDEEFF`) formats
        let cleaned: String
        if hasDot {
            let groups = trimmed.split(separator: ".", omittingEmptySubsequences: false)
            guard groups.count == 3, groups.allSatisfy({ $0.count == 4 }) else {
                throw KKError("MAC 地址格式无效：Cisco 点分格式应为 AABB.CCDD.EEFF")
            }
            cleaned = groups.joined().uppercased()
        } else {
            cleaned = trimmed.uppercased()
        }

        guard cleaned.count == 12 else {
            throw KKError("MAC 地址格式无效：应为 6 组十六进制字节（如 AA:BB:CC:DD:EE:FF 或 AABBCCDDEEFF）")
        }

        var bytes: [UInt8] = []
        bytes.reserveCapacity(6)
        var idx = cleaned.startIndex
        for _ in 0..<6 {
            let next = cleaned.index(idx, offsetBy: 2)
            let hex = String(cleaned[idx..<next])
            guard let byte = UInt8(hex, radix: 16) else {
                throw KKError("MAC 地址包含非法十六进制字符：\(hex)")
            }
            bytes.append(byte)
            idx = next
        }
        return bytes
    }

    /// Normalize a MAC address to canonical uppercase `AA:BB:CC:DD:EE:FF`.
    public static func normalizeMACAddress(_ mac: String) throws -> String {
        let bytes = try parseMACAddress(mac)
        return bytes.map { String(format: "%02X", $0) }.joined(separator: ":")
    }

    /// Construct the standard 102-byte Wake-on-LAN Magic Packet: 6 bytes of `0xFF` followed by 16x MAC bytes.
    public static func buildMagicPacket(macAddress: String) throws -> Data {
        let macBytes = try parseMACAddress(macAddress)
        var packet = Data(capacity: 102)
        packet.append(contentsOf: [UInt8](repeating: 0xFF, count: 6))
        for _ in 0..<16 {
            packet.append(contentsOf: macBytes)
        }
        return packet
    }

    /// Returns true if the interface name and `ifa_flags` represent an active physical IPv4 broadcast LAN interface
    /// (excluding `lo*`, VPN/Surge/Tailscale `utun*`, AirDrop `awdl*`/`llw*`, and `bridge*`).
    public static func isEligibleLANInterface(name: String, flags: Int32) -> Bool {
        guard !name.isEmpty else { return false }
        guard (flags & IFF_UP) != 0,
              (flags & IFF_BROADCAST) != 0,
              (flags & IFF_LOOPBACK) == 0,
              (flags & IFF_POINTOPOINT) == 0 else {
            return false
        }
        let lower = name.lowercased()
        for prefix in excludedInterfacePrefixes {
            if lower.hasPrefix(prefix) {
                return false
            }
        }
        return true
    }

    /// Enumerate all active physical IPv4 broadcast interfaces (`en0`, `en1`, ...) via `getifaddrs`.
    public static func activeLANBroadcastInterfaces() -> [LANBroadcastInterface] {
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let firstAddr = ifaddrPtr else {
            return []
        }
        defer { freeifaddrs(ifaddrPtr) }

        var results: [LANBroadcastInterface] = []
        var seen: Set<String> = []

        var cursor: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = cursor {
            let iface = current.pointee
            cursor = iface.ifa_next

            guard let addrPtr = iface.ifa_addr,
                  addrPtr.pointee.sa_family == sa_family_t(AF_INET) else {
                continue
            }

            let name = String(cString: iface.ifa_name)
            let flags = Int32(iface.ifa_flags)
            guard isEligibleLANInterface(name: name, flags: flags) else {
                continue
            }

            let ifIndex = if_nametoindex(iface.ifa_name)
            guard ifIndex > 0 else { continue }

            let sinAddr = addrPtr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
            guard let ipStr = ipv4String(from: sinAddr),
                  ipStr != "0.0.0.0",
                  !ipStr.hasPrefix("127.") else {
                continue
            }

            var maskAddr = in_addr(s_addr: 0x00FFFFFF) // fallback /24 in network order if missing
            var maskStr = "255.255.255.0"
            if let netmaskPtr = iface.ifa_netmask,
               netmaskPtr.pointee.sa_family == sa_family_t(AF_INET) {
                maskAddr = netmaskPtr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
                maskStr = ipv4String(from: maskAddr) ?? maskStr
            }

            // On Darwin/BSD, `ifa_broadaddr` shares storage with `ifa_dstaddr` when `IFF_BROADCAST` is set
            var bcastStr: String?
            if let dstPtr = iface.ifa_dstaddr,
               dstPtr.pointee.sa_family == sa_family_t(AF_INET) {
                let bcastAddr = dstPtr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
                if let candidate = ipv4String(from: bcastAddr), candidate != "0.0.0.0" {
                    bcastStr = candidate
                }
            }
            if bcastStr == nil {
                let computed = in_addr(s_addr: sinAddr.s_addr | ~maskAddr.s_addr)
                bcastStr = ipv4String(from: computed)
            }
            let finalBroadcast = bcastStr ?? "255.255.255.255"

            let key = "\(name)|\(ipStr)|\(finalBroadcast)"
            if seen.insert(key).inserted {
                results.append(LANBroadcastInterface(
                    name: name,
                    interfaceIndex: ifIndex,
                    address: ipStr,
                    netmask: maskStr,
                    broadcastAddress: finalBroadcast
                ))
            }
        }
        return results
    }

    private static func ipv4String(from addr: in_addr) -> String? {
        var copy = addr
        var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        guard Darwin.inet_ntop(AF_INET, &copy, &buf, socklen_t(INET_ADDRSTRLEN)) != nil else {
            return nil
        }
        return String(cString: buf)
    }

    private static func parseIPv4(_ ip: String) -> in_addr? {
        var addr = in_addr()
        let res = ip.withCString { Darwin.inet_pton(AF_INET, $0, &addr) }
        return res == 1 ? addr : nil
    }

    /// Returns the primary active physical LAN interface's directed subnet broadcast (e.g. `192.168.1.255`),
    /// preferring `en0` and falling back to `"255.255.255.255"` if no physical LAN interface is active.
    public static func primaryLANBroadcastAddress(
        from interfaces: [LANBroadcastInterface] = activeLANBroadcastInterfaces()
    ) -> String {
        if let en0 = interfaces.first(where: { $0.name == "en0" }),
           !en0.broadcastAddress.isEmpty,
           en0.broadcastAddress != "0.0.0.0" {
            return en0.broadcastAddress
        }
        if let first = interfaces.first,
           !first.broadcastAddress.isEmpty,
           first.broadcastAddress != "0.0.0.0" {
            return first.broadcastAddress
        }
        return "255.255.255.255"
    }

    /// Finds the active physical LAN interface whose subnet contains `ip` (or matches its broadcast IP).
    public static func matchingLANInterface(
        forIP ip: String,
        in interfaces: [LANBroadcastInterface] = activeLANBroadcastInterfaces()
    ) -> LANBroadcastInterface? {
        guard let targetAddr = parseIPv4(ip) else { return nil }
        return interfaces.first { iface in
            if iface.broadcastAddress == ip { return true }
            guard let ifaceAddr = parseIPv4(iface.address),
                  let maskAddr = parseIPv4(iface.netmask),
                  maskAddr.s_addr != 0 else {
                return false
            }
            return (targetAddr.s_addr & maskAddr.s_addr) == (ifaceAddr.s_addr & maskAddr.s_addr)
        }
    }

    /// Expands the primary WoL port to include the paired standard WoL port (`9` <-> `7`).
    public static func portsForWake(primaryPort: Int) -> [Int] {
        if primaryPort == 9 {
            return [9, 7]
        } else if primaryPort == 7 {
            return [7, 9]
        }
        return [primaryPort]
    }

    /// Plans deduplicated multi-path transmission targets across physical LAN interfaces,
    /// combining configured `broadcastIP`, `hostIP`-derived subnet broadcast, direct unicast to `hostIP`,
    /// and paired standard WoL ports (`9`/`7`).
    public static func planTransmissionTargets(
        broadcastIP: String,
        port: Int,
        hostIP: String?,
        interfaces: [LANBroadcastInterface] = activeLANBroadcastInterfaces()
    ) -> [WolTransmissionTarget] {
        let trimmedBroadcast = broadcastIP.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetBroadcast = trimmedBroadcast.isEmpty ? "255.255.255.255" : trimmedBroadcast
        let cleanHost = hostIP?.trimmingCharacters(in: .whitespacesAndNewlines)
        let validHostIP: String? = (cleanHost.flatMap { parseIPv4($0) != nil ? $0 : nil })
        let ports = portsForWake(primaryPort: port)

        var routePairs: [(iface: LANBroadcastInterface?, destIP: String, isBroadcast: Bool)] = []
        var seenPairs: Set<String> = []
        func appendPair(_ iface: LANBroadcastInterface?, _ destIP: String, isBroadcast: Bool) {
            guard !destIP.isEmpty else { return }
            let key = "\(iface?.interfaceIndex ?? 0)|\(destIP)"
            if seenPairs.insert(key).inserted {
                routePairs.append((iface, destIP, isBroadcast))
            }
        }

        // 1) User's configured broadcastIP
        if targetBroadcast == "255.255.255.255" {
            if !interfaces.isEmpty {
                for iface in interfaces {
                    if !iface.broadcastAddress.isEmpty && iface.broadcastAddress != "255.255.255.255" {
                        appendPair(iface, iface.broadcastAddress, isBroadcast: true)
                    }
                    appendPair(iface, "255.255.255.255", isBroadcast: true)
                }
            } else {
                appendPair(nil, "255.255.255.255", isBroadcast: true)
            }
        } else {
            let matched = matchingLANInterface(forIP: targetBroadcast, in: interfaces)
            appendPair(matched, targetBroadcast, isBroadcast: true)
        }

        // 2) Subnet broadcast derived from hostIP + 3) Direct unicast to hostIP on the bound LAN interface
        if let host = validHostIP {
            if let matchedHostIface = matchingLANInterface(forIP: host, in: interfaces) {
                if !matchedHostIface.broadcastAddress.isEmpty && matchedHostIface.broadcastAddress != "0.0.0.0" {
                    appendPair(matchedHostIface, matchedHostIface.broadcastAddress, isBroadcast: true)
                }
                appendPair(matchedHostIface, host, isBroadcast: false)
            } else {
                appendPair(nil, host, isBroadcast: false)
            }
        }

        var targets: [WolTransmissionTarget] = []
        targets.reserveCapacity(routePairs.count * ports.count)
        for pair in routePairs {
            for p in ports {
                targets.append(WolTransmissionTarget(
                    interfaceName: pair.iface?.name,
                    interfaceIndex: pair.iface?.interfaceIndex,
                    sourceIP: pair.iface?.address,
                    destinationIP: pair.destIP,
                    port: p,
                    isBroadcast: pair.isBroadcast
                ))
            }
        }
        return targets
    }

    // MARK: - POSIX UDP Multi-Path Broadcast & Unicast Transmission (`bind` + `IP_BOUND_IF` Physical LAN Safe)

    /// Backward-compatible single-signature entry point for unit tests and external callers.
    public func sendMagicPacket(macAddress: String, broadcastIP: String = "255.255.255.255", port: Int = 9) throws {
        _ = try sendMagicPacket(
            macAddress: macAddress,
            broadcastIP: broadcastIP,
            port: port,
            hostIP: nil,
            repeatCount: 3
        )
    }

    /// Sends a multi-path, multi-port (`9`/`7`) Magic Packet burst (default 3 bursts, 60ms apart).
    /// Burst #1 executes synchronously so macOS Local Network permission failures (`EHOSTUNREACH`/`EPERM`)
    /// are surfaced immediately; bursts #2..N execute asynchronously on a background queue.
    @discardableResult
    public func sendMagicPacket(
        macAddress: String,
        broadcastIP: String = "255.255.255.255",
        port: Int = 9,
        hostIP: String?,
        repeatCount: Int = 3
    ) throws -> WolWakeSummary {
        guard port > 0 && port <= 65535 else {
            throw KKError("端口号无效：\(port)")
        }
        let trimmedBroadcast = broadcastIP.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetBroadcast = trimmedBroadcast.isEmpty ? "255.255.255.255" : trimmedBroadcast
        guard Self.parseIPv4(targetBroadcast) != nil else {
            throw KKError("无效的 IPv4 广播地址：\(targetBroadcast)")
        }

        let packet = try Self.buildMagicPacket(macAddress: macAddress)
        let targets = Self.planTransmissionTargets(
            broadcastIP: targetBroadcast,
            port: port,
            hostIP: hostIP
        )
        let bursts = max(1, repeatCount)

        // Burst #1: synchronous so immediate Local Network permission or socket errors fail loudly.
        let plannedBroadcastCount = targets.filter(\.isBroadcast).count
        var succeededTargets: [WolTransmissionTarget] = []
        var succeededBroadcasts: [WolTransmissionTarget] = []
        var broadcastPermissionError: Error?
        var lastBroadcastError: Error?
        var permissionError: Error?
        var lastError: Error?

        for target in targets {
            do {
                try Self.sendPacketOnSocket(
                    packet: packet,
                    destinationIP: target.destinationIP,
                    port: target.port,
                    boundInterfaceIndex: target.interfaceIndex,
                    sourceIP: target.sourceIP
                )
                succeededTargets.append(target)
                if target.isBroadcast {
                    succeededBroadcasts.append(target)
                }
            } catch {
                if Self.isLocalNetworkPermissionError(error) {
                    permissionError = error
                    if target.isBroadcast {
                        broadcastPermissionError = error
                    }
                }
                if target.isBroadcast {
                    lastBroadcastError = error
                }
                lastError = error
            }
        }

        if let failure = Self.evaluateTransmissionFailure(
            plannedBroadcastCount: plannedBroadcastCount,
            succeededBroadcastCount: succeededBroadcasts.count,
            succeededTotalCount: succeededTargets.count,
            broadcastPermissionError: broadcastPermissionError,
            lastBroadcastError: lastBroadcastError,
            permissionError: permissionError,
            lastError: lastError
        ) {
            if Self.isLocalNetworkPermissionError(failure) {
                publishOnMain {
                    self.localNetworkBlocked = true
                }
                triggerLocalNetworkPermissionPrompt()
            }
            throw failure
        }

        publishOnMain {
            self.localNetworkBlocked = false
        }

        // Proactively probe macOS Local Network privacy via Network.framework when status hasn't been confirmed yet,
        // because raw BSD `sendto()` to a LAN broadcast can return 102 even while macOS `DenyMulticast` drops it!
        if localNetworkStatus != .granted {
            triggerLocalNetworkPermissionPrompt(peerHost: hostIP)
        }

        // Bursts #2..N: 120ms apart asynchronously (matches Wake-Windows.command's proven 3x 120ms burst).
        if bursts > 1 {
            let replayTargets = succeededTargets
            let queue = DispatchQueue.global(qos: .userInitiated)
            for burstIndex in 1..<bursts {
                let delayMs = burstIndex * 120
                queue.asyncAfter(deadline: .now() + .milliseconds(delayMs)) {
                    for target in replayTargets {
                        try? Self.sendPacketOnSocket(
                            packet: packet,
                            destinationIP: target.destinationIP,
                            port: target.port,
                            boundInterfaceIndex: target.interfaceIndex,
                            sourceIP: target.sourceIP
                        )
                    }
                }
            }
        }

        var uniqueIfaces: [String] = []
        var uniqueDests: [String] = []
        var uniquePorts: [Int] = []
        for t in succeededTargets {
            if let ifaceName = t.interfaceName, !uniqueIfaces.contains(ifaceName) {
                uniqueIfaces.append(ifaceName)
            }
            if !uniqueDests.contains(t.destinationIP) {
                uniqueDests.append(t.destinationIP)
            }
            if !uniquePorts.contains(t.port) {
                uniquePorts.append(t.port)
            }
        }

        let destsStr = uniqueDests.joined(separator: " / ")
        let portsStr = uniquePorts.map(String.init).joined(separator: "/")
        let banner: String
        if !uniqueIfaces.isEmpty {
            let ifacesStr = uniqueIfaces.joined(separator: ", ")
            banner = "已通过 \(ifacesStr) 向 \(destsStr) (端口 \(portsStr)) 发送 \(bursts) 组魔术包"
        } else {
            banner = "已向 \(destsStr) (端口 \(portsStr)) 发送 \(bursts) 组魔术包"
        }

        return WolWakeSummary(
            interfaces: uniqueIfaces,
            destinations: uniqueDests,
            ports: uniquePorts,
            repeatCount: bursts,
            formattedBanner: banner
        )
    }

    /// Evaluates whether a WoL transmission attempt must fail.
    /// Critically, when broadcast targets were planned (required to wake sleeping hosts with incomplete ARP)
    /// and EVERY broadcast target failed (e.g. macOS Local Network `DenyMulticast`), never mask the failure
    /// behind a unicast `hostIP` send that the kernel silently drops into an incomplete ARP queue.
    public static func evaluateTransmissionFailure(
        plannedBroadcastCount: Int,
        succeededBroadcastCount: Int,
        succeededTotalCount: Int,
        broadcastPermissionError: Error?,
        lastBroadcastError: Error?,
        permissionError: Error?,
        lastError: Error?
    ) -> Error? {
        if plannedBroadcastCount > 0 && succeededBroadcastCount == 0 {
            return broadcastPermissionError ?? permissionError ?? lastBroadcastError ?? lastError ?? KKError("局域网广播发送失败")
        }
        if succeededTotalCount == 0 {
            return permissionError ?? lastError ?? KKError("发送魔术包失败")
        }
        return nil
    }

    /// Actively probes and requests macOS Local Network permission using Apple's official Network.framework
    /// `NWBrowser` (Bonjour `_workstation._tcp`).
    /// Note: Never open a unicast `NWConnection` to multicast `224.0.0.251:5353` (always reports
    /// `unsatisfiedReason == .localNetworkDenied` without Apple's restricted multicast entitlement) or to an
    /// offline WoL peer IP (returns ARP `EHOSTUNREACH` even when permission is granted).
    /// Only authoritative `kDNSServiceErr_PolicyDenied` (`-65570`) or `EPERM`/`EACCES` marks `.denied`.
    public func triggerLocalNetworkPermissionPrompt(peerHost: String? = nil) {
        _ = peerHost
        let queue = DispatchQueue.global(qos: .userInitiated)
        publishOnMain {
            if self.localNetworkStatus != .granted {
                self.localNetworkStatus = .checking
            }
        }

        let browserParams = NWParameters()
        browserParams.includePeerToPeer = false
        let browser = NWBrowser(for: .bonjour(type: "_workstation._tcp", domain: "local."), using: browserParams)

        permissionProbeLock.withLock {
            activePermissionBrowser?.cancel()
            activePermissionBrowser = browser
        }

        browser.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.publishOnMain {
                    self.localNetworkStatus = .granted
                    self.localNetworkBlocked = false
                }
            case .waiting(let err), .failed(let err):
                if Self.isNWLocalNetworkDeniedError(err) {
                    self.publishOnMain {
                        self.localNetworkStatus = .denied
                        self.localNetworkBlocked = true
                    }
                }
            default:
                break
            }
        }

        browser.start(queue: queue)

        // Keep alive long enough (10s) for macOS consent dialog interaction, then tear down cleanly.
        queue.asyncAfter(deadline: .now() + 10.0) { [weak self] in
            browser.cancel()
            guard let self else { return }
            self.permissionProbeLock.withLock {
                if self.activePermissionBrowser === browser {
                    self.activePermissionBrowser = nil
                }
            }
            self.publishOnMain {
                if self.localNetworkStatus == .checking {
                    self.localNetworkStatus = .unknown
                }
            }
        }
    }

    public static func isNWLocalNetworkDeniedError(_ error: NWError) -> Bool {
        switch error {
        case .dns(let code):
            // kDNSServiceErr_PolicyDenied == -65570
            return code == -65570
        case .posix(let code):
            // Never treat EHOSTUNREACH as permission denial — powered-off LAN targets always return EHOSTUNREACH.
            return code == .EPERM || code == .EACCES
        default:
            return false
        }
    }

    public func openLocalNetworkSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork") {
            NSWorkspace.shared.open(url)
        }
    }

    private static func isLocalNetworkPermissionError(_ error: Error) -> Bool {
        error.localizedDescription.contains("本地网络发送被系统拦截")
    }

    private static func sendPacketOnSocket(
        packet: Data,
        destinationIP: String,
        port: Int,
        boundInterfaceIndex: UInt32?,
        sourceIP: String? = nil
    ) throws {
        let sock = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard sock >= 0 else {
            throw KKError("创建 UDP Socket 失败：\(String(cString: strerror(errno)))")
        }
        defer { Darwin.close(sock) }

        var reuseEnable: Int32 = 1
        _ = Darwin.setsockopt(
            sock,
            SOL_SOCKET,
            SO_REUSEADDR,
            &reuseEnable,
            socklen_t(MemoryLayout<Int32>.size)
        )

        var broadcastEnable: Int32 = 1
        let optRes = Darwin.setsockopt(
            sock,
            SOL_SOCKET,
            SO_BROADCAST,
            &broadcastEnable,
            socklen_t(MemoryLayout<Int32>.size)
        )
        guard optRes == 0 else {
            throw KKError("启用 SO_BROADCAST 失败：\(String(cString: strerror(errno)))")
        }

        if var ifIdx = boundInterfaceIndex, ifIdx > 0 {
            // Best-effort IP_BOUND_IF (bypasses Surge/Tailscale utun); source-IP bind below also pins egress.
            _ = Darwin.setsockopt(
                sock,
                IPPROTO_IP,
                IP_BOUND_IF,
                &ifIdx,
                socklen_t(MemoryLayout<UInt32>.size)
            )
        }

        // Explicitly bind source IPv4 address (port 0) to pin egress to the physical LAN NIC
        // even when Surge / Tailscale TUN interfaces hold the default route.
        if let srcIP = sourceIP, let parsedSrc = parseIPv4(srcIP) {
            var localAddr = sockaddr_in()
            localAddr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            localAddr.sin_family = sa_family_t(AF_INET)
            localAddr.sin_port = 0
            localAddr.sin_addr = parsedSrc

            let bindRes: Int32 = withUnsafePointer(to: &localAddr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    Darwin.bind(sock, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            guard bindRes == 0 else {
                let err = errno
                throw KKError("绑定本地网卡地址 \(srcIP) 失败：\(String(cString: strerror(err)))")
            }
        }

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = UInt16(port).bigEndian

        let ipRes = destinationIP.withCString { cstr in
            Darwin.inet_pton(AF_INET, cstr, &addr.sin_addr)
        }
        guard ipRes == 1 else {
            throw KKError("无效的 IPv4 目标地址：\(destinationIP)")
        }

        let sentBytes: ssize_t = packet.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return -1 }
            return withUnsafePointer(to: &addr) { addrPtr in
                addrPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockAddrPtr in
                    Darwin.sendto(
                        sock,
                        base,
                        packet.count,
                        0,
                        sockAddrPtr,
                        socklen_t(MemoryLayout<sockaddr_in>.size)
                    )
                }
            }
        }

        guard sentBytes == packet.count else {
            let err = errno
            if err == EHOSTUNREACH || err == EPERM || err == EACCES {
                throw KKError("本地网络发送被系统拦截，请前往 系统设置 → 隐私与安全性 → 本地网络 开启 kkTools（\(String(cString: strerror(err)))）")
            }
            throw KKError("发送魔术包失败：\(String(cString: strerror(err)))")
        }
    }

    // MARK: - Device Persistence CRUD

    public func fetchDevicesFromDB() -> [WolDevice] {
        let rows = (try? db.query(
            """
            SELECT id, name, mac_address, broadcast_ip, port, host_ip, created_ts
            FROM wol_devices
            ORDER BY created_ts ASC, id ASC;
            """
        )) ?? []

        return rows.compactMap { row in
            guard let id = row.int64("id"),
                  let name = row.string("name"),
                  let mac = row.string("mac_address") else { return nil }
            return WolDevice(
                id: id,
                name: name,
                macAddress: mac,
                broadcastIP: row.string("broadcast_ip") ?? "255.255.255.255",
                port: row.int("port") ?? 9,
                hostIP: row.string("host_ip"),
                createdTs: row.double("created_ts") ?? 0
            )
        }
    }

    public func loadDevices() {
        let list = fetchDevicesFromDB()
        publishOnMain {
            self.devices = list
        }
    }

    private static func validateDeviceFields(
        name: String,
        macAddress: String,
        broadcastIP: String,
        port: Int,
        hostIP: String?
    ) throws -> (name: String, mac: String, broadcast: String, port: Int, host: String?) {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw KKError("设备名称不能为空")
        }
        let normalizedMAC = try normalizeMACAddress(macAddress)
        let trimmedBroadcast = broadcastIP.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalBroadcast = trimmedBroadcast.isEmpty ? "255.255.255.255" : trimmedBroadcast
        var testAddr = in_addr()
        guard finalBroadcast.withCString({ Darwin.inet_pton(AF_INET, $0, &testAddr) }) == 1 else {
            throw KKError("广播地址无效：\(finalBroadcast)")
        }
        guard port > 0 && port <= 65535 else {
            throw KKError("端口号必须在 1–65535 之间")
        }
        let cleanHost = hostIP?.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalHost: String?
        if let h = cleanHost, !h.isEmpty {
            guard isValidPingHost(h) else {
                throw KKError("主机 IP / 域名格式无效：\(h)")
            }
            finalHost = h
        } else {
            finalHost = nil
        }
        return (trimmedName, normalizedMAC, finalBroadcast, port, finalHost)
    }

    @discardableResult
    public func addDevice(
        name: String,
        macAddress: String,
        broadcastIP: String = "255.255.255.255",
        port: Int = 9,
        hostIP: String? = nil
    ) throws -> WolDevice {
        let validated = try Self.validateDeviceFields(
            name: name,
            macAddress: macAddress,
            broadcastIP: broadcastIP,
            port: port,
            hostIP: hostIP
        )
        let now = Date().timeIntervalSince1970

        let rowId = try db.execute(
            """
            INSERT INTO wol_devices (name, mac_address, broadcast_ip, port, host_ip, created_ts)
            VALUES (?, ?, ?, ?, ?, ?);
            """,
            params: [validated.name, validated.mac, validated.broadcast, validated.port, validated.host, now]
        )

        let created = WolDevice(
            id: rowId,
            name: validated.name,
            macAddress: validated.mac,
            broadcastIP: validated.broadcast,
            port: validated.port,
            hostIP: validated.host,
            createdTs: now
        )
        loadDevices()
        return created
    }

    public func updateDevice(_ device: WolDevice) throws {
        let validated = try Self.validateDeviceFields(
            name: device.name,
            macAddress: device.macAddress,
            broadcastIP: device.broadcastIP,
            port: device.port,
            hostIP: device.hostIP
        )
        _ = try db.execute(
            """
            UPDATE wol_devices
            SET name = ?, mac_address = ?, broadcast_ip = ?, port = ?, host_ip = ?
            WHERE id = ?;
            """,
            params: [validated.name, validated.mac, validated.broadcast, validated.port, validated.host, device.id]
        )
        loadDevices()
    }

    public func removeDevice(id: Int64) throws {
        cancelWakePollingTask(for: id)
        _ = try db.execute("DELETE FROM wol_devices WHERE id = ?;", params: [id])
        loadDevices()
        publishOnMain {
            self.reachability.removeValue(forKey: id)
            self.wakeElapsedSeconds.removeValue(forKey: id)
        }
    }

    public func findDevice(identifier: String) -> WolDevice? {
        let query = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return nil }
        let normalizedQuery = try? Self.normalizeMACAddress(query)
        let list = fetchDevicesFromDB()
        return list.first {
            $0.name.caseInsensitiveCompare(query) == .orderedSame ||
            (normalizedQuery != nil && $0.macAddress.caseInsensitiveCompare(normalizedQuery!) == .orderedSame)
        }
    }

    @discardableResult
    public func wake(device: WolDevice) throws -> WolWakeSummary {
        do {
            let summary = try sendMagicPacket(
                macAddress: device.macAddress,
                broadcastIP: device.broadcastIP,
                port: device.port,
                hostIP: device.hostIP,
                repeatCount: 3
            )
            publishOnMain {
                self.localNetworkBlocked = false
                self.lastWakeMessage = summary.formattedBanner
            }
            if let host = device.hostIP?.trimmingCharacters(in: .whitespacesAndNewlines), !host.isEmpty {
                startWakeStatusPolling(for: device)
            }
            return summary
        } catch {
            let blocked = Self.isLocalNetworkPermissionError(error)
            publishOnMain {
                if blocked {
                    self.localNetworkBlocked = true
                }
                self.lastWakeMessage = "唤醒 \(device.name) 失败：\(error.localizedDescription)"
            }
            throw error
        }
    }

    @discardableResult
    public func wakeDefaultDevice() -> Bool {
        let list = fetchDevicesFromDB()
        guard let first = list.first else {
            publishOnMain {
                self.lastWakeMessage = "尚未添加局域网设备"
                NotificationCenter.default.post(
                    name: .kkShowHUD,
                    object: nil,
                    userInfo: ["title": "尚未添加局域网唤醒设备", "icon": "power", "style": "warning"]
                )
            }
            return false
        }
        do {
            try wake(device: first)
            publishOnMain {
                NotificationCenter.default.post(
                    name: .kkShowHUD,
                    object: nil,
                    userInfo: [
                        "title": "已发送唤醒包：\(first.name)",
                        "subtitle": self.lastWakeMessage ?? "",
                        "icon": "power",
                        "style": "success"
                    ]
                )
            }
            return true
        } catch {
            publishOnMain {
                self.lastWakeMessage = "唤醒 \(first.name) 失败：\(error.localizedDescription)"
                NotificationCenter.default.post(
                    name: .kkShowHUD,
                    object: nil,
                    userInfo: ["title": "唤醒 \(first.name) 失败", "subtitle": error.localizedDescription, "style": "error"]
                )
            }
            return false
        }
    }

    // MARK: - ARP LAN Device Discovery

    /// Parses macOS `arp -an` / `arp -a` output into valid physical-LAN unicast devices,
    /// filtering out incomplete entries, multicast/broadcast MACs, and virtual/loopback interfaces.
    public static func parseARPOutput(
        _ output: String,
        interfaces: [LANBroadcastInterface] = activeLANBroadcastInterfaces()
    ) -> [DiscoveredLANDevice] {
        let ifaceByName = Dictionary(interfaces.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        let localSelfIPs = Set(interfaces.map(\.address))
        let fallbackBroadcast = primaryLANBroadcastAddress(from: interfaces)

        var results: [DiscoveredLANDevice] = []
        var seenMACs: Set<String> = []

        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty,
                  !line.contains("(incomplete)"),
                  let openParen = line.firstIndex(of: "("),
                  let closeParen = line[openParen...].firstIndex(of: ")"),
                  openParen < closeParen else {
                continue
            }

            let rawHost = line[..<openParen].trimmingCharacters(in: .whitespacesAndNewlines)
            let ipStr = String(line[line.index(after: openParen)..<closeParen]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let ipAddr = parseIPv4(ipStr) else { continue }

            // Filter loopback (127.0.0.0/8), link-local/multicast/broadcast (first octet >= 224)
            let hostOrder = UInt32(bigEndian: ipAddr.s_addr)
            let firstOctet = (hostOrder >> 24) & 0xFF
            if firstOctet == 0 || firstOctet == 127 || firstOctet >= 224 || ipStr == "255.255.255.255" {
                continue
            }

            let afterParen = String(line[line.index(after: closeParen)...])
            let tokens = afterParen.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            guard let atIdx = tokens.firstIndex(of: "at"), atIdx + 1 < tokens.count else { continue }
            let rawMAC = tokens[atIdx + 1]

            guard let macBytes = try? parseMACAddress(rawMAC), macBytes.count == 6 else { continue }
            // Skip broadcast FF:FF:FF:FF:FF:FF and multicast MACs (LSB of octet 0 == 1)
            if macBytes.allSatisfy({ $0 == 0xFF }) || (macBytes[0] & 0x01) != 0 {
                continue
            }
            let normalizedMAC = macBytes.map { String(format: "%02X", $0) }.joined(separator: ":")

            let ifaceName: String
            if let onIdx = tokens.firstIndex(of: "on"), onIdx + 1 < tokens.count {
                ifaceName = tokens[onIdx + 1]
            } else {
                ifaceName = ""
            }
            if !ifaceName.isEmpty {
                let lower = ifaceName.lowercased()
                if excludedInterfacePrefixes.contains(where: { lower.hasPrefix($0) }) {
                    continue
                }
            }

            // Skip this Mac's own local interface IP addresses
            if localSelfIPs.contains(ipStr) {
                continue
            }

            // Skip interface's own directed broadcast address (e.g. 192.168.1.255)
            let matchedIface = ifaceByName[ifaceName] ?? matchingLANInterface(forIP: ipStr, in: interfaces)
            if let matchedIface, matchedIface.broadcastAddress == ipStr {
                continue
            }

            let dedupKey = "\(ipStr)|\(normalizedMAC)"
            guard seenMACs.insert(dedupKey).inserted else { continue }

            let broadcastIP = matchedIface?.broadcastAddress ?? fallbackBroadcast
            let hostname: String? = (rawHost.isEmpty || rawHost == "?") ? nil : rawHost

            results.append(DiscoveredLANDevice(
                hostname: hostname,
                ipAddress: ipStr,
                macAddress: normalizedMAC,
                interfaceName: ifaceName.isEmpty ? (matchedIface?.name ?? "en0") : ifaceName,
                broadcastIP: broadcastIP
            ))
        }

        return results.sorted { lhs, rhs in
            let lVal = parseIPv4(lhs.ipAddress).map { UInt32(bigEndian: $0.s_addr) } ?? 0
            let rVal = parseIPv4(rhs.ipAddress).map { UInt32(bigEndian: $0.s_addr) } ?? 0
            return lVal < rVal
        }
    }

    /// Scans the local ARP cache (`/usr/sbin/arp -an`) asynchronously for physical-LAN devices.
    public func scanARPDevices() async -> [DiscoveredLANDevice] {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/sbin/arp")
                proc.arguments = ["-an"]

                let outPipe = Pipe()
                let errPipe = Pipe()
                proc.standardInput = FileHandle.nullDevice
                proc.standardOutput = outPipe
                proc.standardError = errPipe

                do {
                    try proc.run()
                } catch {
                    try? outPipe.fileHandleForReading.close()
                    try? errPipe.fileHandleForReading.close()
                    continuation.resume(returning: [])
                    return
                }

                var outData = Data()
                let drainGroup = DispatchGroup()
                drainGroup.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                    try? outPipe.fileHandleForReading.close()
                    drainGroup.leave()
                }
                drainGroup.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    _ = errPipe.fileHandleForReading.readDataToEndOfFile()
                    try? errPipe.fileHandleForReading.close()
                    drainGroup.leave()
                }

                proc.waitUntilExit()
                drainGroup.wait()

                let text = String(data: outData, encoding: .utf8) ?? ""
                continuation.resume(returning: Self.parseARPOutput(text))
            }
        }
    }

    // MARK: - Accurate Windows-Friendly Reachability (Parallel ICMP + Multi-Port TCP Connect) & Post-Wake Polling

    public static func isValidPingHost(_ host: String) -> Bool {
        guard !host.isEmpty, host.count <= 253, !host.hasPrefix("-") else {
            return false
        }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-")
        return host.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    /// Interprets a TCP `connect()` / `SO_ERROR` code for host-liveness detection.
    /// Both `0` (SYN-ACK connected) and `ECONNREFUSED` (TCP RST returned by remote OS) prove
    /// the host's IP stack is awake and online, even when Windows Firewall drops ICMP ping!
    public static func interpretTCPProbeErrno(_ err: Int32) -> Bool {
        err == 0 || err == ECONNREFUSED
    }

    public func refreshReachability(preserveWaking: Bool = false) {
        reachabilityTask?.cancel()
        let currentDevices = fetchDevicesFromDB()
        publishOnMain {
            self.devices = currentDevices
            for dev in currentDevices {
                if preserveWaking && self.hasActiveWakePollingTask(for: dev.id) {
                    continue
                }
                if !preserveWaking {
                    self.cancelWakePollingTask(for: dev.id)
                }
                if let ip = dev.hostIP, !ip.isEmpty {
                    self.reachability[dev.id] = .checking
                } else {
                    self.reachability[dev.id] = .unknown
                }
            }
        }

        let devicesToCheck = currentDevices.filter { dev in
            !(preserveWaking && hasActiveWakePollingTask(for: dev.id))
        }

        reachabilityTask = Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            await withTaskGroup(of: (Int64, WolReachabilityStatus).self) { group in
                for dev in devicesToCheck {
                    group.addTask {
                        let st = await self.checkReachability(for: dev)
                        return (dev.id, st)
                    }
                }
                for await (devId, status) in group {
                    if Task.isCancelled { break }
                    self.publishOnMain {
                        if preserveWaking && self.hasActiveWakePollingTask(for: devId) {
                            return
                        }
                        self.reachability[devId] = status
                        if status == .online {
                            self.localNetworkBlocked = false
                            self.localNetworkStatus = .granted
                        }
                    }
                }
            }
        }
    }

    /// After sending a Magic Packet, transitions the device to `.waking` and re-checks reachability
    /// every 1.5s for up to 60s (matching Wake-Windows.command's 60s readiness window) until `.online`.
    public func startWakeStatusPolling(for device: WolDevice) {
        guard let host = device.hostIP?.trimmingCharacters(in: .whitespacesAndNewlines),
              !host.isEmpty else {
            return
        }

        cancelWakePollingTask(for: device.id)
        publishOnMain {
            self.reachability[device.id] = .waking
            self.wakeElapsedSeconds[device.id] = 0
        }

        let startTime = Date()
        let taskToken = UUID()
        let task = Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            defer {
                self.clearWakePollingTaskEntry(for: device.id, token: taskToken)
            }
            let maxAttempts = 40 // 40 * 1.5s = 60s
            var becameOnline = false

            for _ in 0..<maxAttempts {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                if Task.isCancelled { return }

                let elapsed = max(1, Int(Date().timeIntervalSince(startTime).rounded()))
                self.publishOnMain {
                    if self.reachability[device.id] == .waking {
                        self.wakeElapsedSeconds[device.id] = elapsed
                    }
                }

                let status = await self.checkReachability(for: device)
                if Task.isCancelled { return }

                if status == .online {
                    becameOnline = true
                    self.publishOnMain {
                        self.wakeElapsedSeconds.removeValue(forKey: device.id)
                        self.reachability[device.id] = .online
                        self.localNetworkBlocked = false
                        self.localNetworkStatus = .granted
                        self.lastWakeMessage = "\(device.name) 已上线（耗时 \(elapsed) 秒）"
                        NotificationCenter.default.post(
                            name: .kkShowHUD,
                            object: nil,
                            userInfo: [
                                "title": "\(device.name) 已上线",
                                "subtitle": host,
                                "icon": "power",
                                "style": "success"
                            ]
                        )
                    }
                    break
                }
            }

            if !becameOnline && !Task.isCancelled {
                self.publishOnMain {
                    self.wakeElapsedSeconds.removeValue(forKey: device.id)
                    if self.reachability[device.id] == .waking {
                        self.reachability[device.id] = .offline
                    }
                    self.lastWakeMessage = "60 秒内未检测到「\(device.name)」上线。若系统未弹出授权提示，请打开「系统设置 → 隐私与安全性 → 本地网络」确认 kkTools 开关已开启。"
                }
                self.triggerLocalNetworkPermissionPrompt(peerHost: host)
            }
        }

        storeWakePollingTask(task, token: taskToken, for: device.id)
    }

    public func checkReachability(for device: WolDevice) async -> WolReachabilityStatus {
        guard let host = device.hostIP?.trimmingCharacters(in: .whitespacesAndNewlines),
              !host.isEmpty else {
            return .unknown
        }
        guard Self.isValidPingHost(host) else {
            return .offline
        }

        return await withTaskGroup(of: Bool.self, returning: WolReachabilityStatus.self) { group in
            group.addTask {
                await Self.probeICMPPing(host: host)
            }
            group.addTask {
                await Self.probeTCPPorts(host: host, ports: Self.tcpProbePorts, timeoutMs: 450)
            }

            for await isReachable in group {
                if isReachable {
                    group.cancelAll()
                    return .online
                }
            }
            return .offline
        }
    }

    private final class ProbeCancellationBox: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false
        private var process: Process?

        var isCancelled: Bool {
            lock.lock()
            defer { lock.unlock() }
            return cancelled
        }

        func attach(process: Process) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if cancelled {
                return false
            }
            self.process = process
            return true
        }

        func cancel() {
            lock.lock()
            cancelled = true
            let proc = process
            process = nil
            lock.unlock()
            if let proc, proc.isRunning {
                proc.terminate()
            }
        }
    }

    private static func probeICMPPing(host: String) async -> Bool {
        let cancelBox = ProbeCancellationBox()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    if cancelBox.isCancelled {
                        continuation.resume(returning: false)
                        return
                    }

                    let proc = Process()
                    proc.executableURL = URL(fileURLWithPath: "/sbin/ping")
                    proc.arguments = ["-c", "1", "-W", "400", "-t", "1", "--", host]

                    let outPipe = Pipe()
                    let errPipe = Pipe()
                    proc.standardInput = FileHandle.nullDevice
                    proc.standardOutput = outPipe
                    proc.standardError = errPipe

                    guard cancelBox.attach(process: proc) else {
                        try? outPipe.fileHandleForReading.close()
                        try? errPipe.fileHandleForReading.close()
                        continuation.resume(returning: false)
                        return
                    }

                    do {
                        try proc.run()
                    } catch {
                        try? outPipe.fileHandleForReading.close()
                        try? errPipe.fileHandleForReading.close()
                        continuation.resume(returning: false)
                        return
                    }

                    if cancelBox.isCancelled && proc.isRunning {
                        proc.terminate()
                    }

                    // Hard upper bound (~720ms) so ping never drags total reachability over 800ms.
                    let killer = DispatchWorkItem {
                        if proc.isRunning {
                            proc.terminate()
                        }
                    }
                    DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + .milliseconds(720), execute: killer)

                    let drainGroup = DispatchGroup()
                    drainGroup.enter()
                    DispatchQueue.global(qos: .utility).async {
                        _ = outPipe.fileHandleForReading.readDataToEndOfFile()
                        try? outPipe.fileHandleForReading.close()
                        drainGroup.leave()
                    }
                    drainGroup.enter()
                    DispatchQueue.global(qos: .utility).async {
                        _ = errPipe.fileHandleForReading.readDataToEndOfFile()
                        try? errPipe.fileHandleForReading.close()
                        drainGroup.leave()
                    }

                    proc.waitUntilExit()
                    killer.cancel()
                    drainGroup.wait()
                    continuation.resume(returning: !cancelBox.isCancelled && proc.terminationStatus == 0)
                }
            }
        } onCancel: {
            cancelBox.cancel()
        }
    }

    private static func resolveIPv4Address(host: String) -> in_addr? {
        if let direct = parseIPv4(host) {
            return direct
        }
        var hints = addrinfo()
        hints.ai_family = AF_INET
        hints.ai_socktype = SOCK_STREAM
        var resPtr: UnsafeMutablePointer<addrinfo>?
        guard Darwin.getaddrinfo(host, nil, &hints, &resPtr) == 0, let first = resPtr else {
            return nil
        }
        defer { Darwin.freeaddrinfo(first) }
        guard let sa = first.pointee.ai_addr else { return nil }
        return sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
    }

    /// Performs a fast simultaneous non-blocking TCP `connect()` + `poll()` probe across `ports`.
    /// Any port returning `0` (connected) or `ECONNREFUSED` (TCP RST) immediately proves the host is awake.
    private static func probeTCPPorts(host: String, ports: [Int], timeoutMs: Int) async -> Bool {
        let cancelBox = ProbeCancellationBox()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    if cancelBox.isCancelled {
                        continuation.resume(returning: false)
                        return
                    }
                    guard let ipv4 = resolveIPv4Address(host: host) else {
                        continuation.resume(returning: false)
                        return
                    }
                    if cancelBox.isCancelled {
                        continuation.resume(returning: false)
                        return
                    }

                    let resolvedIPString = ipv4String(from: ipv4) ?? host
                    let boundIfaceIndex = matchingLANInterface(forIP: resolvedIPString)?.interfaceIndex

                    var pollFDs: [pollfd] = []
                    pollFDs.reserveCapacity(ports.count)
                    var openFDs: [Int32] = []
                    openFDs.reserveCapacity(ports.count)

                    defer {
                        for fd in openFDs where fd >= 0 {
                            Darwin.close(fd)
                        }
                    }

                    for port in ports {
                        if cancelBox.isCancelled {
                            continuation.resume(returning: false)
                            return
                        }
                        let fd = Darwin.socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
                        guard fd >= 0 else { continue }

                        let flags = Darwin.fcntl(fd, F_GETFL, 0)
                        guard flags >= 0, Darwin.fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0 else {
                            Darwin.close(fd)
                            continue
                        }

                        if var ifIdx = boundIfaceIndex, ifIdx > 0 {
                            _ = Darwin.setsockopt(
                                fd,
                                IPPROTO_IP,
                                IP_BOUND_IF,
                                &ifIdx,
                                socklen_t(MemoryLayout<UInt32>.size)
                            )
                        }

                        var addr = sockaddr_in()
                        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                        addr.sin_family = sa_family_t(AF_INET)
                        addr.sin_port = UInt16(port).bigEndian
                        addr.sin_addr = ipv4

                        let connRes: Int32 = withUnsafePointer(to: &addr) { ptr in
                            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                                Darwin.connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
                            }
                        }

                        if connRes == 0 {
                            Darwin.close(fd)
                            continuation.resume(returning: true)
                            return
                        }

                        let err = errno
                        if interpretTCPProbeErrno(err) {
                            Darwin.close(fd)
                            continuation.resume(returning: true)
                            return
                        }

                        if err == EINPROGRESS {
                            openFDs.append(fd)
                            pollFDs.append(pollfd(fd: fd, events: Int16(POLLOUT), revents: 0))
                        } else {
                            Darwin.close(fd)
                        }
                    }

                    guard !pollFDs.isEmpty else {
                        continuation.resume(returning: false)
                        return
                    }

                    let deadline = DispatchTime.now().uptimeNanoseconds + UInt64(max(50, timeoutMs)) * 1_000_000
                    var activeCount = pollFDs.count

                    while activeCount > 0 && !cancelBox.isCancelled {
                        let now = DispatchTime.now().uptimeNanoseconds
                        if now >= deadline { break }
                        let remainingMs = Int32(max(1, (deadline - now) / 1_000_000))
                        let sliceMs = min(remainingMs, 50)

                        let ready = pollFDs.withUnsafeMutableBufferPointer { buf -> Int32 in
                            guard let base = buf.baseAddress else { return -1 }
                            return Darwin.poll(base, nfds_t(buf.count), sliceMs)
                        }

                        if ready == 0 {
                            continue
                        }
                        if ready < 0 {
                            if errno == EINTR {
                                continue
                            }
                            break
                        }

                        for i in 0..<pollFDs.count {
                            let fd = pollFDs[i].fd
                            let revents = pollFDs[i].revents
                            if fd < 0 || revents == 0 { continue }

                            var soErr: Int32 = 0
                            var errLen = socklen_t(MemoryLayout<Int32>.size)
                            let gsRes = Darwin.getsockopt(fd, SOL_SOCKET, SO_ERROR, &soErr, &errLen)
                            if gsRes == 0 && interpretTCPProbeErrno(soErr) {
                                continuation.resume(returning: true)
                                return
                            }

                            // Socket failed (e.g. EHOSTUNREACH/ETIMEDOUT): stop polling this fd.
                            pollFDs[i].fd = -1
                            activeCount -= 1
                        }
                    }

                    continuation.resume(returning: false)
                }
            }
        } onCancel: {
            cancelBox.cancel()
        }
    }

    private func publishOnMain(_ block: @escaping () -> Void) {
        if Thread.isMainThread {
            block()
        } else {
            DispatchQueue.main.async(execute: block)
        }
    }
}
