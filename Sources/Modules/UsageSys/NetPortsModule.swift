import Foundation
import Darwin
import SystemConfiguration
import Combine

// MARK: - NetPorts Models (`productdevbook/port-killer` Absorption)

public enum PortProcessCategory: String, CaseIterable, Codable, Equatable, Sendable, Identifiable {
    case webFrontend = "Web/前端"
    case database = "数据库"
    case aiMCP = "AI/MCP"
    case devService = "开发服务"
    case systemOther = "系统/其他"

    public var id: String { rawValue }

    public var icon: String {
        switch self {
        case .webFrontend: return "globe"
        case .database: return "cylinder"
        case .aiMCP: return "sparkles"
        case .devService: return "hammer"
        case .systemOther: return "gearshape"
        }
    }
}

public struct ListeningPortInfo: Identifiable, Codable, Equatable, Sendable {
    public var id: String { "\(pid)-\(address)-\(port)" }
    public let pid: Int32
    public let processName: String
    public let port: Int
    public let address: String
    public let executablePath: String
    public let commandLine: String
    public let workingDirectory: String
    public let user: String
    public let parentPID: Int32
    public let parentName: String
    public let category: PortProcessCategory

    public init(
        pid: Int32,
        processName: String,
        port: Int,
        address: String,
        executablePath: String = "",
        commandLine: String = "",
        workingDirectory: String = "",
        user: String = "",
        parentPID: Int32 = 0,
        parentName: String = "",
        category: PortProcessCategory? = nil
    ) {
        self.pid = pid
        self.processName = processName
        self.port = port
        self.address = address
        self.executablePath = executablePath
        self.commandLine = commandLine
        self.workingDirectory = workingDirectory
        self.user = user
        self.parentPID = parentPID
        self.parentName = parentName
        self.category = category ?? NetPortsModule.classifyProcess(
            pid: pid,
            processName: processName,
            port: port,
            executablePath: executablePath,
            commandLine: commandLine
        )
    }

    private enum CodingKeys: String, CodingKey {
        case pid
        case processName
        case port
        case address
        case executablePath
        case commandLine
        case workingDirectory
        case user
        case parentPID
        case parentName
        case category
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let pid = try c.decode(Int32.self, forKey: .pid)
        let processName = try c.decode(String.self, forKey: .processName)
        let port = try c.decode(Int.self, forKey: .port)
        let address = try c.decode(String.self, forKey: .address)
        let executablePath = try c.decodeIfPresent(String.self, forKey: .executablePath) ?? ""
        let commandLine = try c.decodeIfPresent(String.self, forKey: .commandLine) ?? ""
        let workingDirectory = try c.decodeIfPresent(String.self, forKey: .workingDirectory) ?? ""
        let user = try c.decodeIfPresent(String.self, forKey: .user) ?? ""
        let parentPID = try c.decodeIfPresent(Int32.self, forKey: .parentPID) ?? 0
        let parentName = try c.decodeIfPresent(String.self, forKey: .parentName) ?? ""
        let category = try c.decodeIfPresent(PortProcessCategory.self, forKey: .category)
        self.init(
            pid: pid,
            processName: processName,
            port: port,
            address: address,
            executablePath: executablePath,
            commandLine: commandLine,
            workingDirectory: workingDirectory,
            user: user,
            parentPID: parentPID,
            parentName: parentName,
            category: category
        )
    }

    /// True when opening `http://localhost:<port>` in a browser is meaningful (Web/Frontend, AI/MCP, or HTTP dev ports).
    public var isBrowsableHTTPPort: Bool {
        guard port > 0 && port <= 65535 else { return false }
        switch category {
        case .webFrontend, .aiMCP:
            return true
        case .database:
            // ClickHouse / Elasticsearch / MinIO Console expose HTTP UIs, raw SQL/Redis ports do not
            return [8123, 9001, 9200, 15672, 8086].contains(port)
        case .devService:
            let nonHTTPPorts: Set<Int> = [22, 53, 3306, 5432, 6379, 27017, 50051]
            if nonHTTPPorts.contains(port) { return false }
            return (3000...9999).contains(port) || [80, 443, 1880, 11434, 18220].contains(port)
        case .systemOther:
            return false
        }
    }

    public var localhostBrowserURL: URL? {
        guard isBrowsableHTTPPort else { return nil }
        let scheme = (port == 443 || port == 8443) ? "https" : "http"
        return URL(string: "\(scheme)://localhost:\(port)")
    }
}

public struct NetDailyTrafficRecord: Identifiable, Equatable, Sendable {
    public var id: String { dayKey }
    public let dayKey: String
    public let rxBytes: Int64
    public let txBytes: Int64

    public init(dayKey: String, rxBytes: Int64, txBytes: Int64) {
        self.dayKey = dayKey
        self.rxBytes = rxBytes
        self.txBytes = txBytes
    }
}

// MARK: - NetPortsModule

/// Network traffic monitor + TCP listening port inspector powered by:
/// - `exelban/stats` (`Modules/Net`): `SCDynamicStoreCopyValue` primary physical interface resolution
///   (bypassing `utun*` VPN tunnels) + 64-bit `NET_RT_IFLIST2` (`RTM_IFINFO2`) byte counters & flap protection
/// - `productdevbook/port-killer`: C `proc_pidpath`, `sysctl(KERN_PROCARGS2)`, `proc_pidinfo(PROC_PIDVNODEPATHINFO)`,
///   parent/user lineage, and smart process category classification
public final class NetPortsModule: ObservableObject, KKModule {
    public let id: String = KKModuleID.netports
    public let name: String = "流量与端口"
    public let icon: String = "network"

    @Published public private(set) var isRunning: Bool = false
    @Published public private(set) var rxBytesPerSec: Double = 0
    @Published public private(set) var txBytesPerSec: Double = 0
    @Published public private(set) var todayRxBytes: Int64 = 0
    @Published public private(set) var todayTxBytes: Int64 = 0
    @Published public private(set) var primaryInterfaceName: String = ""
    @Published public private(set) var listeningPorts: [ListeningPortInfo] = []
    @Published public private(set) var isLoadingPorts: Bool = false
    @Published public private(set) var lastPortsError: String?

    private let db: Database
    private let pollQueue = DispatchQueue(label: "com.kang.kktool.netports", qos: .utility)
    private static let pollQueueKey = DispatchSpecificKey<UInt8>()
    private var pollTimer: DispatchSourceTimer?

    private struct InterfaceSample64 {
        var rx: UInt64
        var tx: UInt64
        var is64Bit: Bool = false
    }

