import SwiftUI

public struct WolView: View {
    @ObservedObject private var module: WakeOnLANModule

    @State private var showingEditor = false
    @State private var editingDevice: WolDevice?
    @State private var deletingDevice: WolDevice?

    public init(module: WakeOnLANModule) {
        self.module = module
    }

    public var body: some View {
        KKFloatingPageShell("局域网唤醒") {
            if module.hasAnyWakingDevice {
                Button("停止全部") {
                    module.cancelAllWakes()
                    HUDToast.shared.show("已停止所有唤醒轮询", style: .info)
                }
                .buttonStyle(KKSecondaryButtonStyle())
            }

            if module.localNetworkBlocked || module.localNetworkStatus != .granted {
                Button("本地网络权限") {
                    module.triggerLocalNetworkPermissionPrompt(peerHost: module.devices.first?.hostIP)
                    module.openLocalNetworkSettings()
                }
                .buttonStyle(KKSecondaryButtonStyle())
                .help("请求本地网络授权并打开系统设置")
            }

            Button("检测在线") {
                module.refreshReachability()
            }
            .buttonStyle(KKSecondaryButtonStyle())
            .disabled(module.devices.isEmpty)

            Button("添加设备") {
                editingDevice = nil
                showingEditor = true
            }
            .buttonStyle(KKPrimaryButtonStyle())
        } content: {
            KKModuleDisabledBanner(moduleId: module.id, moduleName: module.name)

            if module.localNetworkBlocked || module.localNetworkStatus == .denied {
                localNetworkPermissionBanner
            }

            if let wakeBanner = module.lastWakeMessage, !wakeBanner.isEmpty {
                lastWakeBanner(wakeBanner)
            }

            if module.devices.isEmpty {
                KKPlatter {
                    KKEmptyState(
                        icon: "power",
                        title: "尚未添加局域网设备",
                        detail: "添加 MAC 地址与广播 IP 即可远程唤醒局域网主机。",
                        actionTitle: "添加设备"
                    ) {
                        editingDevice = nil
                        showingEditor = true
                    }
                }
            } else {
                KKGroupedSection(padding: 0) {
                    tableHeader
                    KKHairlineDivider()
                    ForEach(Array(module.devices.enumerated()), id: \.element.id) { index, device in
                        deviceRow(device)
                        if index < module.devices.count - 1 {
                            KKHairlineDivider()
                        }
                    }
                }
            }
        }
        .onAppear {
            module.loadDevices()
            if !module.devices.isEmpty {
                module.refreshReachability(preserveWaking: true)
            }
            if module.localNetworkStatus != .granted {
                module.triggerLocalNetworkPermissionPrompt(peerHost: module.devices.first?.hostIP)
            }
        }
        .sheet(isPresented: $showingEditor) {
            WolDeviceEditorSheet(
                existing: editingDevice,
                defaultBroadcastIP: WakeOnLANModule.primaryLANBroadcastAddress(),
                onScanARP: { await module.scanARPDevices() },
                onOpenLocalNetworkSettings: { module.openLocalNetworkSettings() },
                onSave: { name, mac, broadcast, port, host in
                    if let existing = editingDevice {
                        var updated = existing
                        updated.name = name
                        updated.macAddress = mac
                        updated.broadcastIP = broadcast
                        updated.port = port
                        updated.hostIP = host
                        try module.updateDevice(updated)
                        HUDToast.shared.show("已更新设备 \(name)", style: .success)
                    } else {
                        _ = try module.addDevice(
                            name: name,
                            macAddress: mac,
                            broadcastIP: broadcast,
                            port: port,
                            hostIP: host
                        )
                        HUDToast.shared.show("已添加设备 \(name)", style: .success)
                    }
                    module.refreshReachability(preserveWaking: true)
                }
            )
        }
        .alert("删除设备", isPresented: Binding(
            get: { deletingDevice != nil },
            set: { if !$0 { deletingDevice = nil } }
        )) {
            Button("取消", role: .cancel) { deletingDevice = nil }
            Button("删除", role: .destructive) {
                if let dev = deletingDevice {
                    do {
                        try module.removeDevice(id: dev.id)
                        HUDToast.shared.show("已删除「\(dev.name)」", style: .info)
                    } catch {
                        HUDToast.shared.show("删除失败：\(error.localizedDescription)", style: .error)
                    }
                }
                deletingDevice = nil
            }
        } message: {
            Text("确定移除设备「\(deletingDevice?.name ?? "")」？")
        }
    }

