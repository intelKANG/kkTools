import Foundation
import CoreFoundation
import Darwin

/// `kktool-mcp`: Lightweight stdio <-> HTTP JSON-RPC 2.0 MCP bridge for kkTool.
/// Connects Claude Code / Cursor / Codex / Antigravity over stdio to `http://127.0.0.1:<port>/mcp`.

// Ignore SIGPIPE so a closed client pipe throws a catchable Swift error instead of killing the process.
signal(SIGPIPE, SIG_IGN)

private func normalizeMCPBaseURL(_ raw: String) -> String {
    var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    while trimmed.hasSuffix("/") {
        trimmed.removeLast()
    }
    if trimmed.lowercased().hasSuffix("/mcp") {
        trimmed = String(trimmed.dropLast(4))
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
    }
    return trimmed
}

private func resolveMCPBaseURL() -> String {
    let args = CommandLine.arguments
    let env = ProcessInfo.processInfo.environment

    if let urlIdx = args.firstIndex(of: "--url"), urlIdx + 1 < args.count {
        let candidate = normalizeMCPBaseURL(args[urlIdx + 1])
        if !candidate.isEmpty {
            return candidate
        }
    }

    if let portIdx = args.firstIndex(of: "--port"), portIdx + 1 < args.count,
       let parsed = Int(args[portIdx + 1]), parsed > 0 && parsed <= 65535 {
        return "http://127.0.0.1:\(parsed)"
    }

    if let envURL = env["KKTOOL_MCP_URL"] {
        let candidate = normalizeMCPBaseURL(envURL)
        if !candidate.isEmpty {
            return candidate
        }
    }

    var port = 18220
    if let envPort = env["KKTOOL_MCP_PORT"],
       let parsed = Int(envPort.trimmingCharacters(in: .whitespacesAndNewlines)),
       parsed > 0 && parsed <= 65535 {
        port = parsed
    } else {
        let cfgURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".kktool/config.json")
        if let data = try? Data(contentsOf: cfgURL),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let cfgPort = obj["mcpPort"] as? Int, cfgPort > 0 && cfgPort <= 65535 {
            port = cfgPort
        }
    }
    return "http://127.0.0.1:\(port)"
}

private func sanitizeJSONValue(_ value: Any) -> Any {
    if value is NSNull {
        return NSNull()
    }
    let obj = value as AnyObject
    if CFGetTypeID(obj) == CFBooleanGetTypeID() {
        return (value as? Bool) ?? false
    }
    if let b = value as? Bool { return b }
    if let s = value as? String { return s }
    if let i = value as? Int { return i }
    if let i64 = value as? Int64 { return i64 }
    if let i32 = value as? Int32 { return Int(i32) }
    if let u64 = value as? UInt64 { return u64 }
    if let u32 = value as? UInt32 { return UInt(u32) }
    if let d = value as? Double { return d.isFinite ? d : NSNull() }
    if let f = value as? Float { return f.isFinite ? Double(f) : NSNull() }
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
    let mirror = Mirror(reflecting: value)
    if mirror.displayStyle == .optional {
        if let child = mirror.children.first {
            return sanitizeJSONValue(child.value)
        }
        return NSNull()
    }
    return String(describing: value)
}

private func serializeCompactJSON(_ obj: Any) -> Data? {
    let sanitized = sanitizeJSONValue(obj)
    guard JSONSerialization.isValidJSONObject(sanitized) else { return nil }
    return try? JSONSerialization.data(withJSONObject: sanitized, options: [])
}

private func writeStdoutLine(_ data: Data) {
    var out = data
    if out.last != UInt8(ascii: "\n") {
        out.append(UInt8(ascii: "\n"))
    }
    do {
        try FileHandle.standardOutput.write(contentsOf: out)
        fflush(stdout)
    } catch {
        exit(0)
    }
}

private func makeBridgeErrorObject(id: Any, code: Int = -32000, message: String) -> [String: Any] {
    [
        "jsonrpc": "2.0",
        "id": sanitizeJSONValue(id),
        "error": [
            "code": code,
            "message": message
        ]
    ]
}

private func emitFallbackError(for parsedJSON: Any?, message: String) {
    if let reqDict = parsedJSON as? [String: Any] {
        if let id = reqDict["id"] {
            if let data = serializeCompactJSON(makeBridgeErrorObject(id: id, message: message)) {
                writeStdoutLine(data)
            }
        } else {
            fputs("[kktool-mcp] Notification delivery failed: \(message)\n", stderr)
        }
    } else if let batch = parsedJSON as? [Any] {
        if batch.isEmpty {
            if let data = serializeCompactJSON(makeBridgeErrorObject(id: NSNull(), code: -32600, message: "Invalid Request: empty batch")) {
                writeStdoutLine(data)
            }
            return
        }
        var errItems: [[String: Any]] = []
        for item in batch {
            if let itemDict = item as? [String: Any] {
                if let id = itemDict["id"] {
                    errItems.append(makeBridgeErrorObject(id: id, message: message))
                }
            } else {
                errItems.append(makeBridgeErrorObject(id: NSNull(), code: -32600, message: "Invalid Request"))
            }
        }
        if !errItems.isEmpty {
            if let data = serializeCompactJSON(errItems) {
                writeStdoutLine(data)
            }
        } else {
            fputs("[kktool-mcp] Batch notification delivery failed: \(message)\n", stderr)
        }
    } else {
        if let data = serializeCompactJSON(makeBridgeErrorObject(id: NSNull(), code: -32700, message: "Parse error")) {
            writeStdoutLine(data)
        }
    }
}