    private var trackedPrimaryInterface: String = ""
    private var previousPrimarySample: InterfaceSample64?
    private var previousFallbackSamples: [String: InterfaceSample64] = [:]
    private var lastSampleTime: TimeInterval = 0
    private var dynamicStore: SCDynamicStore?
    private var cachedPrimaryInterface: String?
    private var cachedPrimaryInterfaceTime: TimeInterval = 0
    private var currentDayKey: String = ""
    private var accumulatedRx: Int64 = 0
    private var accumulatedTx: Int64 = 0
    private var liveRxSpeed: Double = 0
    private var liveTxSpeed: Double = 0
    private var ticksSinceLastPersist: Int = 0

    private let portsFetchLock = NSLock()
    private var inFlightPortsTask: Task<[ListeningPortInfo], Error>?

    private static let excludedInterfacePrefixes: [String] = [
        "lo", "utun", "awdl", "llw", "bridge", "gif", "stf", "anpi", "ipsec", "ppp", "tun", "tap", "wg", "vmnet", "vmenet"
    ]

    public init(database: Database = .shared) {
        self.db = database
        self.pollQueue.setSpecific(key: Self.pollQueueKey, value: 1)
        let today = Self.localDayKey(for: Date())
        self.currentDayKey = today
        let loaded = loadDailyTrafficFromDB(dayKey: today)
        self.accumulatedRx = loaded.rx
        self.accumulatedTx = loaded.tx
        self.todayRxBytes = loaded.rx
        self.todayTxBytes = loaded.tx
        self.dynamicStore = SCDynamicStoreCreate(nil, "com.kang.kktool.netports" as CFString, nil, nil)
        let resolved = Self.resolvePrimaryPhysicalInterface(using: self.dynamicStore)
        self.cachedPrimaryInterface = resolved
        self.cachedPrimaryInterfaceTime = ProcessInfo.processInfo.systemUptime
        self.primaryInterfaceName = resolved ?? ""
    }

    deinit {
        pollTimer?.cancel()
        pollTimer = nil
        let task = portsFetchLock.withLock { () -> Task<[ListeningPortInfo], Error>? in
            let current = inFlightPortsTask
            inFlightPortsTask = nil
            return current
        }
        task?.cancel()
        persistDailyTrafficLocked()
        dynamicStore = nil
    }

    // MARK: - KKModule Lifecycle

    public func start() {
        var initialRx: Int64 = 0
        var initialTx: Int64 = 0
        var resolvedPrimary: String = ""
        runOnPollQueueSync {
            if pollTimer != nil {
                initialRx = accumulatedRx
                initialTx = accumulatedTx
                resolvedPrimary = trackedPrimaryInterface
                return
            }
            let now = Date()
            currentDayKey = Self.localDayKey(for: now)
            let loaded = loadDailyTrafficFromDB(dayKey: currentDayKey)
            accumulatedRx = loaded.rx
            accumulatedTx = loaded.tx
            initialRx = loaded.rx
            initialTx = loaded.tx

            if dynamicStore == nil {
                dynamicStore = SCDynamicStoreCreate(nil, "com.kang.kktool.netports" as CFString, nil, nil)
            }
            let nowUptime = ProcessInfo.processInfo.systemUptime
            let resolvedPrimaryIface = Self.resolvePrimaryPhysicalInterface(using: dynamicStore)
            cachedPrimaryInterface = resolvedPrimaryIface
            cachedPrimaryInterfaceTime = nowUptime

            if let primary = resolvedPrimaryIface,
               let counters = Self.readInterfaceCounters(for: primary) {
                trackedPrimaryInterface = primary
                previousPrimarySample = counters
                previousFallbackSamples.removeAll()
                resolvedPrimary = primary
            } else {
                trackedPrimaryInterface = ""
                previousPrimarySample = nil
                previousFallbackSamples = Self.readPhysicalInterfaceCounters()
                resolvedPrimary = previousFallbackSamples.keys.sorted().first ?? ""
            }

            lastSampleTime = nowUptime
            ticksSinceLastPersist = 0

            let timer = DispatchSource.makeTimerSource(queue: pollQueue)
            timer.schedule(deadline: .now() + 2.0, repeating: 2.0, leeway: .milliseconds(250))
            timer.setEventHandler { [weak self] in
                self?.sampleTrafficTick()
            }
            pollTimer = timer
            timer.resume()
        }

        let capturedRx = initialRx
        let capturedTx = initialTx
        let capturedPrimary = resolvedPrimary
        publishOnMain {
            self.isRunning = true
            self.todayRxBytes = capturedRx
            self.todayTxBytes = capturedTx
            self.primaryInterfaceName = capturedPrimary
        }
    }

    public func stop() {
        runOnPollQueueSync {
            pollTimer?.cancel()
            pollTimer = nil
            persistDailyTrafficLocked()
            trackedPrimaryInterface = ""
            previousPrimarySample = nil
            previousFallbackSamples.removeAll()
            cachedPrimaryInterface = nil
            cachedPrimaryInterfaceTime = 0
            dynamicStore = nil
            liveRxSpeed = 0
            liveTxSpeed = 0
        }
        let task = portsFetchLock.withLock { () -> Task<[ListeningPortInfo], Error>? in
            let current = inFlightPortsTask
            inFlightPortsTask = nil
            return current
        }
        task?.cancel()
        publishOnMain { [weak self] in
            guard let self else { return }
            self.isRunning = false
            self.rxBytesPerSec = 0
            self.txBytesPerSec = 0
        }
    }

    // MARK: - MCP Tools

