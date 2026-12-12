import Foundation
import CoreFoundation
import Network

/// Lightweight native Swift MCP (Model Context Protocol) server bound strictly to `127.0.0.1`.
/// Supports Streamable HTTP (`POST /mcp`), SSE (`GET /sse` + `POST /messages`), and `GET /health`.
@MainActor
public final class MCPServer: ObservableObject {
    public static let shared = MCPServer()

    public nonisolated static let maxBodyBytes = 4 * 1024 * 1024
    public nonisolated static let maxHeaderBytes = 64 * 1024
    public nonisolated static let maxActiveConnections = 64
    public nonisolated static let maxSSEClients = 16
    public nonisolated static let maxBatchSize = 64
    public nonisolated static let readTimeoutSeconds: TimeInterval = 15

    @Published public private(set) var isRunning: Bool = false
    @Published public private(set) var port: Int = 18220
    @Published public private(set) var lastError: String?
    @Published public private(set) var activeSSEClients: Int = 0
    @Published public private(set) var requestCount: Int = 0

    public struct HTTPRequest: Sendable {
        public let method: String
        public let path: String
        public let queryItems: [String: String]
        public let headers: [String: String]
        public let body: Data
    }

    public enum HTTPParseResult: Sendable {
        case incomplete
        case ok(HTTPRequest)
        case error(status: String, message: String)
    }

    private struct RegisteredTool {
        let moduleId: String
        let tool: KKMCPTool
    }

    private let ioQueue = DispatchQueue(label: "com.kang.kktool.mcp", qos: .utility)
    private let stateLock = NSLock()
    private nonisolated(unsafe) var toolsByName: [String: RegisteredTool] = [:]
    private nonisolated(unsafe) var orderedToolNames: [String] = []
    private nonisolated(unsafe) var settingsProvider: (() -> SettingsSnapshot)?

    private nonisolated(unsafe) var listener: NWListener?
    private nonisolated(unsafe) var activeConnections: [ObjectIdentifier: NWConnection] = [:]
    private nonisolated(unsafe) var readTimeoutTimers: [ObjectIdentifier: DispatchSourceTimer] = [:]
    private nonisolated(unsafe) var sseClients: [String: NWConnection] = [:]
    private nonisolated(unsafe) var keepaliveTimer: DispatchSourceTimer?

    public init() {}

    public func configure(settings: SettingsStore) {
        stateLock.lock()
        settingsProvider = { settings.snapshot() }
        stateLock.unlock()
    }

    /// Replace the active tool catalog from currently registered modules.
    public func syncTools(from modules: [any KKModule]) {
        stateLock.lock()
        toolsByName.removeAll()
        orderedToolNames.removeAll()
        for mod in modules {
            for tool in mod.mcpTools {
                toolsByName[tool.name] = RegisteredTool(moduleId: mod.id, tool: tool)
                orderedToolNames.append(tool.name)
            }
        }
        stateLock.unlock()
    }

    /// Start listening on `127.0.0.1:<port>`.
    public func start(port: Int) {
        stop()
        guard port > 1023 && port <= 65535 else {
            lastError = "Invalid MCP port: \(port)"
            return
        }
        guard let nwPort = NWEndpoint.Port(rawValue: UInt16(port)) else {
            lastError = "Invalid port number: \(port)"
            return
        }

        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = NWEndpoint.hostPort(
            host: .ipv4(.loopback),
            port: nwPort
        )

        do {
            let newListener = try NWListener(using: params)
            newListener.stateUpdateHandler = { [weak self, weak newListener] state in
                guard let self, let currentListener = newListener, self.listener === currentListener else { return }
                Task { @MainActor in
                    switch state {
                    case .ready:
                        self.isRunning = true
                        self.port = port
                        self.lastError = nil
                    case .failed(let err):
                        self.isRunning = false
                        self.lastError = err.localizedDescription
                    case .cancelled:
                        self.isRunning = false
                    default:
                        break
                    }
                }
            }
            newListener.newConnectionHandler = { [weak self] conn in
                self?.handleNewConnection(conn)
            }
            ioQueue.sync {
                listener = newListener
            }
            self.port = port
            self.lastError = nil
            newListener.start(queue: ioQueue)
        } catch {
            self.isRunning = false
            self.lastError = error.localizedDescription
        }
    }

    /// Stop listening and close all active HTTP and SSE connections.
    public func stop() {
        ioQueue.sync {
            keepaliveTimer?.cancel()
            keepaliveTimer = nil
            listener?.cancel()
            listener = nil
            for (_, timer) in readTimeoutTimers {
                timer.cancel()
            }
            readTimeoutTimers.removeAll()
            for (_, conn) in activeConnections {
                conn.cancel()
            }
            activeConnections.removeAll()
            for (_, conn) in sseClients {
                conn.cancel()
            }
            sseClients.removeAll()
        }
        isRunning = false
        activeSSEClients = 0
    }

