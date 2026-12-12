import AppKit
import SwiftUI

public struct AIMCPView: View {
    private enum IntegrationMode: String, CaseIterable, Identifiable, Hashable {
        case aiPrompt = "AI 接入指令"
        case rawJSON = "JSON 配置"

        var id: String { rawValue }
    }

    private enum MCPTransportMode: String, CaseIterable, Identifiable, Hashable {
        case stdio = "Stdio (通用)"
        case http = "Streamable HTTP"

        var id: String { rawValue }
    }

    @ObservedObject private var registry = ModuleRegistry.shared
    @ObservedObject private var settings = SettingsStore.shared
    @ObservedObject private var mcpServer = MCPServer.shared

    @State private var portText: String = ""
    @State private var isApplyingPort: Bool = false
    @State private var integrationMode: IntegrationMode = .aiPrompt
    @State private var transportMode: MCPTransportMode = .stdio

    public init() {}

    public var body: some View {
        KKFloatingPageShell("AI 与 MCP") {
            if mcpServer.isRunning {
                KKStateBadge(
                    "运行中 · 127.0.0.1:\(String(mcpServer.port))",
                    tone: .success,
                    showDot: true
                )
                .monospacedDigit()
            } else {
                KKStateBadge("已停止", tone: .neutral, showDot: false)
            }
        } content: {
            localMCPServiceSection
            moduleAuthorizationSection
            clientIntegrationSection
        }
        .onAppear {
            portText = String(settings.mcpPort)
        }
        .onChange(of: settings.mcpPort) { _, newPort in
            portText = String(newPort)
        }
    }

    // MARK: - Section 1: Local MCP Service

    private var localMCPServiceSection: some View {
        KKGroupedSection("本地 MCP 服务", padding: KKSpace.md) {
            HStack(spacing: KKSpace.md) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("启用本地 MCP 服务")
                        .font(KKFont.body)
                        .foregroundStyle(KKTheme.textPrimary)
                    Text("仅限本机 127.0.0.1 访问，不对外网开放")
                        .font(KKFont.meta)
                        .foregroundStyle(KKTheme.textSecondary)
                }
                Spacer(minLength: KKSpace.sm)
                Toggle(
                    "",
                    isOn: Binding(
                        get: { settings.mcpEnabled },
                        set: { enabled in
                            settings.mcpEnabled = enabled
                            registry.syncMCPServer()
                        }
                    )
                )
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            }
            .padding(.vertical, 7)

            KKHairlineDivider()

            HStack(spacing: KKSpace.sm) {
                Text("监听端口")
                    .font(KKFont.body)
                    .foregroundStyle(KKTheme.textPrimary)
                Spacer(minLength: KKSpace.sm)
                TextField("18220", text: $portText)
                    .textFieldStyle(.roundedBorder)
                    .font(KKFont.bodyNumeric)
                    .frame(width: 100)
                    .onSubmit {
                        applyMCPPort()
                    }
                Button(isApplyingPort ? "检测中…" : "应用") {
                    applyMCPPort()
                }
                .buttonStyle(KKSecondaryButtonStyle())
                .disabled(isApplyingPort)
                .lineLimit(1)
            }
            .padding(.vertical, 7)

            KKHairlineDivider()