    public var mcpTools: [KKMCPTool] {
        [
            KKMCPTool(
                name: "net_stats",
                description: "查询当前实时上下行网速、主物理网卡名称与今日累计流量统计。",
                inputSchema: [
                    "type": "object",
                    "properties": [String: Any]()
                ],
                isWriteOperation: false,
                handler: { [weak self] _ in
                    guard let self else { throw KKError("NetPortsModule unavailable") }
                    let snap = self.currentTrafficSnapshot()
                    return [
                        "day_key": snap.dayKey,
                        "primary_interface": snap.primaryInterface,
                        "rx_bytes_per_sec": Int64(snap.rxSpeed.rounded()),
                        "tx_bytes_per_sec": Int64(snap.txSpeed.rounded()),
                        "rx_formatted": Self.formatSpeed(snap.rxSpeed),
                        "tx_formatted": Self.formatSpeed(snap.txSpeed),
                        "today_rx_bytes": snap.todayRx,
                        "today_tx_bytes": snap.todayTx,
                        "today_rx_formatted": Self.formatBytes(snap.todayRx),
                        "today_tx_formatted": Self.formatBytes(snap.todayTx)
                    ] as [String: Any]
                }
            ),
            KKMCPTool(
                name: "ports_list",
                description: "按需扫描当前本机所有 TCP LISTEN 监听端口及对应进程、可执行路径与分类（不后台轮询）。",
                inputSchema: [
                    "type": "object",
                    "properties": [String: Any]()
                ],
                isWriteOperation: false,
                handler: { [weak self] _ in
                    guard let self else { throw KKError("NetPortsModule unavailable") }
                    let ports = try await self.fetchListeningPorts()
                    let items: [[String: Any]] = ports.map { p in
                        [
                            "pid": Int(p.pid),
                            "process_name": p.processName,
                            "port": p.port,
                            "address": p.address,
                            "executable_path": p.executablePath,
                            "category": p.category.rawValue,
                            "user": p.user,
                            "parent_pid": Int(p.parentPID)
                        ]
                    }
                    return [
                        "count": items.count,
                        "ports": items
                    ] as [String: Any]
                }
            ),
            KKMCPTool(
                name: "port_kill",
                description: "安全终止指定 PID 的监听进程（先发 SIGTERM，超时回退 SIGKILL；禁止终止 PID <= 1 或 kkTools 自身）。",
                inputSchema: [
                    "type": "object",
                    "properties": [
                        "pid": [
                            "type": "integer",
                            "description": "要终止的进程 PID"
                        ]
                    ],
                    "required": ["pid"]
                ],
                isWriteOperation: true,
                handler: { [weak self] args in
                    guard let self else { throw KKError("NetPortsModule unavailable") }
                    let parsedPid: Int32?
                    if let intVal = args["pid"] as? Int {
                        parsedPid = Int32(exactly: intVal)
                    } else if let doubleVal = args["pid"] as? Double, doubleVal.isFinite {
                        parsedPid = Int32(exactly: doubleVal)
                    } else {
                        parsedPid = nil
                    }
                    guard let pid = parsedPid else {
                        throw KKError("缺少必需有效整数参数 pid", code: -32602)
                    }
                    let signalUsed = try await self.killProcess(pid: pid)
                    return [
                        "status": "terminated",
                        "pid": Int(pid),
                        "signal": signalUsed
                    ] as [String: Any]
                }
            )
        ]
    }

    // MARK: - Primary Interface & 64-Bit Traffic Sampling (`exelban/stats` Absorption)

    private func resolveCachedPrimaryInterfaceLocked(nowUptime: TimeInterval) -> String? {
        if let cached = cachedPrimaryInterface, (nowUptime - cachedPrimaryInterfaceTime) < 30.0 {
            return cached
        }
        if dynamicStore == nil {
            dynamicStore = SCDynamicStoreCreate(nil, "com.kang.kktool.netports" as CFString, nil, nil)
        }
        let resolved = Self.resolvePrimaryPhysicalInterface(using: dynamicStore)
        cachedPrimaryInterface = resolved
        cachedPrimaryInterfaceTime = nowUptime
        return resolved
    }

    private func sampleTrafficTick() {
        let nowDate = Date()
        let nowUptime = ProcessInfo.processInfo.systemUptime
        let elapsed = max(0.5, nowUptime - lastSampleTime)

        // Handle midnight rollover
        let todayKey = Self.localDayKey(for: nowDate)
        if todayKey != currentDayKey {
            persistDailyTrafficLocked()
            currentDayKey = todayKey
            let loaded = loadDailyTrafficFromDB(dayKey: todayKey)
            accumulatedRx = loaded.rx
            accumulatedTx = loaded.tx
        }

        // Max realistic single-interval byte cap (100 Gbps * elapsed, matching `exelban/stats` line 325)
        let maxIntervalBytes = UInt64(12_500_000_000.0 * elapsed)
        var deltaRx: UInt64 = 0
        var deltaTx: UInt64 = 0
        var activeInterfaceLabel = ""

        var primaryCandidate = resolveCachedPrimaryInterfaceLocked(nowUptime: nowUptime)
        var primaryCounters = primaryCandidate.flatMap { Self.readInterfaceCounters(for: $0) }
        if primaryCandidate != nil && primaryCounters == nil {
            // Cached interface may have gone down; refresh SCDynamicStore immediately
            cachedPrimaryInterfaceTime = 0
            primaryCandidate = resolveCachedPrimaryInterfaceLocked(nowUptime: nowUptime)
            primaryCounters = primaryCandidate.flatMap { Self.readInterfaceCounters(for: $0) }
        }

        if let primary = primaryCandidate, let current = primaryCounters {
            // Guard against 64-bit -> 32-bit fallback phantom spike: skip this tick rather than overwriting 64-bit baseline
            if trackedPrimaryInterface == primary,
               let prev = previousPrimarySample,
               prev.is64Bit && !current.is64Bit {
                return
            }
            activeInterfaceLabel = primary
            if trackedPrimaryInterface == primary, let prev = previousPrimarySample {
                deltaRx = Self.counterDelta64(previous: prev.rx, current: current.rx, maxBytesPerInterval: maxIntervalBytes)
                deltaTx = Self.counterDelta64(previous: prev.tx, current: current.tx, maxBytesPerInterval: maxIntervalBytes)
            }
            // If primary interface changed (e.g. Wi-Fi -> Ethernet), reset baseline cleanly without spiking
            trackedPrimaryInterface = primary
            previousPrimarySample = current
            previousFallbackSamples.removeAll()
        } else {
            // Fallback to active `en*` / `pdp_ip*` physical interfaces when SCDynamicStore has no primary route
            trackedPrimaryInterface = ""
            previousPrimarySample = nil
            let currentSamples = Self.readPhysicalInterfaceCounters()
            activeInterfaceLabel = currentSamples.keys.sorted().first ?? ""
            for (iface, curr) in currentSamples {
                guard let prev = previousFallbackSamples[iface] else { continue }
                deltaRx += Self.counterDelta64(previous: prev.rx, current: curr.rx, maxBytesPerInterval: maxIntervalBytes)
                deltaTx += Self.counterDelta64(previous: prev.tx, current: curr.tx, maxBytesPerInterval: maxIntervalBytes)
            }
            previousFallbackSamples = currentSamples
        }

        lastSampleTime = nowUptime

        let rxSpeed = Double(deltaRx) / elapsed
        let txSpeed = Double(deltaTx) / elapsed
        liveRxSpeed = rxSpeed
        liveTxSpeed = txSpeed

        accumulatedRx += Int64(clamping: deltaRx)
        accumulatedTx += Int64(clamping: deltaTx)

        ticksSinceLastPersist += 1
        if ticksSinceLastPersist >= 5 {
            persistDailyTrafficLocked()
            ticksSinceLastPersist = 0
        }

        let pubRxTotal = accumulatedRx
        let pubTxTotal = accumulatedTx
        let pubIface = activeInterfaceLabel
        publishOnMain {
            self.rxBytesPerSec = rxSpeed
            self.txBytesPerSec = txSpeed
            self.todayRxBytes = pubRxTotal
            self.todayTxBytes = pubTxTotal
            if self.primaryInterfaceName != pubIface {
                self.primaryInterfaceName = pubIface
            }
        }
    }