    // MARK: - HTTP Connection Handling

    private nonisolated func handleNewConnection(_ conn: NWConnection) {
        guard activeConnections.count < Self.maxActiveConnections else {
            conn.cancel()
            return
        }
        let connID = ObjectIdentifier(conn)
        activeConnections[connID] = conn

        conn.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                self?.cleanupConnection(connID)
            default:
                break
            }
        }

        let timer = DispatchSource.makeTimerSource(queue: ioQueue)
        timer.schedule(deadline: .now() + Self.readTimeoutSeconds)
        timer.setEventHandler { [weak self] in
            self?.cancelReadTimeout(connID)
            self?.activeConnections.removeValue(forKey: connID)
            conn.cancel()
        }
        readTimeoutTimers[connID] = timer
        timer.resume()

        conn.start(queue: ioQueue)
        receiveHTTPRequest(on: conn, connID: connID, buffer: Data())
    }

    private nonisolated func cancelReadTimeout(_ connID: ObjectIdentifier) {
        if let timer = readTimeoutTimers.removeValue(forKey: connID) {
            timer.cancel()
        }
    }

    private nonisolated func cleanupConnection(_ connID: ObjectIdentifier) {
        ioQueue.async { [weak self] in
            guard let self else { return }
            self.cancelReadTimeout(connID)
            self.activeConnections.removeValue(forKey: connID)
        }
    }

    private nonisolated func receiveHTTPRequest(on conn: NWConnection, connID: ObjectIdentifier, buffer: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else {
                conn.cancel()
                return
            }
            if error != nil {
                self.cancelReadTimeout(connID)
                self.activeConnections.removeValue(forKey: connID)
                conn.cancel()
                return
            }
            var acc = buffer
            if let chunk = data, !chunk.isEmpty {
                acc.append(chunk)
            }

            switch Self.parseHTTPRequest(from: acc) {
            case .ok(let parsed):
                self.cancelReadTimeout(connID)
                self.routeHTTPRequest(parsed, on: conn, connID: connID)
                return

            case .error(let status, let message):
                self.cancelReadTimeout(connID)
                let errBody = self.serializeJSON(["error": message])
                self.sendHTTPResponse(
                    on: conn,
                    status: status,
                    contentType: "application/json; charset=utf-8",
                    body: errBody
                )
                return

            case .incomplete:
                if acc.count > Self.maxBodyBytes + Self.maxHeaderBytes {
                    self.cancelReadTimeout(connID)
                    let errBody = self.serializeJSON(["error": "Payload Too Large"])
                    self.sendHTTPResponse(
                        on: conn,
                        status: "413 Payload Too Large",
                        contentType: "application/json; charset=utf-8",
                        body: errBody
                    )
                    return
                }
                if isComplete {
                    self.cancelReadTimeout(connID)
                    if !acc.isEmpty {
                        let errBody = self.serializeJSON(["error": "Incomplete HTTP request"])
                        self.sendHTTPResponse(
                            on: conn,
                            status: "400 Bad Request",
                            contentType: "application/json; charset=utf-8",
                            body: errBody
                        )
                    } else {
                        self.activeConnections.removeValue(forKey: connID)
                        conn.cancel()
                    }
                    return
                }
                self.receiveHTTPRequest(on: conn, connID: connID, buffer: acc)
            }
        }
    }

    /// Safely parses an HTTP/1.1 request, validating `Content-Length` bounds (`0...4MB`) before
    /// any integer arithmetic and supporting `Transfer-Encoding: chunked`.
    public nonisolated static func parseHTTPRequest(from data: Data) -> HTTPParseResult {
        let separator = Data("\r\n\r\n".utf8)
        guard let headerRange = data.range(of: separator) else {
            if data.count > maxHeaderBytes {
                return .error(status: "431 Request Header Fields Too Large", message: "Request headers exceed 64KB")
            }
            return .incomplete
        }

        if headerRange.lowerBound > maxHeaderBytes {
            return .error(status: "431 Request Header Fields Too Large", message: "Request headers exceed 64KB")
        }

        let headerData = data.subdata(in: 0..<headerRange.lowerBound)
        guard let headerStr = String(data: headerData, encoding: .utf8) else {
            return .error(status: "400 Bad Request", message: "Invalid UTF-8 in HTTP headers")
        }
        let lines = headerStr.components(separatedBy: "\r\n")
        guard let requestLine = lines.first, !requestLine.isEmpty else {
            return .error(status: "400 Bad Request", message: "Empty request line")
        }
        let parts = requestLine.split(separator: " ", maxSplits: 2).map(String.init)
        guard parts.count >= 2 else {
            return .error(status: "400 Bad Request", message: "Malformed request line")
        }

        let method = parts[0].uppercased()
        let rawTarget = parts[1]
        var headers: [String: String] = [:]
        for line in lines.dropFirst() where !line.isEmpty {
            guard let colonIdx = line.firstIndex(of: ":") else {
                return .error(status: "400 Bad Request", message: "Malformed header line")
            }
            let key = line[..<colonIdx].trimmingCharacters(in: .whitespaces).lowercased()
            let val = line[line.index(after: colonIdx)...].trimmingCharacters(in: .whitespaces)
            headers[key] = val
        }

        let bodyStart = headerRange.upperBound
        var body = Data()
        var parseWithContentLength = true

        if let rawTE = headers["transfer-encoding"]?.lowercased() {
            let encodings = rawTE.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            if encodings.contains("chunked") {
                parseWithContentLength = false
                switch decodeChunkedBody(from: data, startOffset: bodyStart) {
                case .incomplete:
                    return .incomplete
                case .error(let status, let msg):
                    return .error(status: status, message: msg)
                case .ok(let decoded):
                    body = decoded
                }
            } else if encodings == ["identity"] {
                parseWithContentLength = true
            } else {
                return .error(status: "400 Bad Request", message: "Unsupported Transfer-Encoding")
            }
        }

        if parseWithContentLength {
            if let rawCL = headers["content-length"] {
                let trimmedCL = rawCL.trimmingCharacters(in: .whitespaces)
                if trimmedCL.isEmpty || trimmedCL.hasPrefix("-") {
                    return .error(status: "400 Bad Request", message: "Invalid Content-Length")
                }
                guard trimmedCL.allSatisfy({ $0.isASCII && $0.isNumber }) else {
                    return .error(status: "400 Bad Request", message: "Malformed Content-Length")
                }
                guard let cl64 = UInt64(trimmedCL), cl64 <= UInt64(maxBodyBytes) else {
                    return .error(status: "413 Payload Too Large", message: "Content-Length exceeds 4MB limit")
                }
                let contentLength = Int(cl64)
                // Safe arithmetic: 0 <= bodyStart <= 64KB+4 and 0 <= contentLength <= 4MB
                let requiredEnd = bodyStart + contentLength
                guard data.count >= requiredEnd else {
                    return .incomplete
                }
                body = data.subdata(in: bodyStart..<requiredEnd)
            } else {
                body = Data()
            }
        }

        var path = rawTarget
        var queryItems: [String: String] = [:]
        if let qIdx = rawTarget.firstIndex(of: "?") {
            path = String(rawTarget[..<qIdx])
            let queryStr = String(rawTarget[rawTarget.index(after: qIdx)...])
            for pair in queryStr.split(separator: "&") {
                let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
                if kv.count == 2 {
                    let k = kv[0].removingPercentEncoding ?? kv[0]
                    let v = kv[1].removingPercentEncoding ?? kv[1]
                    queryItems[k] = v
                }
            }
        }

        return .ok(HTTPRequest(
            method: method,
            path: path,
            queryItems: queryItems,
            headers: headers,
            body: body
        ))
    }

    private enum ChunkedDecodeResult {
        case incomplete
        case ok(Data)
        case error(status: String, message: String)
    }

    private nonisolated static func decodeChunkedBody(from data: Data, startOffset: Int) -> ChunkedDecodeResult {
        let crlf = Data("\r\n".utf8)
        let doubleCRLF = Data("\r\n\r\n".utf8)
        var cursor = startOffset
        var out = Data()

        while true {
            guard let lineEnd = data.range(of: crlf, in: cursor..<data.count) else {
                if data.count - cursor > 1024 {
                    return .error(status: "400 Bad Request", message: "Malformed chunk size line")
                }
                return .incomplete
            }
            let sizeLineData = data.subdata(in: cursor..<lineEnd.lowerBound)
            guard let sizeLine = String(data: sizeLineData, encoding: .ascii) else {
                return .error(status: "400 Bad Request", message: "Invalid chunk header")
            }
            let hexPart = sizeLine.split(separator: ";", maxSplits: 1).first
                .map { String($0).trimmingCharacters(in: .whitespaces) } ?? ""
            guard !hexPart.isEmpty,
                  hexPart.allSatisfy({ $0.isASCII && $0.isHexDigit }) else {
                return .error(status: "400 Bad Request", message: "Invalid hexadecimal chunk size")
            }
            guard let chunkLen64 = UInt64(hexPart, radix: 16),
                  chunkLen64 <= UInt64(maxBodyBytes) else {
                return .error(status: "413 Payload Too Large", message: "Chunk size exceeds 4MB limit")
            }
            let chunkLen = Int(chunkLen64)
            if out.count + chunkLen > maxBodyBytes {
                return .error(status: "413 Payload Too Large", message: "Chunked body exceeds 4MB limit")
            }

            if chunkLen == 0 {
                let afterZero = lineEnd.upperBound
                if data.count >= afterZero + 2,
                   data.subdata(in: afterZero..<(afterZero + 2)) == crlf {
                    return .ok(out)
                }
                if data.range(of: doubleCRLF, in: lineEnd.lowerBound..<data.count) != nil {
                    return .ok(out)
                }
                if data.count - afterZero > maxHeaderBytes {
                    return .error(status: "400 Bad Request", message: "Oversized chunk trailers")
                }
                return .incomplete
            }

            let chunkDataStart = lineEnd.upperBound
            let chunkDataEnd = chunkDataStart + chunkLen
            let chunkEnd = chunkDataEnd + 2
            guard data.count >= chunkEnd else {
                return .incomplete
            }
            guard data.subdata(in: chunkDataEnd..<chunkEnd) == crlf else {
                return .error(status: "400 Bad Request", message: "Missing CRLF after chunk payload")
            }
            out.append(data.subdata(in: chunkDataStart..<chunkDataEnd))
            cursor = chunkEnd
        }
    }

    /// Validates that an HTTP `Host` header strictly targets a loopback address (`127.0.0.1`, `localhost`, `[::1]`) with optional `:port`.
    public nonisolated static func isAllowedLoopbackHost(_ rawHost: String?) -> Bool {
        guard let rawHost else { return false }
        let host = rawHost.trimmingCharacters(in: .whitespaces).lowercased()
        guard !host.isEmpty else { return false }

        if host.hasPrefix("[") {
            if host == "[::1]" { return true }
            guard host.hasPrefix("[::1]:") else { return false }
            let portStr = String(host.dropFirst("[::1]:".count))
            return isValidHostPort(portStr)
        }

        let parts = host.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 1 || parts.count == 2 else { return false }
        let hostname = String(parts[0])
        guard hostname == "127.0.0.1" || hostname == "localhost" else { return false }
        if parts.count == 2 {
            return isValidHostPort(String(parts[1]))
        }
        return true
    }

    private nonisolated static func isValidHostPort(_ portStr: String) -> Bool {
        guard !portStr.isEmpty,
              portStr.allSatisfy({ $0.isASCII && $0.isNumber }),
              let port = Int(portStr),
              (1...65535).contains(port) else {
            return false
        }
        return true
    }

    /// Rejects any request carrying an `Origin` header or a non-loopback `Host` header with `403 Forbidden`.
    public nonisolated static func validateRequestOriginAndHost(_ req: HTTPRequest) -> (status: String, message: String)? {
        if req.headers["origin"] != nil {
            return ("403 Forbidden", "Forbidden: Origin header is not allowed")
        }
        if !isAllowedLoopbackHost(req.headers["host"]) {
            return ("403 Forbidden", "Forbidden: non-loopback Host header")
        }
        return nil
    }

    private nonisolated func routeHTTPRequest(_ req: HTTPRequest, on conn: NWConnection, connID: ObjectIdentifier) {
        if let securityErr = Self.validateRequestOriginAndHost(req) {
            let errBody = serializeJSON(["error": securityErr.message])
            sendHTTPResponse(
                on: conn,
                status: securityErr.status,
                contentType: "application/json; charset=utf-8",
                body: errBody
            )
            return
        }

        if req.method == "OPTIONS" {
            let allow = (req.path == "/mcp" || req.path == "/messages")
                ? ["Allow: POST, OPTIONS"]
                : ["Allow: GET, POST, OPTIONS"]
            sendHTTPResponse(
                on: conn,
                status: "204 No Content",
                contentType: "text/plain",
                extraHeaders: allow,
                body: Data()
            )
            return
        }

        switch (req.method, req.path) {
        case ("GET", "/health"):
            handleHealth(on: conn)

        case ("GET", "/sse"):
            handleSSEConnect(on: conn, connID: connID)

        case ("POST", "/mcp"):
            guard req.headers["content-type"]?.lowercased().contains("application/json") == true else {
                let errBody = serializeJSON(["error": "Unsupported Media Type: Content-Type must be application/json"])
                sendHTTPResponse(
                    on: conn,
                    status: "415 Unsupported Media Type",
                    contentType: "application/json; charset=utf-8",
                    body: errBody
                )
                return
            }
            incrementRequestCount()
            Task {
                await self.handleJSONRPCHTTP(body: req.body, sseSessionId: nil, on: conn)
            }

        case (_, "/mcp"):
            // MCP Streamable HTTP spec: return 405 Method Not Allowed on GET /mcp & DELETE /mcp when standalone SSE/session termination is not used
            let errBody = serializeJSON(["error": "Method Not Allowed"])
            sendHTTPResponse(
                on: conn,
                status: "405 Method Not Allowed",
                contentType: "application/json; charset=utf-8",
                extraHeaders: ["Allow: POST, OPTIONS"],
                body: errBody
            )

        case ("POST", "/messages"):
            guard req.headers["content-type"]?.lowercased().contains("application/json") == true else {
                let errBody = serializeJSON(["error": "Unsupported Media Type: Content-Type must be application/json"])
                sendHTTPResponse(
                    on: conn,
                    status: "415 Unsupported Media Type",
                    contentType: "application/json; charset=utf-8",
                    body: errBody
                )
                return
            }
            incrementRequestCount()
            let sessionId = req.queryItems["sessionId"]
            Task {
                await self.handleJSONRPCHTTP(body: req.body, sseSessionId: sessionId, on: conn)
            }

        case (_, "/messages"):
            let errBody = serializeJSON(["error": "Method Not Allowed"])
            sendHTTPResponse(
                on: conn,
                status: "405 Method Not Allowed",
                contentType: "application/json; charset=utf-8",
                extraHeaders: ["Allow: POST, OPTIONS"],
                body: errBody
            )

        default:
            let errBody = serializeJSON(["error": "Not Found"])
            sendHTTPResponse(on: conn, status: "404 Not Found", contentType: "application/json; charset=utf-8", body: errBody)
        }
    }

    private nonisolated func incrementRequestCount() {
        Task { @MainActor in
            self.requestCount += 1
        }
    }

    // MARK: - /health

    private nonisolated func handleHealth(on conn: NWConnection) {
        let snap = currentSettingsSnapshot()
        let allowedTools = activeAllowedTools(snapshot: snap)
        let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.7.2"
        let payload: [String: Any] = [
            "status": "ok",
            "name": "kkTools",
            "version": appVersion,
            "transport": ["streamable-http", "sse"],
            "endpoints": [
                "mcp": "/mcp",
                "sse": "/sse",
                "messages": "/messages",
                "health": "/health"
            ],
            "enabled_modules": Array(snap.enabledModules).sorted(),
            "mcp_allowed_modules": Array(snap.mcpAllowedModules).sorted(),
            "mcp_allow_write_ops": snap.mcpAllowWriteOps,
            "tools_count": allowedTools.count
        ]
        let body = serializeJSON(payload)
        sendHTTPResponse(on: conn, status: "200 OK", contentType: "application/json; charset=utf-8", body: body)
    }

    // MARK: - SSE Transport

    private nonisolated func handleSSEConnect(on conn: NWConnection, connID: ObjectIdentifier) {
        guard sseClients.count < Self.maxSSEClients else {
            let errBody = serializeJSON(["error": "Service Unavailable: maximum SSE client limit reached"])
            sendHTTPResponse(
                on: conn,
                status: "503 Service Unavailable",
                contentType: "application/json; charset=utf-8",
                body: errBody
            )
            return
        }

        let sessionId = UUID().uuidString.lowercased()
        let headers = [
            "HTTP/1.1 200 OK",
            "Content-Type: text/event-stream; charset=utf-8",
            "Cache-Control: no-cache",
            "Connection: keep-alive",
            "",
            "event: endpoint",
            "data: /messages?sessionId=\(sessionId)",
            "",
            ""
        ].joined(separator: "\r\n")

        sseClients[sessionId] = conn
        updateSSEClientCount()
        ensureKeepaliveTimer()

        conn.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                self?.removeSSEClient(sessionId)
                self?.cleanupConnection(connID)
            default:
                break
            }
        }

        conn.send(content: Data(headers.utf8), completion: .contentProcessed { [weak self] err in
            if err != nil {
                self?.removeSSEClient(sessionId)
                self?.cleanupConnection(connID)
                conn.cancel()
            } else {
                self?.watchSSEClientEOF(sessionId: sessionId, connID: connID, on: conn)
            }
        })
    }

    private nonisolated func watchSSEClientEOF(sessionId: String, connID: ObjectIdentifier, on conn: NWConnection) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 1024) { [weak self] _, _, isComplete, error in
            guard let self else {
                conn.cancel()
                return
            }
            if isComplete || error != nil {
                self.removeSSEClient(sessionId)
                self.cleanupConnection(connID)
                conn.cancel()
                return
            }
            self.watchSSEClientEOF(sessionId: sessionId, connID: connID, on: conn)
        }
    }

    private nonisolated func removeSSEClient(_ sessionId: String) {
        ioQueue.async { [weak self] in
            guard let self else { return }
            self.sseClients.removeValue(forKey: sessionId)
            if self.sseClients.isEmpty {
                self.keepaliveTimer?.cancel()
                self.keepaliveTimer = nil
            }
            self.updateSSEClientCount()
        }
    }

    private nonisolated func updateSSEClientCount() {
        let count = sseClients.count
        Task { @MainActor in
            self.activeSSEClients = count
        }
    }

    private nonisolated func ensureKeepaliveTimer() {
        guard keepaliveTimer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: ioQueue)
        timer.schedule(deadline: .now() + 20, repeating: 20)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let ping = Data(": keepalive\n\n".utf8)
            for (sid, conn) in self.sseClients {
                conn.send(content: ping, completion: .contentProcessed { err in
                    if err != nil {
                        self.removeSSEClient(sid)
                        conn.cancel()
                    }
                })
            }
        }
        keepaliveTimer = timer
        timer.resume()
    }

    private nonisolated func pushSSEMessage(sessionId: String, jsonData: Data) async -> Bool {
        guard let jsonStr = String(data: jsonData, encoding: .utf8) else {
            return false
        }
        return await withCheckedContinuation { continuation in
            ioQueue.async { [weak self] in
                guard let self, let conn = self.sseClients[sessionId] else {
                    continuation.resume(returning: false)
                    return
                }
                let frame = "event: message\ndata: \(jsonStr)\n\n"
                conn.send(content: Data(frame.utf8), completion: .contentProcessed { [weak self] err in
                    if err != nil {
                        self?.removeSSEClient(sessionId)
                        conn.cancel()
                        continuation.resume(returning: false)
                    } else {
                        continuation.resume(returning: true)
                    }
                })
            }
        }
    }

    // MARK: - MCP JSON-RPC 2.0 Dispatcher

    private nonisolated func handleJSONRPCHTTP(body: Data, sseSessionId: String?, on conn: NWConnection) async {
        guard !body.isEmpty, let parsed = try? JSONSerialization.jsonObject(with: body) else {
            let errObj = makeJSONRPCError(id: NSNull(), code: -32700, message: "Parse error: invalid JSON")
            let errData = serializeJSON(errObj)
            sendHTTPResponse(on: conn, status: "400 Bad Request", contentType: "application/json; charset=utf-8", body: errData)
            return
        }

        if let reqDict = parsed as? [String: Any] {
            let responseObj = await processJSONRPCMessage(reqDict)
            guard let responseObj else {
                // Notification: 202 Accepted
                sendHTTPResponse(on: conn, status: "202 Accepted", contentType: "application/json", body: Data())
                return
            }
            let respData = serializeJSON(responseObj)
            if let sid = sseSessionId, await pushSSEMessage(sessionId: sid, jsonData: respData) {
                sendHTTPResponse(on: conn, status: "202 Accepted", contentType: "application/json", body: Data())
            } else {
                sendHTTPResponse(on: conn, status: "200 OK", contentType: "application/json; charset=utf-8", body: respData)
            }
        } else if let batch = parsed as? [Any] {
            guard !batch.isEmpty else {
                let errObj = makeJSONRPCError(id: NSNull(), code: -32600, message: "Invalid Request: empty batch")
                sendHTTPResponse(on: conn, status: "400 Bad Request", contentType: "application/json; charset=utf-8", body: serializeJSON(errObj))
                return
            }
            guard batch.count <= Self.maxBatchSize else {
                let errObj = makeJSONRPCError(id: NSNull(), code: -32600, message: "Invalid Request: batch size exceeds limit of \(Self.maxBatchSize)")
                sendHTTPResponse(on: conn, status: "400 Bad Request", contentType: "application/json; charset=utf-8", body: serializeJSON(errObj))
                return
            }
            var responses: [[String: Any]] = []
            for item in batch {
                if let itemDict = item as? [String: Any] {
                    if let resp = await processJSONRPCMessage(itemDict) {
                        responses.append(resp)
                    }
                } else {
                    responses.append(makeJSONRPCError(id: NSNull(), code: -32600, message: "Invalid Request"))
                }
            }
            if responses.isEmpty {
                sendHTTPResponse(on: conn, status: "202 Accepted", contentType: "application/json", body: Data())
            } else {
                let respData = serializeJSON(responses)
                if let sid = sseSessionId, await pushSSEMessage(sessionId: sid, jsonData: respData) {
                    sendHTTPResponse(on: conn, status: "202 Accepted", contentType: "application/json", body: Data())
                } else {
                    sendHTTPResponse(on: conn, status: "200 OK", contentType: "application/json; charset=utf-8", body: respData)
                }
            }
        } else {
            let errObj = makeJSONRPCError(id: NSNull(), code: -32600, message: "Invalid Request")
            sendHTTPResponse(on: conn, status: "400 Bad Request", contentType: "application/json; charset=utf-8", body: serializeJSON(errObj))
        }
    }

    /// Directly execute a single MCP JSON-RPC 2.0 request dictionary (also useful for unit testing!).
    public nonisolated func processJSONRPCMessage(_ req: [String: Any]) async -> [String: Any]? {
        guard let method = req["method"] as? String else {
            if let id = req["id"] {
                return makeJSONRPCError(id: id, code: -32600, message: "Missing 'method' field")
            }
            return nil
        }

        let id = req["id"]
        let isNotification = (id == nil)
        let params = req["params"] as? [String: Any] ?? [:]

        switch method {
        case "initialize":
            let clientVersion = params["protocolVersion"] as? String ?? "2024-11-05"
            let result: [String: Any] = [
                "protocolVersion": clientVersion,
                "capabilities": [
                    "tools": ["listChanged": true]
                ],
                "serverInfo": [
                    "name": "kkTools",
                    "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.7.2"
                ]
            ]
            return isNotification ? nil : makeJSONRPCResult(id: id!, result: result)

        case "notifications/initialized", "notifications/cancelled":
            return nil

        case "ping":
            return isNotification ? nil : makeJSONRPCResult(id: id!, result: [:])

        case "tools/list":
            let snap = currentSettingsSnapshot()
            let allowed = activeAllowedTools(snapshot: snap)
            let toolDefs: [[String: Any]] = allowed.map { entry in
                var schema = entry.tool.inputSchema
                if schema["type"] == nil {
                    schema["type"] = "object"
                }
                if schema["properties"] == nil {
                    schema["properties"] = [String: Any]()
                }
                return [
                    "name": entry.tool.name,
                    "description": entry.tool.description,
                    "inputSchema": schema,
                    "annotations": [
                        "readOnlyHint": !entry.tool.isWriteOperation,
                        "destructiveHint": entry.tool.isWriteOperation
                    ]
                ]
            }
            return isNotification ? nil : makeJSONRPCResult(id: id!, result: ["tools": toolDefs])

        case "tools/call":
            guard let toolName = params["name"] as? String else {
                return isNotification ? nil : makeJSONRPCError(id: id!, code: -32602, message: "Missing required param 'name'")
            }
            let args = params["arguments"] as? [String: Any] ?? [:]
            let snap = currentSettingsSnapshot()

            guard let entry = lookupTool(named: toolName) else {
                return isNotification ? nil : makeJSONRPCError(id: id!, code: -32601, message: "Unknown tool: \(toolName)")
            }

            if !snap.enabledModules.contains(entry.moduleId) {
                return isNotification ? nil : makeJSONRPCError(
                    id: id!,
                    code: -32002,
                    message: "Module '\(entry.moduleId)' is currently disabled in kkTools"
                )
            }

            if !snap.mcpAllowedModules.contains(entry.moduleId) {
                return isNotification ? nil : makeJSONRPCError(
                    id: id!,
                    code: -32002,
                    message: "Module '\(entry.moduleId)' is not authorized for MCP access"
                )
            }

            if entry.tool.isWriteOperation && !snap.mcpAllowWriteOps {
                return isNotification ? nil : makeJSONRPCError(
                    id: id!,
                    code: -32001,
                    message: "Write operation '\(toolName)' is blocked. Enable '允许 AI 执行写操作' (mcpAllowWriteOps) in kkTools Settings."
                )
            }

            do {
                let output = try await entry.tool.handler(args)
                let text = formatToolOutput(output)
                let callResult: [String: Any] = [
                    "content": [
                        ["type": "text", "text": text]
                    ],
                    "isError": false
                ]
                return isNotification ? nil : makeJSONRPCResult(id: id!, result: callResult)
            } catch {
                let callResult: [String: Any] = [
                    "content": [
                        ["type": "text", "text": "Error: \(error.localizedDescription)"]
                    ],
                    "isError": true
                ]
                return isNotification ? nil : makeJSONRPCResult(id: id!, result: callResult)
            }

        default:
            return isNotification ? nil : makeJSONRPCError(id: id!, code: -32601, message: "Method not found: \(method)")
        }
    }

    // MARK: - Helpers & Safe JSON Sanitization

    private nonisolated func currentSettingsSnapshot() -> SettingsSnapshot {
        stateLock.lock()
        let provider = settingsProvider
        stateLock.unlock()
        return provider?() ?? SettingsSnapshot.makeDefault()
    }

    private nonisolated func activeAllowedTools(snapshot: SettingsSnapshot) -> [RegisteredTool] {
        stateLock.lock()
        defer { stateLock.unlock() }
        return orderedToolNames.compactMap { name in
            guard let entry = toolsByName[name] else { return nil }
            guard snapshot.enabledModules.contains(entry.moduleId),
                  snapshot.mcpAllowedModules.contains(entry.moduleId) else {
                return nil
            }
            return entry
        }
    }

    private nonisolated func lookupTool(named name: String) -> RegisteredTool? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return toolsByName[name]
    }

    /// Recursively sanitizes values before `JSONSerialization` so `NaN`/`Infinity` floats become `NSNull()`
    /// and non-JSON Swift values never trigger an uncatchable ObjC `NSInvalidArgumentException`.
    public nonisolated static func sanitizeJSONValue(_ value: Any) -> Any {
        if value is NSNull {
            return NSNull()
        }
        let obj = value as AnyObject
        if CFGetTypeID(obj) == CFBooleanGetTypeID() {
            return (value as? Bool) ?? false
        }
        if let b = value as? Bool {
            return b
        }
        if let s = value as? String {
            return s
        }
        if let i = value as? Int {
            return i
        }
        if let i64 = value as? Int64 {
            return i64
        }
        if let i32 = value as? Int32 {
            return Int(i32)
        }
        if let u64 = value as? UInt64 {
            return u64
        }
        if let u32 = value as? UInt32 {
            return UInt(u32)
        }
        if let d = value as? Double {
            return d.isFinite ? d : NSNull()
        }
        if let f = value as? Float {
            return f.isFinite ? Double(f) : NSNull()
        }
        if let num = value as? NSNumber {
            let d = num.doubleValue
            return d.isFinite ? num : NSNull()
        }
        if let dict = value as? [String: Any] {
            var out: [String: Any] = [:]
            out.reserveCapacity(dict.count)
            for (k, v) in dict {
                out[k] = sanitizeJSONValue(v)
            }
            return out
        }
        if let nsDict = value as? NSDictionary {
            var out: [String: Any] = [:]
            for (k, v) in nsDict {
                out[String(describing: k)] = sanitizeJSONValue(v)
            }
            return out
        }
        if let arr = value as? [Any] {
            return arr.map { sanitizeJSONValue($0) }
        }
        if let url = value as? URL {
            return url.absoluteString
        }
        if let date = value as? Date {
            let ts = date.timeIntervalSince1970
            return ts.isFinite ? ts : NSNull()
        }
        let mirror = Mirror(reflecting: value)
        if mirror.displayStyle == .optional {
            if let child = mirror.children.first {
                return sanitizeJSONValue(child.value)
            }
            return NSNull()
        }
        return String(describing: value)
    }

    private nonisolated func formatToolOutput(_ output: Any) -> String {
        if let str = output as? String {
            return str
        }
        let sanitized = Self.sanitizeJSONValue(output)
        if JSONSerialization.isValidJSONObject(sanitized),
           let data = try? JSONSerialization.data(withJSONObject: sanitized, options: [.prettyPrinted, .sortedKeys]),
           let str = String(data: data, encoding: .utf8) {
            return str
        }
        return String(describing: output)
    }

    private nonisolated func makeJSONRPCResult(id: Any, result: Any) -> [String: Any] {
        [
            "jsonrpc": "2.0",
            "id": Self.sanitizeJSONValue(id),
            "result": Self.sanitizeJSONValue(result)
        ]
    }

    private nonisolated func makeJSONRPCError(id: Any, code: Int, message: String) -> [String: Any] {
        [
            "jsonrpc": "2.0",
            "id": Self.sanitizeJSONValue(id),
            "error": [
                "code": code,
                "message": message
            ]
        ]
    }

    public nonisolated func serializeJSON(_ obj: Any, options: JSONSerialization.WritingOptions = [.sortedKeys]) -> Data {
        let sanitized = Self.sanitizeJSONValue(obj)
        guard JSONSerialization.isValidJSONObject(sanitized),
              let data = try? JSONSerialization.data(withJSONObject: sanitized, options: options) else {
            return Data("{}".utf8)
        }
        return data
    }

    private nonisolated func sendHTTPResponse(
        on conn: NWConnection,
        status: String,
        contentType: String,
        extraHeaders: [String] = [],
        body: Data
    ) {
        var headerLines = [
            "HTTP/1.1 \(status)",
            "Content-Type: \(contentType)",
            "Content-Length: \(body.count)"
        ]
        headerLines.append(contentsOf: extraHeaders)
        headerLines.append("Connection: close")
        headerLines.append("")
        headerLines.append("")
        let header = headerLines.joined(separator: "\r\n")

        let connID = ObjectIdentifier(conn)
        var packet = Data(header.utf8)
        packet.append(body)
        conn.send(content: packet, completion: .contentProcessed { [weak self] _ in
            self?.cleanupConnection(connID)
            conn.cancel()
        })
    }
}