    private var localNetworkPermissionBanner: some View {
        HStack(spacing: KKSpace.sm) {
            Image(systemName: "network.badge.shield.half.filled")
                .font(.system(size: 14, weight: .medium))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(KKTheme.statusWarning)
            VStack(alignment: .leading, spacing: 2) {
                Text("需要本地网络权限")
                    .font(KKFont.bodyMedium)
                    .foregroundStyle(KKTheme.textPrimary)
                Text("发送局域网广播包需在系统设置 → 隐私与安全性 → 本地网络中允许 kkTools。")
                    .font(KKFont.meta)
                    .foregroundStyle(KKTheme.textSecondary)
            }
            Spacer(minLength: KKSpace.sm)
            Button("请求权限") {
                module.triggerLocalNetworkPermissionPrompt(peerHost: module.devices.first?.hostIP)
                HUDToast.shared.show("已请求本地网络权限，若未弹窗请打开系统设置", style: .info)
            }
            .buttonStyle(KKSecondaryButtonStyle())
            Button("打开本地网络设置") {
                module.openLocalNetworkSettings()
            }
            .buttonStyle(KKPrimaryButtonStyle())
        }
        .padding(.horizontal, KKSpace.md)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: KKSpace.radiusGroup, style: .continuous)
                .fill(KKTheme.statusWarning.opacity(0.09))
        )
        .overlay(
            RoundedRectangle(cornerRadius: KKSpace.radiusGroup, style: .continuous)
                .strokeBorder(KKTheme.statusWarning.opacity(0.32), lineWidth: 1)
        )
    }

    private func lastWakeBanner(_ message: String) -> some View {
        let isError = message.contains("失败") || message.contains("拦截") || message.contains("未检测到")
        let isBlocked = message.contains("拦截") || message.contains("权限")
        let isOnline = message.contains("已上线")
        let accentColor: Color = isError ? KKTheme.statusDanger : (isOnline ? KKTheme.statusOnline : KKTheme.accent)
        let iconName: String = isError ? "exclamationmark.triangle.fill" : (isOnline ? "checkmark.circle.fill" : "bolt.horizontal.circle.fill")

        return HStack(spacing: KKSpace.sm) {
            Image(systemName: iconName)
                .font(.system(size: 13, weight: .medium))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(accentColor)
            Text(message)
                .font(KKFont.metaNumeric)
                .foregroundStyle(KKTheme.textPrimary)
                .textSelection(.enabled)
                .lineLimit(2)
            Spacer(minLength: KKSpace.sm)
            if isBlocked {
                Button("打开本地网络设置") {
                    module.openLocalNetworkSettings()
                }
                .buttonStyle(KKSecondaryButtonStyle())
            }
            Button {
                module.clearLastWakeMessage()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(KKTheme.textTertiary)
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.plain)
            .help("关闭提示")
            .accessibilityLabel("关闭提示")
        }
        .padding(.horizontal, KKSpace.md)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: KKSpace.radiusGroup, style: .continuous)
                .fill(accentColor.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: KKSpace.radiusGroup, style: .continuous)
                .strokeBorder(accentColor.opacity(0.28), lineWidth: 1)
        )
    }

    private var tableHeader: some View {
        HStack(spacing: KKSpace.sm) {
            Text("设备")
                .lineLimit(1)
                .frame(minWidth: 104, maxWidth: .infinity, alignment: .leading)
            Text("MAC 地址")
                .lineLimit(1)
                .frame(width: 124, alignment: .leading)
            Text("广播目标")
                .lineLimit(1)
                .frame(width: 118, alignment: .leading)
            Text("状态")
                .lineLimit(1)
                .frame(width: 74, alignment: .leading)
            Text("操作")
                .lineLimit(1)
                .frame(width: 132, alignment: .trailing)
        }
        .font(KKFont.metaMedium)
        .foregroundStyle(KKTheme.textSecondary)
        .padding(.horizontal, KKSpace.md)
        .padding(.vertical, 9)
    }

    private func deviceRow(_ device: WolDevice) -> some View {
        let status = module.reachability[device.id] ?? .unknown

        return HStack(spacing: KKSpace.sm) {
            VStack(alignment: .leading, spacing: 2) {
                Text(device.name)
                    .font(KKFont.bodyMedium)
                    .foregroundStyle(KKTheme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if let host = device.hostIP, !host.isEmpty {
                    Text(host)
                        .font(KKFont.monoMetaNumeric)
                        .foregroundStyle(KKTheme.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .frame(minWidth: 104, maxWidth: .infinity, alignment: .leading)

            Text(device.macAddress)
                .font(KKFont.monoMetaNumeric)
                .foregroundStyle(KKTheme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.9)
                .frame(width: 124, alignment: .leading)

            Text(verbatim: "\(device.broadcastIP):\(device.port)")
                .font(KKFont.monoMetaNumeric)
                .foregroundStyle(KKTheme.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(width: 118, alignment: .leading)

            HStack(spacing: 5) {
                if status == .waking {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.75)
                        .frame(width: 12, height: 12)
                } else {
                    KKStatusDot(dotState(for: status))
                }
                Text(statusLabel(for: status, hasHost: !(device.hostIP ?? "").isEmpty, elapsed: module.wakeElapsedSeconds[device.id]))
                    .font(status == .waking ? KKFont.metaNumeric : KKFont.meta)
                    .foregroundStyle(status == .waking ? KKTheme.accent : KKTheme.textSecondary)
                    .lineLimit(1)
            }
            .frame(width: 74, alignment: .leading)

            HStack(spacing: KKSpace.xs) {
                if status == .waking {
                    Button("停止") {
                        module.cancelWake(for: device.id)
                        HUDToast.shared.show("已停止等待 \(device.name) 上线", style: .info)
                    }
                    .buttonStyle(KKSecondaryButtonStyle())
                } else {
                    Button("唤醒") {
                        do {
                            let summary = try module.wake(device: device)
                            HUDToast.shared.show(summary.formattedBanner, style: .success)
                        } catch {
                            HUDToast.shared.show(error.localizedDescription, style: .error)
                        }
                    }
                    .buttonStyle(KKPrimaryButtonStyle())
                }

                Button {
                    editingDevice = device
                    showingEditor = true
                } label: {
                    Image(systemName: "pencil")
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .foregroundStyle(KKTheme.textSecondary)
                .help("编辑")
                .accessibilityLabel("编辑设备")

                Button {
                    deletingDevice = device
                } label: {
                    Image(systemName: "trash")
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .foregroundStyle(KKTheme.textSecondary)
                .help("删除")
                .accessibilityLabel("删除设备")
            }
            .frame(width: 132, alignment: .trailing)
        }
        .padding(.horizontal, KKSpace.md)
        .padding(.vertical, 10)
    }

    private func dotState(for status: WolReachabilityStatus) -> KKStatusDot.State {
        switch status {
        case .online: return .online
        case .checking, .waking: return .warning
        case .offline, .unknown: return .inactive
        }
    }

    private func statusLabel(for status: WolReachabilityStatus, hasHost: Bool, elapsed: Int? = nil) -> String {
        guard hasHost else { return "未填 IP" }
        switch status {
        case .online: return "在线"
        case .offline: return "离线"
        case .checking: return "检测中"
        case .waking:
            if let elapsed, elapsed > 0 {
                return "唤醒 \(elapsed) s"
            }
            return "唤醒中…"
        case .unknown: return "未知"
        }
    }
}

private struct WolDeviceEditorSheet: View {
    @Environment(\.dismiss) private var dismiss

    let existing: WolDevice?
    let defaultBroadcastIP: String
    let onScanARP: () async -> [DiscoveredLANDevice]
    let onOpenLocalNetworkSettings: () -> Void
    let onSave: (String, String, String, Int, String?) throws -> Void

    @State private var name: String = ""
    @State private var macAddress: String = ""
    @State private var broadcastIP: String = "255.255.255.255"
    @State private var portText: String = "9"
    @State private var hostIP: String = ""
    @State private var errorMessage: String?

    @State private var discoveredDevices: [DiscoveredLANDevice] = []
    @State private var isScanningARP: Bool = false
    @State private var hasScannedARP: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: KKSpace.lg) {
            HStack(alignment: .center) {
                Text(existing == nil ? "添加局域网设备" : "编辑局域网设备")
                    .font(KKFont.title)
                Spacer()
                Button {
                    triggerARPScan()
                } label: {
                    HStack(spacing: 4) {
                        if isScanningARP {
                            ProgressView()
                                .controlSize(.mini)
                                .scaleEffect(0.75)
                        } else {
                            Image(systemName: "network")
                        }
                        Text(isScanningARP ? "扫描中…" : "扫描")
                            .lineLimit(1)
                    }
                }
                .buttonStyle(KKSecondaryButtonStyle())
                .disabled(isScanningARP)
                .help("扫描局域网已发现设备")
            }

            if hasScannedARP {
                arpDiscoveryPanel
            }

            VStack(alignment: .leading, spacing: KKSpace.md) {
                field("设备名称", placeholder: "例如 Win 台式机", text: $name)
                VStack(alignment: .leading, spacing: 3) {
                    field("MAC 地址", placeholder: "AA:BB:CC:DD:EE:FF / AA-BB-… / AABBCCDDEEFF", text: $macAddress, mono: true)
                    if !macAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                       let normalized = try? WakeOnLANModule.normalizeMACAddress(macAddress),
                       normalized != macAddress.trimmingCharacters(in: .whitespacesAndNewlines) {
                        Text(verbatim: "将规范为 \(normalized)")
                            .font(KKFont.monoMetaNumeric)
                            .foregroundStyle(KKTheme.textTertiary)
                    }
                }
                HStack(spacing: KKSpace.md) {
                    field("广播地址", placeholder: defaultBroadcastIP, text: $broadcastIP, mono: true)
                    field("UDP 端口", placeholder: "9", text: $portText, mono: true)
                        .frame(width: 96)
                }
                field("主机 IP（可选）", placeholder: "例如 192.168.1.100", text: $hostIP, mono: true)
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(KKFont.meta)
                    .foregroundStyle(KKTheme.statusDanger)
            }

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .buttonStyle(KKSecondaryButtonStyle())
                Button("保存") {
                    save()
                }
                .buttonStyle(KKPrimaryButtonStyle())
            }
        }
        .padding(KKSpace.xl)
        .frame(width: 460)
        .onAppear {
            if let existing {
                name = existing.name
                macAddress = existing.macAddress
                broadcastIP = existing.broadcastIP
                portText = String(existing.port)
                hostIP = existing.hostIP ?? ""
            } else {
                broadcastIP = defaultBroadcastIP
            }
        }
    }

    private var arpDiscoveryPanel: some View {
        KKPlatter(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("已发现设备")
                        .font(KKFont.metaMedium)
                        .foregroundStyle(KKTheme.textSecondary)
                    Spacer()
                    Text(verbatim: "\(discoveredDevices.count) 台")
                        .font(KKFont.metaNumeric)
                        .foregroundStyle(KKTheme.textTertiary)
                }
                .padding(.horizontal, KKSpace.sm + 2)
                .padding(.vertical, 8)

                KKHairlineDivider()

                if discoveredDevices.isEmpty {
                    HStack(spacing: KKSpace.sm) {
                        Text("未发现局域网设备，请确认已开启本地网络权限或先访问目标主机。")
                            .font(KKFont.meta)
                            .foregroundStyle(KKTheme.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: KKSpace.xs)
                        Button("打开本地网络设置") {
                            onOpenLocalNetworkSettings()
                        }
                        .buttonStyle(KKSecondaryButtonStyle())
                    }
                    .padding(.horizontal, KKSpace.sm + 2)
                    .padding(.vertical, 8)
                } else {
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(Array(discoveredDevices.enumerated()), id: \.element.id) { idx, item in
                                Button {
                                    applyDiscoveredDevice(item)
                                } label: {
                                    HStack(spacing: KKSpace.sm) {
                                        Text(item.ipAddress)
                                            .font(KKFont.monoMetaNumeric)
                                            .foregroundStyle(KKTheme.textPrimary)
                                            .lineLimit(1)
                                            .frame(width: 112, alignment: .leading)
                                        Text(item.macAddress)
                                            .font(KKFont.monoMetaNumeric)
                                            .foregroundStyle(KKTheme.textSecondary)
                                            .lineLimit(1)
                                        Spacer()
                                        Text(item.interfaceName)
                                            .font(KKFont.monoMeta)
                                            .foregroundStyle(KKTheme.textTertiary)
                                            .lineLimit(1)
                                    }
                                    .padding(.horizontal, KKSpace.sm + 2)
                                    .padding(.vertical, 6)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                if idx < discoveredDevices.count - 1 {
                                    KKHairlineDivider()
                                }
                            }
                        }
                    }
                    .frame(maxHeight: 132)
                }
            }
        }
    }

    private func triggerARPScan() {
        isScanningARP = true
        Task {
            let found = await onScanARP()
            await MainActor.run {
                discoveredDevices = found
                hasScannedARP = true
                isScanningARP = false
            }
        }
    }

    private func applyDiscoveredDevice(_ item: DiscoveredLANDevice) {
        macAddress = item.macAddress
        hostIP = item.ipAddress
        broadcastIP = item.broadcastIP
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            name = item.displayName
        }
        errorMessage = nil
    }

    private func field(_ label: String, placeholder: String, text: Binding<String>, mono: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: KKSpace.xs) {
            Text(label)
                .font(KKFont.metaMedium)
                .foregroundStyle(KKTheme.textSecondary)
            TextField(placeholder, text: text)
                .textFieldStyle(.roundedBorder)
                .font(mono ? KKFont.monoBody : KKFont.body)
        }
    }

    private func save() {
        let port = Int(portText.trimmingCharacters(in: .whitespaces)) ?? -1
        do {
            try onSave(
                name,
                macAddress,
                broadcastIP,
                port,
                hostIP.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : hostIP
            )
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