    /// Absorbed from `exelban/stats` (`Modules/Net/readers.swift` `primaryInterface` + `physicalInterface()`):
    /// 1. Reads `State:/Network/Global/IPv4` -> `"PrimaryInterface"`.
    /// 2. When a VPN/TUN client (Surge, Clash, Tailscale, WireGuard `utun*`) hijacks `"PrimaryInterface"`,
    ///    walks `Setup:/Network/Global/IPv4` `"ServiceOrder"` -> `State:/Network/Service/<id>/IPv4` (`Router != nil`)
    ///    to resolve the underlying physical NIC (`en0`, `en7`, etc.) with zero virtual-interface double-counting!
    /// 3. Falls back to `State:/Network/Global/IPv6` or the first active `en*` interface from `getifaddrs`.
    public static func resolvePrimaryPhysicalInterface() -> String? {
        resolvePrimaryPhysicalInterface(using: nil)
    }

    private static func resolvePrimaryPhysicalInterface(using store: SCDynamicStore?) -> String? {
        if let globalIPv4 = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString) as? [String: Any],
           let primary = globalIPv4["PrimaryInterface"] as? String,
           !primary.isEmpty {
            if !isExcludedOrVirtualInterfaceName(primary) {
                return primary
            }
            if let physical = resolvePhysicalServiceInterfaceFromDynamicStore(using: store) {
                return physical
            }
        }

        if let physical = resolvePhysicalServiceInterfaceFromDynamicStore(using: store) {
            return physical
        }

        if let globalIPv6 = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv6" as CFString) as? [String: Any],
           let primary6 = globalIPv6["PrimaryInterface"] as? String,
           !primary6.isEmpty,
           !isExcludedOrVirtualInterfaceName(primary6) {
            return primary6
        }