            HStack(alignment: .center, spacing: KKSpace.md) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("允许 AI 修改与控制")
                        .font(KKFont.body)
                        .foregroundStyle(KKTheme.textPrimary)
                    Text("关闭时仅允许查询信息，不执行修改操作")
                        .font(KKFont.meta)
                        .foregroundStyle(KKTheme.textSecondary)
                }
                Spacer(minLength: KKSpace.sm)
                Toggle("", isOn: $settings.mcpAllowWriteOps)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
            .padding(.vertical, 7)

            if let err = mcpServer.lastError {
                KKHairlineDivider()

                HStack(spacing: KKSpace.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(KKTheme.statusDanger)
                    Text(err)
                        .font(KKFont.meta)
                        .foregroundStyle(KKTheme.statusDanger)
                        .lineLimit(2)
                    Spacer(minLength: KKSpace.sm)
                    Button("重试") {
                        retryMCPServer()
                    }
                    .buttonStyle(KKSecondaryButtonStyle())
                    .disabled(isApplyingPort)
                    .lineLimit(1)
                }
                .padding(.vertical, 7)
            }

            KKHairlineDivider()

            HStack(spacing: KKSpace.lg) {
                HStack(spacing: KKSpace.xs) {
                    Text("已处理请求")
                        .font(KKFont.meta)
                        .foregroundStyle(KKTheme.textSecondary)
                    Text("\(mcpServer.requestCount)")
                        .font(KKFont.metaMediumNumeric)
                        .foregroundStyle(KKTheme.textPrimary)
                }
                HStack(spacing: KKSpace.xs) {
                    Text("活跃连接")
                        .font(KKFont.meta)
                        .foregroundStyle(KKTheme.textSecondary)
                    Text("\(mcpServer.activeSSEClients)")
                        .font(KKFont.metaMediumNumeric)
                        .foregroundStyle(KKTheme.textPrimary)
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 2)
        }
    }

    // MARK: - Section 2: Module AI Authorization

    private var moduleAuthorizationSection: some View {
        KKGroupedSection("开放模块", padding: KKSpace.md) {
            LazyVGrid(
                columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())],
                alignment: .leading,
                spacing: KKSpace.sm
            ) {
                ForEach(registry.modules, id: \.id) { mod in
                    Toggle(
                        mod.name,
                        isOn: Binding(
                            get: { settings.mcpAllowedModules.contains(mod.id) },
                            set: { allowed in
                                if allowed {
                                    settings.mcpAllowedModules.insert(mod.id)
                                } else {
                                    settings.mcpAllowedModules.remove(mod.id)
                                }
                                registry.syncMCPServer()
                            }
                        )
                    )
                    .toggleStyle(.checkbox)
                    .font(KKFont.body)
                }
            }
        }
    }

    // MARK: - Section 3: One-Click AI Integration Prompt & Raw JSON

    private var clientIntegrationSection: some View {
        KKGroupedSection("AI 接入配置", padding: KKSpace.md) {
            KKSegmentedControl(
                items: IntegrationMode.allCases,
                selection: $integrationMode,
                title: { $0.rawValue }
            )
        } content: {
            VStack(alignment: .leading, spacing: KKSpace.md) {
                if integrationMode == .aiPrompt {
                    let promptText = aiIntegrationPrompt()

                    Text(promptText)
                        .font(KKFont.monoMeta)
                        .foregroundStyle(KKTheme.textPrimary)
                        .textSelection(.enabled)
                        .padding(KKSpace.md)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(KKTheme.elevatedBackground)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(KKTheme.hairlineSeparator, lineWidth: 0.75)
                        )

                    Button("复制接入指令") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(promptText, forType: .string)
                        HUDToast.shared.show(
                            "已复制 AI 接入指令",
                            style: .success
                        )
                    }
                    .buttonStyle(KKPrimaryButtonStyle())
                    .lineLimit(1)
                } else {
                    HStack(spacing: KKSpace.sm) {
                        Text("连接方式")
                            .font(KKFont.metaMedium)
                            .foregroundStyle(KKTheme.textSecondary)
                        KKSegmentedControl(
                            items: MCPTransportMode.allCases,
                            selection: $transportMode,
                            title: { $0.rawValue }
                        )
                        Spacer(minLength: 0)
                    }

                    let configJSON = transportMode == .stdio ? stdioMCPConfigJSON() : httpMCPConfigJSON()

                    Text(configJSON)
                        .font(KKFont.monoMeta)
                        .foregroundStyle(KKTheme.textPrimary)
                        .textSelection(.enabled)
                        .padding(KKSpace.md)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(KKTheme.elevatedBackground)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(KKTheme.hairlineSeparator, lineWidth: 0.75)
                        )

                    Button("复制 JSON 配置") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(configJSON, forType: .string)
                        HUDToast.shared.show("已复制 MCP JSON 配置", style: .success)
                    }
                    .buttonStyle(KKPrimaryButtonStyle())
                    .lineLimit(1)
                }
            }
        }
    }

    // MARK: - Actions & Config Generators

    private func retryMCPServer() {
        settings.mcpEnabled = true
        mcpServer.stop()
        registry.syncMCPServer()
        let targetPort = settings.mcpPort
        isApplyingPort = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 160_000_000)
            isApplyingPort = false
            if mcpServer.lastError == nil && mcpServer.isRunning && mcpServer.port == targetPort {
                HUDToast.shared.show("MCP 服务已启动（端口 \(targetPort)）", style: .success)
            } else {
                let errDetail = mcpServer.lastError ?? "端口可能已被占用"
                HUDToast.shared.show("端口 \(targetPort) 启动失败，\(errDetail)", style: .error)
            }
        }
    }

    private func applyMCPPort() {
        let trimmed = portText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsed = Int(trimmed), parsed > 1023, parsed <= 65535 else {
            HUDToast.shared.show("请输入 1024–65535 之间的有效端口", style: .error)
            return
        }

        settings.mcpPort = parsed
        registry.syncMCPServer()

        guard settings.mcpEnabled else {
            HUDToast.shared.show("MCP 端口已保存为 \(parsed)（开启服务后生效）", style: .info)
            return
        }

        isApplyingPort = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 160_000_000)
            isApplyingPort = false
            if mcpServer.lastError == nil && mcpServer.isRunning && mcpServer.port == parsed {
                HUDToast.shared.show("MCP 端口已更新为 \(parsed)", style: .success)
            } else {
                let errDetail = mcpServer.lastError ?? "端口可能已被占用"
                HUDToast.shared.show("端口 \(parsed) 启动失败，\(errDetail)", style: .error)
            }
        }
    }

    private var mcpBridgeExecutablePath: String {
        Bundle.main.executableURL?
            .deletingLastPathComponent()
            .appendingPathComponent("kktool-mcp").path
            ?? "/Applications/kkTools.app/Contents/MacOS/kktool-mcp"
    }

    private func aiIntegrationPrompt() -> String {
        let port = settings.mcpPort
        let mcpURL = "http://127.0.0.1:\(port)/mcp"
        let healthURL = "http://127.0.0.1:\(port)/health"
        let bridgePath = mcpBridgeExecutablePath

        return """
        请将本机运行的 kkTools MCP 服务接入你当前所在的客户端。

        【服务信息】
        - 服务名："kktools"
        - 本地端口：\(port)
        - 首选协议（Streamable HTTP）：\(mcpURL)
        - 健康检查：GET \(healthURL)
        - 备用协议（Stdio 桥接）：
          command: "\(bridgePath)"
          env: { "KKTOOL_MCP_URL": "\(mcpURL)" }

        【接入步骤】
        1. 查找当前客户端的 MCP 配置文件并读取现有配置。
        2. 保留已有 MCP 服务，增量合并 "kktools"：
           - 支持 Streamable HTTP 时写入：
             "kktools": { "type": "http", "url": "\(mcpURL)" }
           - 否则使用 Stdio 桥接写入：
             "kktools": { "command": "\(bridgePath)", "env": { "KKTOOL_MCP_URL": "\(mcpURL)" } }
        3. 配置完成后，请求 GET \(healthURL) 确认服务在线，并验证 MCP 连通性与可用工具列表。
        """
    }

    private func stdioMCPConfigJSON() -> String {
        let payload: [String: Any] = [
            "mcpServers": [
                "kktools": [
                    "command": mcpBridgeExecutablePath,
                    "env": [
                        "KKTOOL_MCP_URL": "http://127.0.0.1:\(settings.mcpPort)/mcp"
                    ]
                ]
            ]
        ]
        guard let data = try? JSONSerialization.data(
            withJSONObject: payload,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        ),
        let json = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return json
    }

    private func httpMCPConfigJSON() -> String {
        """
        {
          "mcpServers": {
            "kktools": {
              "type": "http",
              "url": "http://127.0.0.1:\(settings.mcpPort)/mcp"
            }
          }
        }
        """
    }
}
