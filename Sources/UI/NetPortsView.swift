import AppKit
import SwiftUI

public struct NetPortsView: View {
    @ObservedObject private var module: NetPortsModule

    @State private var searchText: String = ""
    @State private var selectedCategory: PortProcessCategory? = nil
    @State private var expandedRowID: String? = nil
    @State private var hoveredRowID: String? = nil
    @State private var confirmingKill: ListeningPortInfo?
    @State private var killingPID: Int32?

    public init(module: NetPortsModule) {
        self.module = module
    }

    private var categoryCounts: [PortProcessCategory: Int] {
        var counts: [PortProcessCategory: Int] = [:]
        for info in module.listeningPorts {
            counts[info.category, default: 0] += 1
        }
        return counts
    }

    private var filteredPorts: [ListeningPortInfo] {
        let byCategory: [ListeningPortInfo]
        if let cat = selectedCategory {
            byCategory = module.listeningPorts.filter { $0.category == cat }
        } else {
            byCategory = module.listeningPorts
        }

        let normalized = searchText
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: "")
            .lowercased()
        guard !normalized.isEmpty else { return byCategory }

        let strippedColon = normalized.hasPrefix(":")
            ? String(normalized.dropFirst())
            : normalized

        return byCategory.filter { info in
            let portStr = String(info.port)
            let pidStr = String(info.pid)
            let addrLower = info.address.lowercased()
            let fullEndpoint = "\(addrLower):\(portStr)"
            let colonPort = ":\(portStr)"

            return (!strippedColon.isEmpty && portStr.contains(strippedColon)) ||
                colonPort.contains(normalized) ||
                fullEndpoint.contains(normalized) ||
                (!strippedColon.isEmpty && pidStr.contains(strippedColon)) ||
                info.processName.lowercased().contains(normalized) ||
                info.executablePath.lowercased().contains(normalized) ||
                info.user.lowercased().contains(normalized) ||
                info.category.rawValue.lowercased().contains(normalized) ||
                addrLower.contains(normalized)
        }
    }

    public var body: some View {
        KKFloatingPageShell("流量与端口") {
            Button(module.isLoadingPorts ? "扫描中…" : "刷新") {
                module.refreshListeningPorts()
            }
            .buttonStyle(KKSecondaryButtonStyle())
            .disabled(module.isLoadingPorts)
        } content: {
            KKModuleDisabledBanner(moduleId: module.id, moduleName: module.name)

            HStack(spacing: KKSpace.md) {
                KKPlatter {
                    VStack(alignment: .leading, spacing: KKSpace.xs) {
                        HStack(spacing: KKSpace.xs) {
                            Text("实时网速")
                                .font(KKFont.meta)
                                .foregroundStyle(KKTheme.textSecondary)
                            Spacer()
                            if !module.primaryInterfaceName.isEmpty {
                                KKStateBadge(module.primaryInterfaceName, tone: .neutral)
                            }
                        }
                        HStack(spacing: KKSpace.lg) {
                            HStack(spacing: KKSpace.xs) {
                                Image(systemName: "arrow.down")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(KKTheme.accent)
                                Text(KKFormat.speed(module.rxBytesPerSec))
                                    .font(KKFont.titleNumeric)
                            }
                            HStack(spacing: KKSpace.xs) {
                                Image(systemName: "arrow.up")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(KKTheme.textSecondary)
                                Text(KKFormat.speed(module.txBytesPerSec))
                                    .font(KKFont.titleNumeric)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                KKPlatter {
                    VStack(alignment: .leading, spacing: KKSpace.xs) {
                        Text("今日累计流量")
                            .font(KKFont.meta)
                            .foregroundStyle(KKTheme.textSecondary)
                        HStack(spacing: KKSpace.lg) {
                            HStack(spacing: KKSpace.xs) {
                                Text("下载")
                                    .font(KKFont.meta)
                                    .foregroundStyle(KKTheme.textSecondary)
                                Text(KKFormat.bytes(module.todayRxBytes))
                                    .font(KKFont.titleNumeric)
                            }
                            HStack(spacing: KKSpace.xs) {
                                Text("上传")
                                    .font(KKFont.meta)
                                    .foregroundStyle(KKTheme.textSecondary)
                                Text(KKFormat.bytes(module.todayTxBytes))
                                    .font(KKFont.titleNumeric)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            KKGroupedSection(padding: 0) {
                VStack(alignment: .leading, spacing: KKSpace.sm) {
                    HStack(spacing: KKSpace.md) {
                        Text("TCP 监听端口")
                            .font(KKFont.section)
                        Text(verbatim: "\(filteredPorts.count) 项")
                            .font(KKFont.metaNumeric)
                            .foregroundStyle(KKTheme.textSecondary)
                        Spacer()

                        KKSearchField(text: $searchText, placeholder: "按端口、路径或进程名筛选")
                            .frame(width: 224)
                    }

                    categoryFilterBar
                }
                .padding(KKSpace.md)

                KKHairlineDivider()

                if let err = module.lastPortsError {
                    HStack(spacing: KKSpace.md) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 13, weight: .medium))
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(KKTheme.statusDanger)
                        Text(err)
                            .font(KKFont.meta)
                            .foregroundStyle(KKTheme.statusDanger)
                            .lineLimit(2)
                        Spacer(minLength: KKSpace.sm)
                        Button("重试") {
                            module.refreshListeningPorts()
                        }
                        .buttonStyle(KKSecondaryButtonStyle())
                    }
                    .padding(KKSpace.md)
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else if filteredPorts.isEmpty {
                    let hasFilter = !searchText.isEmpty || selectedCategory != nil
                    KKEmptyState(
                        icon: "network",
                        title: module.isLoadingPorts ? "正在扫描监听端口…" : "未找到匹配的监听端口",
                        actionTitle: module.isLoadingPorts ? nil : (hasFilter ? "清空筛选" : "刷新")
                    ) {
                        if hasFilter {
                            searchText = ""
                            selectedCategory = nil
                        } else {
                            module.refreshListeningPorts()
                        }
                    }
                } else {
                    LazyVStack(spacing: 0) {
                        portTableHeader
                        KKHairlineDivider()
                        ForEach(Array(filteredPorts.enumerated()), id: \.element.id) { index, item in
                            portRow(item)
                            if index < filteredPorts.count - 1 {
                                KKHairlineDivider()
                            }
                        }
                    }
                }
            }
        }
        .onAppear {
            module.refreshListeningPorts()
        }
        .alert("结束监听进程", isPresented: Binding(
            get: { confirmingKill != nil },
            set: { if !$0 { confirmingKill = nil } }
        )) {
            Button("取消", role: .cancel) { confirmingKill = nil }
            Button("结束进程", role: .destructive) {
                if let target = confirmingKill {
                    performKill(target)
                }
                confirmingKill = nil
            }
        } message: {
            if let target = confirmingKill {
                let pathLine = target.executablePath.isEmpty ? "" : "\n\(target.executablePath)"
                Text(verbatim: "确定结束 \(target.processName)（PID \(target.pid)，端口 :\(target.port)）？\(pathLine)")
            }
        }
    }

    // MARK: - Category Filter Chips (`PortKiller` ProcessType Filter Parity)

    private var categoryFilterBar: some View {
        let counts = categoryCounts
        return HStack(spacing: KKSpace.xs) {
            filterChip(
                title: "全部",
                icon: nil,
                count: module.listeningPorts.count,
                isSelected: selectedCategory == nil
            ) {
                selectedCategory = nil
            }

            ForEach(PortProcessCategory.allCases) { cat in
                let count = counts[cat] ?? 0
                filterChip(
                    title: cat.rawValue,
                    icon: cat.icon,
                    count: count,
                    isSelected: selectedCategory == cat
                ) {
                    selectedCategory = (selectedCategory == cat) ? nil : cat
                }
            }

            Spacer(minLength: 0)
        }
    }

    private func filterChip(
        title: String,
        icon: String?,
        count: Int,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 10, weight: .medium))
                }
                Text(title)
                    .font(KKFont.metaMedium)
                    .lineLimit(1)
                Text(verbatim: "\(count)")
                    .font(KKFont.metaNumeric)
                    .foregroundStyle(isSelected ? Color.white.opacity(0.85) : KKTheme.textTertiary)
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? Color.white : KKTheme.textSecondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(
                Capsule()
                    .fill(isSelected ? KKTheme.accent : Color.primary.opacity(0.06))
            )
            .overlay(
                Capsule()
                    .strokeBorder(isSelected ? KKTheme.accent.opacity(0.5) : KKTheme.hairlineSeparator, lineWidth: 0.75)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Port Table Header & Expandable Process Rows

    private var portTableHeader: some View {
        HStack(spacing: KKSpace.md) {
            Text("端口")
                .lineLimit(1)
                .frame(width: 78, alignment: .leading)
            Text("进程")
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("PID")
                .lineLimit(1)
                .frame(width: 64, alignment: .leading)
            Text("监听地址")
                .lineLimit(1)
                .frame(width: 118, alignment: .leading)
            Text("操作")
                .lineLimit(1)
                .frame(width: 136, alignment: .trailing)
        }
        .font(KKFont.metaMedium)
        .foregroundStyle(KKTheme.textSecondary)
        .padding(.horizontal, KKSpace.md)
        .padding(.vertical, 8)
    }

    private func portRow(_ info: ListeningPortInfo) -> some View {
        let isOwn = info.pid == ProcessInfo.processInfo.processIdentifier
        let isExpanded = (expandedRowID == info.id)
        let isHovered = (hoveredRowID == info.id)

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: KKSpace.md) {
                // Clickable `:port` badge copies `:port` on click
                Button {
                    copyToPasteboard(":\(info.port)", toast: "已复制端口 :\(info.port)")
                } label: {
                    HStack(spacing: 3) {
                        Text(verbatim: ":\(info.port)")
                            .font(KKFont.bodyMediumNumeric)
                            .foregroundStyle(KKTheme.textPrimary)
                        if isHovered {
                            Image(systemName: "doc.on.doc")
                                .font(.system(size: 10))
                                .foregroundStyle(KKTheme.textTertiary)
                        }
                    }
                    .frame(width: 78, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("复制 :\(info.port)")
                .accessibilityLabel("复制端口 :\(info.port)")

                // Process name + category badge + binary path preview (click to expand full lineage/path)
                Button {
                    expandedRowID = isExpanded ? nil : info.id
                } label: {
                    HStack(spacing: KKSpace.xs) {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(KKTheme.textTertiary)
                            .frame(width: 10)

                        VStack(alignment: .leading, spacing: 1.5) {
                            HStack(spacing: 6) {
                                Text(info.processName)
                                    .font(KKFont.bodyMedium)
                                    .foregroundStyle(KKTheme.textPrimary)
                                    .lineLimit(1)

                                KKStateBadge(
                                    info.category.rawValue,
                                    tone: badgeTone(for: info.category)
                                )
                            }

                            if !info.executablePath.isEmpty {
                                Text(info.executablePath)
                                    .font(KKFont.monoMeta)
                                    .foregroundStyle(KKTheme.textTertiary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(hoverSummary(for: info))
                .accessibilityLabel(isExpanded ? "收起 \(info.processName) 详情" : "展开 \(info.processName) 详情")

                Text(verbatim: "\(info.pid)")
                    .font(KKFont.bodyNumeric)
                    .foregroundStyle(KKTheme.textSecondary)
                    .frame(width: 64, alignment: .leading)

                Text(info.address)
                    .font(KKFont.monoMetaNumeric)
                    .foregroundStyle(KKTheme.textSecondary)
                    .lineLimit(1)
                    .frame(width: 118, alignment: .leading)

                HStack(spacing: 6) {
                    if let browserURL = info.localhostBrowserURL {
                        Button {
                            NSWorkspace.shared.open(browserURL)
                        } label: {
                            Image(systemName: "safari")
                                .font(.system(size: 12, weight: .medium))
                                .frame(width: 24, height: 24)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(KKTheme.accent)
                        .help("在浏览器打开 \(browserURL.absoluteString)")
                        .accessibilityLabel("在浏览器打开")
                    }

                    Button {
                        copyToPasteboard(":\(info.port)", toast: "已复制端口 :\(info.port)")
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 11.5, weight: .medium))
                            .frame(width: 22, height: 24)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(KKTheme.textSecondary)
                    .help("复制 :\(info.port)")
                    .accessibilityLabel("复制端口")

                    if isOwn {
                        Text("当前应用")
                            .font(KKFont.meta)
                            .foregroundStyle(KKTheme.textTertiary)
                            .frame(minWidth: 68, alignment: .trailing)
                    } else {
                        Button(killingPID == info.pid ? "终止中…" : "结束进程") {
                            confirmingKill = info
                        }
                        .buttonStyle(KKDestructiveButtonStyle())
                        .disabled(killingPID == info.pid)
                    }
                }
                .frame(width: 136, alignment: .trailing)
            }
            .padding(.horizontal, KKSpace.md)
            .padding(.vertical, 7)

            if isExpanded {
                expandedProcessDetails(info)
            }
        }
        .background(isHovered ? KKTheme.elevatedBackground.opacity(0.45) : Color.clear)
        .onHover { hovering in
            hoveredRowID = hovering ? info.id : (hoveredRowID == info.id ? nil : hoveredRowID)
        }
    }

    private func expandedProcessDetails(_ info: ListeningPortInfo) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if !info.executablePath.isEmpty {
                HStack(alignment: .center, spacing: KKSpace.sm) {
                    Text("二进制路径")
                        .font(KKFont.metaMedium)
                        .foregroundStyle(KKTheme.textSecondary)
                        .frame(width: 64, alignment: .leading)

                    Text(info.executablePath)
                        .font(KKFont.monoMeta)
                        .foregroundStyle(KKTheme.textPrimary)
                        .textSelection(.enabled)
                        .lineLimit(2)
                        .truncationMode(.middle)

                    Spacer(minLength: KKSpace.xs)

                    Button("复制路径") {
                        copyToPasteboard(info.executablePath, toast: "已复制可执行文件路径")
                    }
                    .buttonStyle(.plain)
                    .font(KKFont.metaMedium)
                    .foregroundStyle(KKTheme.accent)
                    .lineLimit(1)

                    if FileManager.default.fileExists(atPath: info.executablePath) {
                        Button("在访达显示") {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: info.executablePath)])
                        }
                        .buttonStyle(.plain)
                        .font(KKFont.metaMedium)
                        .foregroundStyle(KKTheme.textSecondary)
                        .lineLimit(1)
                    }
                }
            }

            HStack(spacing: KKSpace.lg) {
                if !info.user.isEmpty {
                    HStack(spacing: 4) {
                        Text("所属用户")
                            .font(KKFont.metaMedium)
                            .foregroundStyle(KKTheme.textSecondary)
                        Text(info.user)
                            .font(KKFont.monoMeta)
                            .foregroundStyle(KKTheme.textPrimary)
                    }
                }

                if info.parentPID > 0 {
                    HStack(spacing: 4) {
                        Text("父进程")
                            .font(KKFont.metaMedium)
                            .foregroundStyle(KKTheme.textSecondary)
                        let parentLabel = info.parentName.isEmpty
                            ? "PID \(info.parentPID)"
                            : "\(info.parentName) (PID \(info.parentPID))"
                        Text(verbatim: parentLabel)
                            .font(KKFont.monoMeta)
                            .foregroundStyle(KKTheme.textPrimary)
                    }
                }

                if !info.workingDirectory.isEmpty && info.workingDirectory != "/" {
                    HStack(spacing: 4) {
                        Text("工作目录")
                            .font(KKFont.metaMedium)
                            .foregroundStyle(KKTheme.textSecondary)
                        Text(info.workingDirectory)
                            .font(KKFont.monoMeta)
                            .foregroundStyle(KKTheme.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            }

            if !info.commandLine.isEmpty && info.commandLine != info.executablePath {
                HStack(alignment: .top, spacing: KKSpace.sm) {
                    Text("启动命令")
                        .font(KKFont.metaMedium)
                        .foregroundStyle(KKTheme.textSecondary)
                        .frame(width: 64, alignment: .leading)
                    Text(info.commandLine)
                        .font(KKFont.monoMeta)
                        .foregroundStyle(KKTheme.textSecondary)
                        .textSelection(.enabled)
                        .lineLimit(2)
                }
            }
        }
        .padding(.horizontal, KKSpace.md + 22)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(KKTheme.elevatedBackground.opacity(0.65))
    }

    private func badgeTone(for category: PortProcessCategory) -> KKStateBadge.Tone {
        switch category {
        case .webFrontend: return .accent
        case .database: return .warning
        case .aiMCP: return .success
        case .devService: return .neutral
        case .systemOther: return .neutral
        }
    }

    private func hoverSummary(for info: ListeningPortInfo) -> String {
        var lines: [String] = ["\(info.processName) (PID \(info.pid)) · \(info.category.rawValue)"]
        if !info.executablePath.isEmpty {
            lines.append("路径: \(info.executablePath)")
        }
        if !info.user.isEmpty || info.parentPID > 0 {
            let u = info.user.isEmpty ? "-" : info.user
            let p = info.parentPID > 0
                ? (info.parentName.isEmpty ? "PID \(info.parentPID)" : "\(info.parentName) (\(info.parentPID))")
                : "-"
            lines.append("用户: \(u) · 父进程: \(p)")
        }
        return lines.joined(separator: "\n")
    }

    private func copyToPasteboard(_ text: String, toast: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        HUDToast.shared.show(toast, style: .success)
    }

    private func performKill(_ target: ListeningPortInfo) {
        killingPID = target.pid
        Task {
            do {
                let signal = try await module.killProcess(pid: target.pid)
                killingPID = nil
                HUDToast.shared.show(
                    "已终止 \(target.processName) (PID \(target.pid), :\(target.port), \(signal))",
                    style: .success
                )
                module.refreshListeningPorts()
            } catch {
                killingPID = nil
                HUDToast.shared.show(error.localizedDescription, style: .error)
            }
        }
    }
}