        return fallbackActivePhysicalInterfaceFromIfaddrs()
    }

    private static func resolvePhysicalServiceInterfaceFromDynamicStore(using store: SCDynamicStore?) -> String? {
        guard let setup = SCDynamicStoreCopyValue(store, "Setup:/Network/Global/IPv4" as CFString) as? [String: Any],
              let order = setup["ServiceOrder"] as? [String] else {
            return nil
        }
        for serviceID in order {
            let key = "State:/Network/Service/\(serviceID)/IPv4" as CFString
            guard let service = SCDynamicStoreCopyValue(store, key) as? [String: Any],
                  service["Router"] != nil,
                  let ifaceName = service["InterfaceName"] as? String,
                  !ifaceName.isEmpty,
                  !isExcludedOrVirtualInterfaceName(ifaceName) else {
                continue
            }
            return ifaceName
        }
        return nil
    }

    private static func fallbackActivePhysicalInterfaceFromIfaddrs() -> String? {
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let firstAddr = ifaddrPtr else { return nil }
        defer { freeifaddrs(ifaddrPtr) }

        var cursor: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = cursor {
            let iface = current.pointee
            cursor = iface.ifa_next

            let flags = Int32(iface.ifa_flags)
            guard (flags & IFF_UP) != 0,
                  (flags & IFF_RUNNING) != 0,
                  (flags & IFF_LOOPBACK) == 0,
                  (flags & IFF_POINTOPOINT) == 0,
                  let addr = iface.ifa_addr,
                  addr.pointee.sa_family == UInt8(AF_INET) else {
                continue
            }
            let name = String(cString: iface.ifa_name)
            if isPhysicalTrafficInterface(name: name, flags: flags) {
                return name
            }
        }
        return nil
    }

    public static func isExcludedOrVirtualInterfaceName(_ name: String) -> Bool {
        let lower = name.lowercased()
        guard !lower.isEmpty else { return true }
        return excludedInterfacePrefixes.contains { lower.hasPrefix($0) }
    }

    /// Absorbed from `exelban/stats` (`getBytesInfo()`): reads native 64-bit `if_msghdr2` (`RTM_IFINFO2`)
    /// kernel counters via `sysctl(NET_RT_IFLIST2)` so >4 GB transfers never wrap at 32 bits.
    public static func readInterface64BitCounters(interfaceName: String) -> (rx: UInt64, tx: UInt64)? {
        let index = if_nametoindex(interfaceName)
        guard index != 0 else { return nil }

        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, Int32(index)]
        var size: size_t = 0
        guard sysctl(&mib, u_int(mib.count), nil, &size, nil, 0) == 0, size > 0 else { return nil }

        var allocSize = size + max(size / 4, 256)
        var buffer = [UInt8](repeating: 0, count: allocSize)
        var readSize = allocSize
        if sysctl(&mib, u_int(mib.count), &buffer, &readSize, nil, 0) != 0 {
            guard errno == ENOMEM else { return nil }
            var retrySize: size_t = 0
            guard sysctl(&mib, u_int(mib.count), nil, &retrySize, nil, 0) == 0, retrySize > 0 else { return nil }
            allocSize = retrySize + max(retrySize / 4, 256)
            buffer = [UInt8](repeating: 0, count: allocSize)
            readSize = allocSize
            guard sysctl(&mib, u_int(mib.count), &buffer, &readSize, nil, 0) == 0 else { return nil }
        }
        size = readSize

        var offset = 0
        while offset + MemoryLayout<if_msghdr>.size <= size {
            var header = if_msghdr()
            buffer.withUnsafeBytes { src in
                if let base = src.baseAddress {
                    _ = memcpy(&header, base.advanced(by: offset), MemoryLayout<if_msghdr>.size)
                }
            }
            guard header.ifm_msglen > 0 else { return nil }

            if Int32(header.ifm_type) == RTM_IFINFO2,
               offset + MemoryLayout<if_msghdr2>.size <= size {
                var header2 = if_msghdr2()
                buffer.withUnsafeBytes { src in
                    if let base = src.baseAddress {
                        _ = memcpy(&header2, base.advanced(by: offset), MemoryLayout<if_msghdr2>.size)
                    }
                }
                if UInt32(header2.ifm_index) == index {
                    let flags = Int32(header2.ifm_flags)
                    guard (flags & IFF_UP) != 0 else { return nil }
                    return (
                        rx: header2.ifm_data.ifi_ibytes,
                        tx: header2.ifm_data.ifi_obytes
                    )
                }
            }
            offset += Int(header.ifm_msglen)
        }
        return nil
    }

    private static func readInterfaceCounters(for interfaceName: String) -> InterfaceSample64? {
        if let counters64 = readInterface64BitCounters(interfaceName: interfaceName) {
            return InterfaceSample64(rx: counters64.rx, tx: counters64.tx, is64Bit: true)
        }
        let map = readPhysicalInterfaceCounters()
        return map[interfaceName]
    }

    /// Safe 64-bit byte counter delta: cleanly returns `0` on interface flap/reset (`current < previous`)
    /// or impossible reconnect spikes (`> maxBytesPerInterval`).
    public static func counterDelta64(
        previous: UInt64,
        current: UInt64,
        maxBytesPerInterval: UInt64 = 25_000_000_000
    ) -> UInt64 {
        guard current >= previous else { return 0 }
        let delta = current - previous
        return delta > maxBytesPerInterval ? 0 : delta
    }

    /// Returns true strictly for active physical network interfaces (`en*` / `pdp_ip*`),
    /// excluding `lo*`, `utun*`, `awdl*`, `llw*`, `bridge*`, `gif*`, `stf*`.
    public static func isPhysicalTrafficInterface(name: String, flags: Int32) -> Bool {
        guard !name.isEmpty else { return false }
        guard (flags & IFF_UP) != 0,
              (flags & IFF_RUNNING) != 0,
              (flags & IFF_LOOPBACK) == 0 else {
            return false
        }
        if isExcludedOrVirtualInterfaceName(name) {
            return false
        }
        let lower = name.lowercased()
        return lower.hasPrefix("en") || lower.hasPrefix("pdp_ip")
    }

    /// Reads 64-bit (falling back to `AF_LINK` `if_data`) counters strictly on active physical `en*` / `pdp_ip*` interfaces.
    private static func readPhysicalInterfaceCounters() -> [String: InterfaceSample64] {
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let firstAddr = ifaddrPtr else {
            return [:]
        }
        defer { freeifaddrs(ifaddrPtr) }

        var result: [String: InterfaceSample64] = [:]
        var cursor: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = cursor {
            let iface = current.pointee
            cursor = iface.ifa_next

            guard let addrPtr = iface.ifa_addr,
                  addrPtr.pointee.sa_family == UInt8(AF_LINK),
                  let dataPtr = iface.ifa_data else {
                continue
            }

            let name = String(cString: iface.ifa_name)
            let flags = Int32(iface.ifa_flags)
            guard isPhysicalTrafficInterface(name: name, flags: flags) else {
                continue
            }

            if let counters64 = readInterface64BitCounters(interfaceName: name) {
                result[name] = InterfaceSample64(rx: counters64.rx, tx: counters64.tx)
            } else {
                let ifData = dataPtr.assumingMemoryBound(to: if_data.self).pointee
                result[name] = InterfaceSample64(rx: UInt64(ifData.ifi_ibytes), tx: UInt64(ifData.ifi_obytes))
            }
        }
        return result
    }

    private func loadDailyTrafficFromDB(dayKey: String) -> (rx: Int64, tx: Int64) {
        guard let row = try? db.queryOne(
            "SELECT rx_bytes, tx_bytes FROM net_daily_traffic WHERE day_key = ?;",
            params: [dayKey]
        ) else {
            return (0, 0)
        }
        return (row.int64("rx_bytes") ?? 0, row.int64("tx_bytes") ?? 0)
    }

    private func persistDailyTrafficLocked() {
        guard !currentDayKey.isEmpty else { return }
        let now = Date().timeIntervalSince1970
        _ = try? db.execute(
            """
            INSERT INTO net_daily_traffic (day_key, rx_bytes, tx_bytes, updated_ts)
            VALUES (?, ?, ?, ?)
            ON CONFLICT(day_key) DO UPDATE SET
                rx_bytes = excluded.rx_bytes,
                tx_bytes = excluded.tx_bytes,
                updated_ts = excluded.updated_ts;
            """,
            params: [currentDayKey, accumulatedRx, accumulatedTx, now]
        )
    }

    private func currentTrafficSnapshot() -> (
        dayKey: String,
        primaryInterface: String,
        rxSpeed: Double,
        txSpeed: Double,
        todayRx: Int64,
        todayTx: Int64
    ) {
        runOnPollQueueSync {
            let primary = trackedPrimaryInterface.isEmpty
                ? (Self.resolvePrimaryPhysicalInterface() ?? "")
                : trackedPrimaryInterface
            return (currentDayKey, primary, liveRxSpeed, liveTxSpeed, accumulatedRx, accumulatedTx)
        }
    }

    public func queryDailyTraffic(days: Int = 7) -> [NetDailyTrafficRecord] {
        let count = max(1, days)
        let cal = Calendar.current
        let now = Date()
        var keys: [String] = []
        for offset in stride(from: count - 1, through: 0, by: -1) {
            if let d = cal.date(byAdding: .day, value: -offset, to: now) {
                keys.append(Self.localDayKey(for: d))
            }
        }
        guard let first = keys.first, let last = keys.last else { return [] }
        let rows = (try? db.query(
            """
            SELECT day_key, rx_bytes, tx_bytes
            FROM net_daily_traffic
            WHERE day_key >= ? AND day_key <= ?
            ORDER BY day_key ASC;
            """,
            params: [first, last]
        )) ?? []

        var map: [String: (Int64, Int64)] = [:]
        for row in rows {
            if let dk = row.string("day_key") {
                map[dk] = (row.int64("rx_bytes") ?? 0, row.int64("tx_bytes") ?? 0)
            }
        }

        let live = currentTrafficSnapshot()
        map[live.dayKey] = (live.todayRx, live.todayTx)

        return keys.map { dk in
            let vals = map[dk] ?? (0, 0)
            return NetDailyTrafficRecord(dayKey: dk, rxBytes: vals.0, txBytes: vals.1)
        }
    }

    // MARK: - On-Demand Listening Ports Inspector (`productdevbook/port-killer` Absorption)

    public func refreshListeningPorts() {
        publishOnMain {
            self.isLoadingPorts = true
            self.lastPortsError = nil
        }

        Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            do {
                let ports = try await self.fetchListeningPorts()
                self.publishOnMain {
                    self.listeningPorts = ports
                    self.isLoadingPorts = false
                    self.lastPortsError = nil
                }
            } catch {
                self.publishOnMain {
                    self.isLoadingPorts = false
                    self.lastPortsError = error.localizedDescription
                }
            }
        }
    }

    /// Concurrently drains both stdout & stderr pipes BEFORE `waitUntilExit()` (wrapped in `autoreleasepool`
    /// per `productdevbook/port-killer` `PortScanner.swift`) so `lsof` output >64KB can never deadlock or leak bridged Data.
    /// Coalesces overlapping calls and enforces a 5-second timeout.
    public func fetchListeningPorts() async throws -> [ListeningPortInfo] {
        let task: Task<[ListeningPortInfo], Error> = {
            portsFetchLock.lock()
            defer { portsFetchLock.unlock() }
            if let existing = inFlightPortsTask {
                return existing
            }
            let created = Task.detached(priority: .utility) { [weak self] () throws -> [ListeningPortInfo] in
                defer {
                    self?.clearInFlightPortsTask()
                }
                return try await Self.runLsofListeningPorts(timeoutSeconds: 5.0)
            }
            inFlightPortsTask = created
            return created
        }()
        return try await task.value
    }

    private func clearInFlightPortsTask() {
        portsFetchLock.withLock {
            inFlightPortsTask = nil
        }
    }

    private static func runLsofListeningPorts(timeoutSeconds: TimeInterval) async throws -> [ListeningPortInfo] {
        let output: String = try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                autoreleasepool {
                    let proc = Process()
                    proc.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
                    proc.arguments = ["-nP", "+c", "0", "-iTCP", "-sTCP:LISTEN", "-F", "pcLn"]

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
                        continuation.resume(throwing: KKError("无法运行 lsof 扫描端口：\(error.localizedDescription)"))
                        return
                    }

                    let stateLock = NSLock()
                    var didTimeout = false
                    let timeoutWork = DispatchWorkItem {
                        stateLock.lock()
                        didTimeout = true
                        stateLock.unlock()
                        if proc.isRunning {
                            proc.terminate()
                            let pid = proc.processIdentifier
                            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.3) {
                                if proc.isRunning && pid > 0 {
                                    _ = Darwin.kill(pid, SIGKILL)
                                }
                            }
                        }
                    }
                    DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeoutSeconds, execute: timeoutWork)

                    var outData = Data()
                    let drainGroup = DispatchGroup()

                    drainGroup.enter()
                    DispatchQueue.global(qos: .utility).async {
                        outData = outPipe.fileHandleForReading.readDataToEndOfFile()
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
                    timeoutWork.cancel()
                    drainGroup.wait()

                    stateLock.lock()
                    let timedOut = didTimeout
                    stateLock.unlock()

                    if timedOut {
                        continuation.resume(throwing: KKError("扫描监听端口超时（\(Int(timeoutSeconds)) 秒）"))
                        return
                    }

                    let text = String(decoding: outData, as: UTF8.self)
                    continuation.resume(returning: text)
                }
            }
        }
        return Self.parseLsofFieldOutput(output)
    }

    // MARK: - Pure C Syscall Process Inspection (`proc_pidpath`, `KERN_PROCARGS2`, `PROC_PIDVNODEPATHINFO`)

    /// Resolves the full binary executable path for `pid` via Darwin C `proc_pidpath` (`<libproc.h>`), zero subprocesses.
    public static func executablePath(for pid: Int32) -> String {
        guard pid > 0 else { return "" }
        var pathBuffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let len = proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count))
        guard len > 0 else { return "" }
        return String(cString: pathBuffer)
    }

    /// Reads `argv` command line directly from the kernel via `sysctl(KERN_PROCARGS2)`
    /// (absorbed from `productdevbook/port-killer` `PortScanner.commandLine(for:)`).
    public static func processCommandLine(for pid: Int32) -> String {
        guard pid > 0 else { return "" }
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size: Int = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0,
              size > MemoryLayout<Int32>.size,
              size <= 262_144 else {
            return ""
        }

        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return "" }

        let argc = buffer.withUnsafeBytes { $0.load(as: Int32.self) }
        guard argc > 0 else { return "" }

        var pos = MemoryLayout<Int32>.size
        while pos < size && buffer[pos] != 0 { pos += 1 }
        while pos < size && buffer[pos] == 0 { pos += 1 }

        let maxArgs = min(argc, 32)
        var args: [String] = []
        args.reserveCapacity(Int(maxArgs))
        var collected: Int32 = 0

        while pos < size && collected < maxArgs {
            let start = pos
            while pos < size && buffer[pos] != 0 { pos += 1 }
            if pos > start {
                args.append(String(decoding: buffer[start..<pos], as: UTF8.self))
            }
            pos += 1
            collected += 1
        }
        return args.joined(separator: " ")
    }

    /// Reads current working directory via `proc_pidinfo(PROC_PIDVNODEPATHINFO)`
    /// (absorbed from `productdevbook/port-killer` `PortScanner+WorkingDirectory.swift`).
    public static func processWorkingDirectory(for pid: Int32) -> String {
        guard pid > 0 else { return "" }
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.stride)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else {
            return ""
        }
        let path = withUnsafeBytes(of: info.pvi_cdir.vip_path) { raw in
            String(decoding: raw.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
        return path
    }

    /// Reads parent PID, parent process name, and owner username via `sysctl(KERN_PROC_PID)` + thread-safe `getpwuid_r`.
    public static func processLineageAndUser(for pid: Int32) -> (parentPID: Int32, parentName: String, user: String) {
        guard pid > 0 else { return (0, "", "") }
        var kinfo = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &kinfo, &size, nil, 0) == 0, size > 0 else {
            return (0, "", "")
        }

        let ppid = kinfo.kp_eproc.e_ppid
        let uid = kinfo.kp_eproc.e_ucred.cr_uid
        let user = usernameForUID(uid)

        var parentName = ""
        if ppid > 0 {
            let parentPath = executablePath(for: ppid)
            if !parentPath.isEmpty {
                parentName = URL(fileURLWithPath: parentPath).lastPathComponent
            } else if ppid == 1 {
                parentName = "launchd"
            } else {
                var pkinfo = kinfo_proc()
                var psize = MemoryLayout<kinfo_proc>.stride
                var pmib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, ppid]
                if sysctl(&pmib, 4, &pkinfo, &psize, nil, 0) == 0, psize > 0 {
                    parentName = withUnsafeBytes(of: pkinfo.kp_proc.p_comm) { buf in
                        String(decoding: buf.prefix(while: { $0 != 0 }), as: UTF8.self)
                    }
                }
            }
        }
        return (ppid, parentName, user)
    }

    private static func usernameForUID(_ uid: uid_t) -> String {
        var pwd = passwd()
        var resultPtr: UnsafeMutablePointer<passwd>?
        let bufLen = max(1024, Int(sysconf(_SC_GETPW_R_SIZE_MAX)))
        var buffer = [CChar](repeating: 0, count: bufLen)
        if getpwuid_r(uid, &pwd, &buffer, buffer.count, &resultPtr) == 0,
           let res = resultPtr,
           let namePtr = res.pointee.pw_name {
            return String(cString: namePtr)
        }
        return "\(uid)"
    }

    /// Smart process category classifier combining `productdevbook/port-killer`'s `ProcessType.detect`
    /// with macOS system daemon awareness (`ControlCenter` AirPlay `:5000`/`:7000`) and AI/MCP tooling detection.
    public static func classifyProcess(
        pid: Int32 = 0,
        processName: String,
        port: Int,
        executablePath: String = "",
        commandLine: String = ""
    ) -> PortProcessCategory {
        let name = processName.lowercased()
        let path = executablePath.lowercased()
        let cmd = commandLine.lowercased()
        let combined = "\(name) \(path) \(cmd)"

        // 1. macOS core system daemons first (prevents ControlCenter AirPlay :5000/:7000 from falsely matching Web/Flask)
        let systemDaemons = [
            "controlcenter", "rapportd", "sharingd", "launchd", "mdnsresponder",
            "airplayxpchelper", "wifiagent", "usereventagent", "identityservicesd",
            "apsd", "remoted", "bluetoothd", "cupsd", "kerneleventagent", "windowserver",
            "logd", "configd", "symptomsd", "familycontrols"
        ]
        if systemDaemons.contains(where: { name == $0 || name.hasPrefix($0) })
            || path.hasPrefix("/system/library/")
            || path.hasPrefix("/usr/libexec/") {
            return .systemOther
        }

        // 2. AI / MCP servers & local LLM runtimes
        if (pid > 0 && pid == ProcessInfo.processInfo.processIdentifier) || port == 18220 || port == 11434 {
            return .aiMCP
        }
        let aiTokens = [
            "kktool", "mcp", "ollama", "lmstudio", "lm-studio", "llama-server", "llama.cpp",
            "vllm", "mlx_lm", "open-webui", "litellm", "dify", "antigravity", "cursor",
            "claude", "codex", "deepseek", "chatgpt", "trae", "windsurf", "qdrant", "milvus", "chromadb"
        ]
        if aiTokens.contains(where: { combined.contains($0) }) {
            return .aiMCP
        }

        // 3. Databases & caches
        let dbTokens = [
            "postgres", "postmaster", "mysqld", "mysql", "mariadbd", "mariadb",
            "redis", "valkey", "mongod", "mongos", "cockroach", "clickhouse",
            "influxd", "memcached", "neo4j", "minio", "etcd", "elasticsearch"
        ]
        if dbTokens.contains(where: { name.contains($0) || path.contains("/" + $0) })
            || [3306, 5432, 6379, 27017].contains(port) {
            return .database
        }

        // 4. Web servers & Frontend dev servers
        let webServers = [
            "nginx", "caddy", "httpd", "apache", "traefik", "lighttpd",
            "vite", "webpack", "esbuild", "turbopack", "next-server", "nuxt", "astro", "bun", "deno"
        ]
        if webServers.contains(where: { name.contains($0) }) {
            return .webFrontend
        }
        let webCmdKeywords = [
            "vite", "next ", "/next", "nuxt", "astro", "webpack", "react-scripts",
            "http.server", "live-server", "uvicorn", "gunicorn", "flask", "fastapi", "storybook"
        ]
        if webCmdKeywords.contains(where: { cmd.contains($0) }) {
            return .webFrontend
        }
        let classicWebPorts: Set<Int> = [
            80, 443, 3000, 3001, 3002, 4173, 4200, 4321, 5173, 5174, 5175, 8000, 8080, 8081, 8888
        ]
        let webRuntimes = ["node", "python", "python3", "ruby", "php", "go", "java", "bun", "deno"]
        if classicWebPorts.contains(port) && webRuntimes.contains(where: { name.hasPrefix($0) }) {
            return .webFrontend
        }

        // 5. Development services, runtimes, containers & developer proxies
        let devTokens = [
            "node", "npm", "pnpm", "yarn", "python", "ruby", "php", "java", "gradle",
            "go", "cargo", "rustc", "swift", "dotnet", "beam.smp", "elixir",
            "docker", "com.docker", "orbstack", "colima", "kubectl", "cloudflared",
            "ngrok", "frpc", "surge", "clash", "mihomo", "sing-box", "xray", "privoxy",
            "code", "zed", "jetbrains", "xcode", "git"
        ]
        if devTokens.contains(where: { name.contains($0) || path.contains($0) })
            || path.hasPrefix("/opt/homebrew/")
            || path.hasPrefix("/usr/local/")
            || path.hasPrefix("/users/")
            || path.hasPrefix("/applications/") {
            return .devService
        }

        return .systemOther
    }

    /// Decode `lsof` `\xHH` hex-escaped UTF-8 byte sequences (e.g. `\xe4\xb8\xad` -> `"中"`, `\x20` -> `" "`).
    public static func decodeLsofEscaped(_ raw: String) -> String {
        guard raw.contains("\\") else { return raw }
        let bytes = Array(raw.utf8)
        var decoded: [UInt8] = []
        decoded.reserveCapacity(bytes.count)

        var i = 0
        while i < bytes.count {
            if bytes[i] == 0x5C /* '\' */, i + 1 < bytes.count {
                let next = bytes[i + 1]
                if (next == 0x78 || next == 0x58) /* 'x' / 'X' */,
                   i + 3 < bytes.count,
                   let hi = hexNibble(bytes[i + 2]),
                   let lo = hexNibble(bytes[i + 3]) {
                    decoded.append((hi << 4) | lo)
                    i += 4
                    continue
                } else if next == 0x5C /* '\\' */ {
                    decoded.append(0x5C)
                    i += 2
                    continue
                } else if next == 0x6E /* '\n' */ {
                    decoded.append(0x0A)
                    i += 2
                    continue
                } else if next == 0x72 /* '\r' */ {
                    decoded.append(0x0D)
                    i += 2
                    continue
                } else if next == 0x74 /* '\t' */ {
                    decoded.append(0x09)
                    i += 2
                    continue
                }
            }
            decoded.append(bytes[i])
            i += 1
        }

        var str = String(decoding: decoded, as: UTF8.self)
        while str.hasSuffix("\u{FFFD}") {
            str.removeLast()
        }
        return str
    }

    private static func hexNibble(_ ascii: UInt8) -> UInt8? {
        switch ascii {
        case 0x30...0x39: return ascii - 0x30
        case 0x41...0x46: return ascii - 0x41 + 10
        case 0x61...0x66: return ascii - 0x61 + 10
        default: return nil
        }
    }

    private struct EnrichedProcessMeta {
        let execPath: String
        let commandLine: String
        let workingDir: String
        let user: String
        let parentPID: Int32
        let parentName: String
    }

    /// Parse `lsof -nP +c 0 -iTCP -sTCP:LISTEN -F pcLn` (or `-F pcn`) output into deduplicated, enriched `ListeningPortInfo` items.
    public static func parseLsofFieldOutput(_ output: String, enrichMetadata: Bool = true) -> [ListeningPortInfo] {
        struct RawEntry {
            let pid: Int32
            let processName: String
            let loginUser: String
            let port: Int
            let address: String
        }

        var rawEntries: [RawEntry] = []
        var seen: Set<String> = []

        var currentPid: Int32 = 0
        var currentCommand: String = ""
        var currentLoginUser: String = ""

        for rawLine in output.components(separatedBy: .newlines) {
            guard let tag = rawLine.first else { continue }
            let value = String(rawLine.dropFirst())
            switch tag {
            case "p":
                currentPid = Int32(value) ?? 0
                currentCommand = ""
                currentLoginUser = ""
            case "c":
                currentCommand = decodeLsofEscaped(value)
            case "L":
                currentLoginUser = decodeLsofEscaped(value)
            case "n":
                guard currentPid > 0 else { continue }
                let trimmed = value.replacingOccurrences(of: " (LISTEN)", with: "").trimmingCharacters(in: .whitespaces)
                guard let colonIdx = trimmed.lastIndex(of: ":") else { continue }
                let addressPart = String(trimmed[..<colonIdx])
                let portStr = String(trimmed[trimmed.index(after: colonIdx)...])
                guard let port = Int(portStr), port > 0 else { continue }

                let dedupKey = "\(currentPid)-\(addressPart)-\(port)"
                if seen.insert(dedupKey).inserted {
                    rawEntries.append(RawEntry(
                        pid: currentPid,
                        processName: currentCommand.isEmpty ? "unknown" : currentCommand,
                        loginUser: currentLoginUser,
                        port: port,
                        address: addressPart
                    ))
                }
            default:
                continue
            }
        }

        // Batch-enrich per unique PID once (exact `PortKiller` O(unique_pids) syscall optimization)
        var pidMetaCache: [Int32: EnrichedProcessMeta] = [:]
        if enrichMetadata {
            let uniquePIDs = Set(rawEntries.map(\.pid))
            pidMetaCache.reserveCapacity(uniquePIDs.count)
            for pid in uniquePIDs {
                let execPath = executablePath(for: pid)
                let cmdLine = processCommandLine(for: pid)
                let cwd = processWorkingDirectory(for: pid)
                let lineage = processLineageAndUser(for: pid)
                pidMetaCache[pid] = EnrichedProcessMeta(
                    execPath: execPath,
                    commandLine: cmdLine,
                    workingDir: cwd,
                    user: lineage.user,
                    parentPID: lineage.parentPID,
                    parentName: lineage.parentName
                )
            }
        }

        let results: [ListeningPortInfo] = rawEntries.map { raw in
            let meta = pidMetaCache[raw.pid]
            let execPath = meta?.execPath ?? ""
            let cmdLine = meta?.commandLine ?? ""
            let cwd = meta?.workingDir ?? ""
            let user = !raw.loginUser.isEmpty ? raw.loginUser : (meta?.user ?? "")
            let ppid = meta?.parentPID ?? 0
            let pname = meta?.parentName ?? ""
            let cat = classifyProcess(
                pid: raw.pid,
                processName: raw.processName,
                port: raw.port,
                executablePath: execPath,
                commandLine: cmdLine
            )
            return ListeningPortInfo(
                pid: raw.pid,
                processName: raw.processName,
                port: raw.port,
                address: raw.address,
                executablePath: execPath,
                commandLine: cmdLine,
                workingDirectory: cwd,
                user: user,
                parentPID: ppid,
                parentName: pname,
                category: cat
            )
        }

        return results.sorted { lhs, rhs in
            if lhs.port != rhs.port { return lhs.port < rhs.port }
            return lhs.pid < rhs.pid
        }
    }

    /// Safely terminate a process by PID (`SIGTERM`, then `SIGKILL` fallback after 1.5s). Refuses PID <= 1 or own PID.
    @discardableResult
    public func killProcess(pid: Int32) async throws -> String {
        let ownPid = ProcessInfo.processInfo.processIdentifier
        guard pid > 1 else {
            throw KKError("拒绝终止系统核心进程 (PID \(pid))")
        }
        guard pid != ownPid else {
            throw KKError("拒绝终止 kkTools 自身进程 (PID \(pid))")
        }

        var currentPorts: [ListeningPortInfo] = await MainActor.run { self.listeningPorts }
        if currentPorts.isEmpty {
            let fetched = try await fetchListeningPorts()
            await MainActor.run { self.listeningPorts = fetched }
            currentPorts = fetched
        }
        guard currentPorts.contains(where: { $0.pid == pid }) else {
            throw KKError("拒绝终止非监听端口进程 (PID \(pid))")
        }

        if Darwin.kill(pid, SIGTERM) != 0 {
            let err = errno
            if err == ESRCH {
                throw KKError("进程 PID \(pid) 已不存在")
            } else if err == EPERM {
                throw KKError("权限不足，无法终止进程 PID \(pid)")
            } else {
                throw KKError("发送 SIGTERM 到 PID \(pid) 失败：\(String(cString: strerror(err)))")
            }
        }

        // Wait up to 1.5s for graceful shutdown before SIGKILL fallback
        for _ in 0..<15 {
            try? await Task.sleep(nanoseconds: 100_000_000)
            if Darwin.kill(pid, 0) != 0 && errno == ESRCH {
                return "SIGTERM"
            }
        }

        if Darwin.kill(pid, SIGKILL) != 0 {
            let err = errno
            if err == ESRCH {
                return "SIGTERM"
            }
            throw KKError("发送 SIGKILL 到 PID \(pid) 失败：\(String(cString: strerror(err)))")
        }
        return "SIGKILL"
    }

    // MARK: - Formatting Helpers

    public static func formatSpeed(_ bytesPerSec: Double) -> String {
        let val = max(0, bytesPerSec)
        if val >= 1024 * 1024 * 1024 {
            return String(format: "%.2f GB/s", val / (1024 * 1024 * 1024))
        } else if val >= 1024 * 1024 {
            return String(format: "%.1f MB/s", val / (1024 * 1024))
        } else if val >= 1024 {
            return String(format: "%.0f KB/s", val / 1024)
        }
        return String(format: "%.0f B/s", val)
    }

    public static func formatBytes(_ bytes: Int64) -> String {
        let val = Double(max(0, bytes))
        if val >= 1024 * 1024 * 1024 {
            return String(format: "%.2f GB", val / (1024 * 1024 * 1024))
        } else if val >= 1024 * 1024 {
            return String(format: "%.1f MB", val / (1024 * 1024))
        } else if val >= 1024 {
            return String(format: "%.0f KB", val / 1024)
        }
        return "\(max(0, bytes)) B"
    }

    private static func localDayKey(for date: Date) -> String {
        let comps = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", comps.year ?? 1970, comps.month ?? 1, comps.day ?? 1)
    }

    private func runOnPollQueueSync<T>(_ block: () -> T) -> T {
        if DispatchQueue.getSpecific(key: Self.pollQueueKey) != nil {
            return block()
        }
        return pollQueue.sync(execute: block)
    }

    private func publishOnMain(_ block: @escaping () -> Void) {
        if Thread.isMainThread {
            block()
        } else {
            DispatchQueue.main.async(execute: block)
        }
    }
}