private func sendRequestSync(session: URLSession, url: URL, body: Data) -> (statusCode: Int, data: Data?, error: Error?) {
    var req = URLRequest(url: url)
    req.httpMethod = "POST"
    req.httpBody = body
    req.timeoutInterval = 30
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")

    let sem = DispatchSemaphore(value: 0)
    var outStatus = 0
    var outData: Data?
    var outError: Error?

    let task = session.dataTask(with: req) { data, response, error in
        outStatus = (response as? HTTPURLResponse)?.statusCode ?? 0
        outData = data
        outError = error
        sem.signal()
    }
    task.resume()
    sem.wait()
    return (outStatus, outData, outError)
}

let baseURL = resolveMCPBaseURL()

if CommandLine.arguments.contains("--version") {
    print("kktool-mcp 1.7.2")
    exit(0)
}

if CommandLine.arguments.contains("--print-url") {
    print("\(baseURL)/mcp")
    exit(0)
}

let config = URLSessionConfiguration.ephemeral
config.waitsForConnectivity = false
config.timeoutIntervalForRequest = 30
let session = URLSession(configuration: config)

if CommandLine.arguments.contains("--health") {
    guard let healthURL = URL(string: "\(baseURL)/health") else {
        fputs("Invalid URL: \(baseURL)\n", stderr)
        exit(2)
    }
    let sem = DispatchSemaphore(value: 0)
    var code = 1
    let task = session.dataTask(with: healthURL) { data, resp, err in
        if let err {
            fputs("Health check failed: \(err.localizedDescription)\n", stderr)
            code = 1
        } else if let http = resp as? HTTPURLResponse, http.statusCode == 200, let data {
            writeStdoutLine(data)
            code = 0
        } else {
            fputs("Unexpected response from \(healthURL)\n", stderr)
            code = 1
        }
        sem.signal()
    }
    task.resume()
    sem.wait()
    exit(Int32(code))
}

guard let mcpURL = URL(string: "\(baseURL)/mcp") else {
    fputs("[kktool-mcp] Invalid MCP endpoint URL: \(baseURL)/mcp\n", stderr)
    exit(2)
}

private func isValidJSONRPCResponse(_ obj: Any) -> Bool {
    if let dict = obj as? [String: Any] {
        guard (dict["jsonrpc"] as? String) == "2.0" else { return false }
        return dict["result"] != nil || dict["error"] != nil
    }
    if let arr = obj as? [Any], !arr.isEmpty {
        return arr.allSatisfy { item in
            guard let dict = item as? [String: Any],
                  (dict["jsonrpc"] as? String) == "2.0" else { return false }
            return dict["result"] != nil || dict["error"] != nil
        }
    }
    return false
}

// Read newline-delimited JSON-RPC 2.0 messages (single objects or batch arrays) from stdin and forward to local kkTool HTTP server.
while let line = readLine(strippingNewline: true) {
    let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty { continue }

    guard let payload = trimmed.data(using: .utf8) else { continue }
    let parsedJSON = try? JSONSerialization.jsonObject(with: payload)

    let (status, respData, err) = sendRequestSync(session: session, url: mcpURL, body: payload)

    if let err {
        emitFallbackError(
            for: parsedJSON,
            message: "Cannot reach kkTools MCP server at \(mcpURL.absoluteString): \(err.localizedDescription). Make sure kkTools.app is running and MCP is enabled."
        )
        continue
    }

    // Notifications return 202 Accepted with empty body; emit nothing to stdout.
    if status == 202 {
        continue
    }

    guard status == 200 else {
        var detail = ""
        if let data = respData,
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let errMsg = obj["error"] as? String, !errMsg.isEmpty {
            detail = ": \(errMsg)"
        }
        emitFallbackError(
            for: parsedJSON,
            message: "kkTools MCP server returned HTTP \(status)\(detail)"
        )
        continue
    }

    if let data = respData, !data.isEmpty,
       let jsonObj = try? JSONSerialization.jsonObject(with: data),
       isValidJSONRPCResponse(jsonObj),
       let compact = serializeCompactJSON(jsonObj) {
        writeStdoutLine(compact)
    } else {
        emitFallbackError(
            for: parsedJSON,
            message: "Invalid or non-JSON-RPC response from kkTools MCP server (HTTP \(status))"
        )
    }
}
