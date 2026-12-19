import AppKit
import Carbon
import SwiftUI

// MARK: - Floating Spotlight Clipboard Panel Controller (0% Idle GPU: Destroyed on Dismiss)

@MainActor
private final class ClipboardSpotlightKeyRelay: ObservableObject {
    var onMoveUp: (() -> Void)?
    var onMoveDown: (() -> Void)?
    var onCopySelected: (() -> Void)?
    var onPasteSelected: (() -> Void)?
    var onPastePlainSelected: (() -> Void)?
    var onFocusSearch: (() -> Void)?
}

@MainActor
public final class ClipboardPanelController: NSObject, NSWindowDelegate {
    public static let panelWidth: CGFloat = 720
    public static let panelHeight: CGFloat = 480

    private var panel: NSPanel?
    private var keyRelay: ClipboardSpotlightKeyRelay?
    private weak var module: ClipboardModule?
    private var localKeyMonitor: Any?
    private var isHiding = false

    public init(module: ClipboardModule) {
        self.module = module
        super.init()
    }

    deinit {
        if let monitor = localKeyMonitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    public var isVisible: Bool {
        panel?.isVisible ?? false
    }

    public var panelFrame: NSRect? {
        panel?.frame
    }

    public func toggle() {
        if isVisible {
            hide(restorePreviousApp: true)
        } else {
            show()
        }
    }

    public func show() {
        guard let module else { return }
        module.reloadCache()

        if let existing = panel {
            existing.setContentSize(NSSize(width: Self.panelWidth, height: Self.panelHeight))
            positionPanel(existing)
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            existing.invalidateShadow()
            DispatchQueue.main.async { [weak self] in
                self?.keyRelay?.onFocusSearch?()
            }
            return
        }

        isHiding = false
        let width = Self.panelWidth
        let height = Self.panelHeight
        let newPanel = ClipboardFloatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.isMovableByWindowBackground = true
        newPanel.level = .floating
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        newPanel.hasShadow = true
        newPanel.minSize = NSSize(width: width, height: height)
        newPanel.maxSize = NSSize(width: width, height: height)
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        newPanel.isReleasedWhenClosed = false
        newPanel.delegate = self

        let relay = ClipboardSpotlightKeyRelay()
        keyRelay = relay

        let rootView = ClipboardSpotlightView(
            module: module,
            keyRelay: relay,
            onDismiss: { [weak self] restoreFocus in
                self?.hide(restorePreviousApp: restoreFocus)
            }
        )
        let hosting = KKGlassHostingController(
            rootView: rootView,
            cornerRadius: KKSpace.radiusFloatingPanel,
            style: .regular,
            isInteractive: false,
            fallbackMaterial: .popover
        )
        hosting.hostingView.sizingOptions = []
        _ = hosting.view
        hosting.view.frame = NSRect(x: 0, y: 0, width: width, height: height)

        newPanel.contentViewController = hosting
        newPanel.setContentSize(NSSize(width: width, height: height))
        positionPanel(newPanel)
        panel = newPanel

        NSApp.activate(ignoringOtherApps: true)
        newPanel.makeKeyAndOrderFront(nil)
        newPanel.invalidateShadow()
        DispatchQueue.main.async { [weak relay] in
            relay?.onFocusSearch?()
        }

        if let existingMonitor = localKeyMonitor {
            NSEvent.removeMonitor(existingMonitor)
            localKeyMonitor = nil
        }

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let activePanel = self.panel, activePanel.isVisible else { return event }
            // Do not hijack keys while a modal sheet/alert (New/Edit Snippet or Delete Confirm) is attached
            guard activePanel.isKeyWindow, activePanel.attachedSheet == nil else { return event }
            // MUST pass through all keys untouched while Chinese Pinyin / Japanese IME has marked composition text
            if (activePanel.firstResponder as? NSTextView)?.hasMarkedText() == true {
                return event
            }

            let keyCode = Int(event.keyCode)
            let flags = event.modifierFlags
                .intersection(.deviceIndependentFlagsMask)
                .subtracting([.capsLock, .numericPad, .function])
            let nonShiftMods = flags.intersection([.command, .option, .control])

            if keyCode == kVK_Escape {
                self.hide(restorePreviousApp: true)
                return nil
            }
            if nonShiftMods.isEmpty && (keyCode == kVK_Return || keyCode == kVK_ANSI_KeypadEnter) {
                if flags.contains(.shift) {
                    self.keyRelay?.onPastePlainSelected?()
                } else {
                    self.keyRelay?.onPasteSelected?()
                }
                return nil
            }
            if nonShiftMods.isEmpty && keyCode == kVK_DownArrow {
                self.keyRelay?.onMoveDown?()
                return nil
            }
            if nonShiftMods.isEmpty && keyCode == kVK_UpArrow {
                self.keyRelay?.onMoveUp?()
                return nil
            }
            // Maccy-style Control+N / Control+P navigation
            if flags == .control, let ch = event.charactersIgnoringModifiers?.lowercased() {
                if ch == "n" {
                    self.keyRelay?.onMoveDown?()
                    return nil
                }
                if ch == "p" {
                    self.keyRelay?.onMoveUp?()
                    return nil
                }
            }
            if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "c" {
                // Allow normal copy if user explicitly selected text inside the search field or preview
                if let textView = activePanel.firstResponder as? NSTextView,
                   textView.selectedRange().length > 0 {
                    return event
                }
                self.keyRelay?.onCopySelected?()
                return nil
            }
            return event
        }
    }

    public func hide(restorePreviousApp: Bool = false) {
        if let monitor = localKeyMonitor {
            NSEvent.removeMonitor(monitor)
            localKeyMonitor = nil
        }
        guard let current = panel, !isHiding else { return }
        isHiding = true
        current.delegate = nil
        current.orderOut(nil)
        panel = nil
        keyRelay = nil

        if restorePreviousApp {
            _ = AppFocusTracker.shared.restoreLastExternalApp()
        }

        // Defer teardown past the current run-loop autorelease pool drain
        DispatchQueue.main.async { [weak self] in
            current.contentViewController = nil
            current.contentView = nil
            self?.isHiding = false
        }
    }

    public func windowDidResignKey(_ notification: Notification) {
        // Keep panel alive if focus moved to an attached sheet/alert (e.g. New/Edit Snippet)
        guard let current = panel, current.attachedSheet == nil else { return }
        hide(restorePreviousApp: false)
    }

    public func windowWillClose(_ notification: Notification) {
        hide(restorePreviousApp: false)
    }

    private func positionPanel(_ target: NSPanel) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        let frame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = NSSize(width: Self.panelWidth, height: Self.panelHeight)
        let x = round(frame.midX - size.width / 2)
        let desiredY = frame.midY - size.height / 2 + 56
        let clampedY = round(min(frame.maxY - size.height - 24, max(frame.minY + 32, desiredY)))
        target.setFrame(NSRect(x: x, y: clampedY, width: size.width, height: size.height), display: true)
    }
}

private final class ClipboardFloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

// MARK: - Floating Spotlight View

private struct ClipboardSpotlightView: View {
    @ObservedObject var module: ClipboardModule
    @ObservedObject var keyRelay: ClipboardSpotlightKeyRelay
    let onDismiss: (Bool) -> Void

    @FocusState private var isSearchFocused: Bool
    @State private var query: String = ""
    @State private var filter: ClipboardFilter = .all
    @State private var selectedIndex: Int = 0
    @State private var results: [ClipboardItem] = []
    @State private var showingNewSnippet = false
    @State private var editingSnippetItem: ClipboardItem?
    @State private var confirmingDeletePinned: ClipboardItem?

    var body: some View {
        VStack(spacing: 0) {
            // Search Bar (keeps direct @FocusState on TextField for instant NSTextView focus + Chinese IME support)
            HStack(spacing: KKSpace.sm) {
                HStack(spacing: KKSpace.xs + 2) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(KKTheme.textSecondary)
                    TextField("搜索剪贴板历史或常用片段…", text: $query)
                        .textFieldStyle(.plain)
                        .font(KKFont.body)
                        .focused($isSearchFocused)
                        .onSubmit {
                            pasteSelected(plainTextOnly: false)
                        }
                    if !query.isEmpty {
                        Button {
                            query = ""
                            isSearchFocused = true
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(KKTheme.textTertiary)
                        }
                        .buttonStyle(.plain)
                        .help("清空搜索")
                        .accessibilityLabel("清空搜索")
                    }
                }
                .padding(.horizontal, KKSpace.sm + 2)
                .padding(.vertical, 7)
                .background(
                    Capsule()
                        .fill(KKTheme.elevatedBackground.opacity(0.8))
                )
                .overlay(
                    Capsule()
                        .strokeBorder(KKTheme.glassPlatterBorder, lineWidth: 0.75)
                )

                KKKeycap("↑↓ 选择")
                KKKeycap("⌘C 复制")
                KKKeycap("↩ 粘贴")
                KKKeycap("⇧↩ 纯文本")
            }
            .padding(.horizontal, KKSpace.md)
            .padding(.vertical, 10)

            KKHairlineDivider()

            // Filter Bar + Quick New Snippet Action
            HStack(spacing: KKSpace.xs) {
                KKSegmentedControl(
                    items: ClipboardFilter.allCases,
                    selection: filter,
                    onSelect: { option in
                        filter = option
                        refreshResults()
                    },
                    title: { $0.title }
                )
                .controlSize(.small)

                Spacer()

                Button {
                    showingNewSnippet = true
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "plus")
                            .font(.system(size: 10, weight: .semibold))
                        Text("新建片段")
                            .lineLimit(1)
                    }
                }
                .buttonStyle(KKSecondaryButtonStyle())
                .controlSize(.small)

                Text(verbatim: "\(results.count) 条")
                    .font(KKFont.metaNumeric)
                    .foregroundStyle(KKTheme.textTertiary)
                    .lineLimit(1)
                    .padding(.leading, 4)
            }
            .padding(.horizontal, KKSpace.md)
            .padding(.vertical, 7)

            KKHairlineDivider()

            // Main Split: 276pt List + 443pt Rich Preview
            if results.isEmpty {
                KKEmptyState(
                    icon: "doc.on.clipboard",
                    title: query.isEmpty ? "暂无剪贴板记录" : "未找到匹配项",
                    detail: query.isEmpty ? "复制文本、图片或文件后将自动记录" : nil,
                    actionTitle: query.isEmpty ? "新建片段" : "清空搜索"
                ) {
                    if query.isEmpty {
                        showingNewSnippet = true
                    } else {
                        query = ""
                        isSearchFocused = true
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 0) {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(spacing: 2) {
                                ForEach(Array(results.enumerated()), id: \.element.id) { idx, item in
                                    ClipboardSpotlightRowView(
                                        item: item,
                                        isSelected: idx == selectedIndex,
                                        onSelect: {
                                            selectedIndex = idx
                                        },
                                        onDoubleClick: {
                                            selectedIndex = idx
                                            copySelected(plainTextOnly: false)
                                        },
                                        onPaste: {
                                            selectedIndex = idx
                                            pasteSelected(plainTextOnly: false)
                                        }
                                    )
                                    .id(idx)
                                }
                            }
                            .padding(KKSpace.sm)
                        }
                        .onChange(of: selectedIndex) { _, newVal in
                            proxy.scrollTo(newVal, anchor: .center)
                        }
                    }
                    .frame(width: 276)
                    .frame(maxHeight: .infinity)

                    Rectangle()
                        .fill(KKTheme.hairlineSeparator)
                        .frame(width: 0.5)

                    if results.indices.contains(selectedIndex) {
                        let current = results[selectedIndex]
                        ClipboardItemPreviewPane(
                            item: current,
                            richLabels: module.richFormatLabels(for: current),
                            showsPasteAction: true,
                            onPaste: { pasteSelected(plainTextOnly: false) },
                            onPastePlain: { pasteSelected(plainTextOnly: true) },
                            onCopyOnly: { copySelected(plainTextOnly: false) },
                            onCopyPlainOnly: { copySelected(plainTextOnly: true) },
                            onTogglePin: {
                                guard module.togglePin(id: current.id) else {
                                    HUDToast.shared.show("操作未完成，请重试", style: .error)
                                    return
                                }
                                refreshResults()
                            },
                            onEdit: (current.isPinned && current.contentType == .text) ? {
                                editingSnippetItem = current
                            } : nil,
                            onDelete: {
                                requestDelete(current)
                            }
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: ClipboardPanelController.panelWidth, height: ClipboardPanelController.panelHeight)
        .background(KKTheme.surfaceBackground.opacity(0.62), in: RoundedRectangle(cornerRadius: KKSpace.radiusFloatingPanel))
        .onAppear {
            refreshResults()
            isSearchFocused = true
            DispatchQueue.main.async {
                isSearchFocused = true
            }
            keyRelay.onFocusSearch = {
                isSearchFocused = true
            }
            keyRelay.onMoveDown = {
                if !results.isEmpty {
                    selectedIndex = min(results.count - 1, selectedIndex + 1)
                }
            }
            keyRelay.onMoveUp = {
                if !results.isEmpty {
                    selectedIndex = max(0, selectedIndex - 1)
                }
            }
            keyRelay.onCopySelected = {
                copySelected(plainTextOnly: false)
            }
            keyRelay.onPasteSelected = {
                pasteSelected(plainTextOnly: false)
            }
            keyRelay.onPastePlainSelected = {
                pasteSelected(plainTextOnly: true)
            }
        }
        .onChange(of: query) { _, _ in
            refreshResults()
        }
        .onChange(of: module.recentItems) { _, _ in
            refreshResults()
        }
        .sheet(isPresented: $showingNewSnippet) {
            SnippetEditorSheet(existing: nil) { title, text in
                guard module.createSnippet(title: title, text: text) != nil else { return false }
                refreshResults()
                HUDToast.shared.show("已保存常用片段", style: .success)
                return true
            }
        }
        .sheet(item: $editingSnippetItem) { target in
            SnippetEditorSheet(existing: target) { title, text in
                let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
                guard module.updateSnippet(
                    id: target.id,
                    title: trimmedTitle.isEmpty ? nil : trimmedTitle,
                    text: text
                ) else { return false }
                refreshResults()
                HUDToast.shared.show("已更新常用片段", style: .success)
                return true
            }
        }
        .alert("删除置顶片段", isPresented: Binding(
            get: { confirmingDeletePinned != nil },
            set: { if !$0 { confirmingDeletePinned = nil } }
        )) {
            Button("取消", role: .cancel) { confirmingDeletePinned = nil }
            Button("删除", role: .destructive) {
                if let target = confirmingDeletePinned {
                    guard module.deleteItem(id: target.id) else {
                        HUDToast.shared.show("操作未完成，请重试", style: .error)
                        return
                    }
                    refreshResults()
                    HUDToast.shared.show("已删除置顶片段", style: .info)
                }
                confirmingDeletePinned = nil
            }
        } message: {
            let label = confirmingDeletePinned?.snippetTitle ?? confirmingDeletePinned?.previewText ?? ""
            Text("将永久删除置顶片段「\(label.prefix(24))」，无法撤销。")
        }
    }

    private func refreshResults() {
        let fetched: [ClipboardItem]
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            fetched = module.fetchRecent(
                limit: 80,
                type: filter.contentType,
                pinnedOnly: filter == .pinned
            )
        } else {
            let searched = module.search(query: query, limit: 80, type: filter.contentType)
            fetched = filter == .pinned ? searched.filter(\.isPinned) : searched
        }
        results = fetched
        if selectedIndex >= fetched.count {
            selectedIndex = max(0, fetched.count - 1)
        }
    }

    private func requestDelete(_ item: ClipboardItem) {
        if item.isPinned {
            confirmingDeletePinned = item
        } else {
            guard module.deleteItem(id: item.id) else {
                HUDToast.shared.show("操作未完成，请重试", style: .error)
                return
            }
            refreshResults()
        }
    }

    private func pasteSelected(plainTextOnly: Bool) {
        guard results.indices.contains(selectedIndex) else { return }
        let item = results[selectedIndex]
        module.pasteItem(item, autoPaste: true, plainTextOnly: plainTextOnly)
    }

    private func copySelected(plainTextOnly: Bool) {
        guard results.indices.contains(selectedIndex) else { return }
        let item = results[selectedIndex]
        let ok = module.copyItemToPasteboard(item, plainTextOnly: plainTextOnly)
        onDismiss(true)
        if ok {
            HUDToast.shared.show(plainTextOnly ? "已复制纯文本" : "已复制到剪贴板", style: .success)
        } else {
            HUDToast.shared.show("原图片或文件已不存在", style: .warning)
        }
    }
}

// MARK: - Embedded Dashboard Clipboard & Snippets View

public struct ClipboardView: View {
    @ObservedObject private var module: ClipboardModule

    @State private var query: String = ""
    @State private var filter: ClipboardFilter = .all
    @State private var items: [ClipboardItem] = []
    @State private var selectedItemID: Int64?
    @State private var showingNewSnippet = false
    @State private var editingSnippetItem: ClipboardItem?
    @State private var confirmingDeletePinned: ClipboardItem?
    @State private var confirmingClear = false

    public init(module: ClipboardModule) {
        self.module = module
    }

    private var selectedItem: ClipboardItem? {
        if let id = selectedItemID, let matched = items.first(where: { $0.id == id }) {
            return matched
        }
        return items.first
    }

    public var body: some View {
        KKFloatingPageShell("剪贴板与片段", scrollable: false) {
            Button("新建片段") {
                showingNewSnippet = true
            }
            .buttonStyle(KKPrimaryButtonStyle())

            Button("清空历史") {
                confirmingClear = true
            }
            .buttonStyle(KKSecondaryButtonStyle())
            .disabled(module.totalCount == 0)
        } content: {
            VStack(alignment: .leading, spacing: KKSpace.md) {
                KKModuleDisabledBanner(moduleId: module.id, moduleName: module.name)

                HStack(spacing: KKSpace.sm) {
                    KKSearchField(text: $query, placeholder: "搜索历史或片段")
                        .frame(minWidth: 150, maxWidth: 320)

                    KKSegmentedControl(
                        items: ClipboardFilter.allCases,
                        selection: $filter,
                        title: { $0.title }
                    )

                    Spacer(minLength: KKSpace.xs)

                    Text(verbatim: "共 \(module.totalCount) 条")
                        .font(KKFont.metaNumeric)
                        .foregroundStyle(KKTheme.textSecondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }

                KKCard(padding: 0) {
                    if items.isEmpty {
                        KKEmptyState(
                            icon: "doc.on.clipboard",
                            title: query.isEmpty ? "剪贴板历史为空" : "未找到匹配内容"
                        )
                        .frame(maxHeight: .infinity)
                    } else {
                        HStack(spacing: 0) {
                            ScrollView {
                                LazyVStack(spacing: 2) {
                                    ForEach(items) { item in
                                        Button {
                                            selectedItemID = item.id
                                        } label: {
                                            embeddedRow(item, isSelected: selectedItem?.id == item.id)
                                        }
                                        .buttonStyle(.plain)
                                        .simultaneousGesture(
                                            TapGesture(count: 2).onEnded {
                                                selectedItemID = item.id
                                                if module.copyItemToPasteboard(item, plainTextOnly: false) {
                                                    HUDToast.shared.show("已复制到剪贴板", style: .success)
                                                } else {
                                                    HUDToast.shared.show("原图片或文件已不存在", style: .warning)
                                                }
                                            }
                                        )
                                    }
                                }
                                .padding(KKSpace.sm)
                            }
                            .frame(minWidth: 236, idealWidth: 274, maxWidth: 310)
                            .background(Color.primary.opacity(0.022))

                            Rectangle()
                                .fill(KKTheme.hairlineSeparator)
                                .frame(width: 0.5)

                            if let selected = selectedItem {
                                ClipboardItemPreviewPane(
                                    item: selected,
                                    richLabels: module.richFormatLabels(for: selected),
                                    showsPasteAction: false,
                                    onPaste: {},
                                    onPastePlain: {},
                                    onCopyOnly: {
                                        if module.copyItemToPasteboard(selected, plainTextOnly: false) {
                                            HUDToast.shared.show("已复制到剪贴板", style: .success)
                                        } else {
                                            HUDToast.shared.show("原图片或文件已不存在", style: .warning)
                                        }
                                    },
                                    onCopyPlainOnly: {
                                        if module.copyItemToPasteboard(selected, plainTextOnly: true) {
                                            HUDToast.shared.show("已复制纯文本", style: .success)
                                        } else {
                                            HUDToast.shared.show("原文件已不存在", style: .warning)
                                        }
                                    },
                                    onTogglePin: {
                                        guard module.togglePin(id: selected.id) else {
                                            HUDToast.shared.show("操作未完成，请重试", style: .error)
                                            return
                                        }
                                        refreshItems()
                                    },
                                    onEdit: (selected.isPinned && selected.contentType == .text) ? {
                                        editingSnippetItem = selected
                                    } : nil,
                                    onDelete: {
                                        if selected.isPinned {
                                            confirmingDeletePinned = selected
                                        } else {
                                            guard module.deleteItem(id: selected.id) else {
                                                HUDToast.shared.show("操作未完成，请重试", style: .error)
                                                return
                                            }
                                            refreshItems()
                                        }
                                    }
                                )
                            }
                        }
                    }
                }
                .frame(maxHeight: .infinity)
            }
            .padding(.horizontal, KKSpace.workspacePadding)
            .padding(.top, KKSpace.sm)
            .padding(.bottom, KKSpace.workspacePadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .onAppear {
            module.reloadCache()
            refreshItems()
        }
        .onChange(of: query) { _, _ in refreshItems() }
        .onChange(of: filter) { _, _ in refreshItems() }
        .onChange(of: module.recentItems) { _, _ in refreshItems() }
        .sheet(isPresented: $showingNewSnippet) {
            SnippetEditorSheet(existing: nil) { title, text in
                guard module.createSnippet(title: title, text: text) != nil else { return false }
                refreshItems()
                HUDToast.shared.show("已保存常用片段", style: .success)
                return true
            }
        }
        .sheet(item: $editingSnippetItem) { target in
            SnippetEditorSheet(existing: target) { title, text in
                let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
                guard module.updateSnippet(
                    id: target.id,
                    title: trimmedTitle.isEmpty ? nil : trimmedTitle,
                    text: text
                ) else { return false }
                refreshItems()
                HUDToast.shared.show("已更新常用片段", style: .success)
                return true
            }
        }
        .alert("删除置顶片段", isPresented: Binding(
            get: { confirmingDeletePinned != nil },
            set: { if !$0 { confirmingDeletePinned = nil } }
        )) {
            Button("取消", role: .cancel) { confirmingDeletePinned = nil }
            Button("删除", role: .destructive) {
                if let target = confirmingDeletePinned {
                    guard module.deleteItem(id: target.id) else {
                        HUDToast.shared.show("操作未完成，请重试", style: .error)
                        return
                    }
                    refreshItems()
                    HUDToast.shared.show("已删除置顶片段", style: .info)
                }
                confirmingDeletePinned = nil
            }
        } message: {
            let label = confirmingDeletePinned?.snippetTitle ?? confirmingDeletePinned?.previewText ?? ""
            Text("将永久删除置顶片段「\(label.prefix(24))」，无法撤销。")
        }
        .alert("清空未置顶历史", isPresented: $confirmingClear) {
            Button("取消", role: .cancel) {}
            Button("清空历史", role: .destructive) {
                guard module.clearHistory(keepPinned: true) else {
                    HUDToast.shared.show("操作未完成，请重试", style: .error)
                    return
                }
                refreshItems()
                HUDToast.shared.show("已清空未置顶剪贴板历史", style: .info)
            }
        } message: {
            Text("置顶项目与常用片段将保留，其余历史记录会被永久删除。")
        }
    }

    private func embeddedRow(_ item: ClipboardItem, isSelected: Bool) -> some View {
        HStack(spacing: KKSpace.sm) {
            if let swatchColor = item.parsedHexColor {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color(nsColor: swatchColor))
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.22), lineWidth: 1)
                    )
                    .frame(width: 14, height: 14)
                    .frame(width: 16)
            } else if item.contentType == .file,
                      let firstPath = item.filePaths.first {
                ClipboardFileBadgeIcon(
                    path: firstPath,
                    size: 15,
                    fallbackSymbol: "doc",
                    fallbackColor: isSelected ? KKTheme.accent : KKTheme.textSecondary
                )
                .frame(width: 16)
            } else {
                let tint: Color = item.contentType == .image ? .teal : (item.isPinned ? .orange : .indigo)
                Image(systemName: item.contentType == .image ? "photo" : (item.contentType == .file ? "doc" : (item.isPinned ? "bookmark.fill" : "doc.text")))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(tint)
                    .frame(width: 26, height: 28)
                    .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 7))
                    .accessibilityHidden(true)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(item.previewText.replacingOccurrences(of: "\n", with: " "))
                    .font(KKFont.body)
                    .foregroundStyle(KKTheme.textPrimary)
                    .lineLimit(1)
                HStack(spacing: KKSpace.xs) {
                    Text(item.contentType.displayName)
                    if !item.sourceApp.isEmpty {
                        Text("·")
                        Text(item.sourceApp).lineLimit(1)
                    }
                    Spacer()
                    Text(KKFormat.relativeTime(item.createdAt.timeIntervalSince1970))
                }
                .font(KKFont.metaNumeric)
                .foregroundStyle(KKTheme.textTertiary)
            }

            if item.isPinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(KKTheme.accent)
            }
        }
        .padding(.horizontal, KKSpace.sm)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: KKSpace.radiusInner, style: .continuous)
                .fill(isSelected ? KKTheme.accentSubtle : Color.clear)
        )
        .overlay(alignment: .leading) {
            if isSelected {
                Capsule().fill(KKTheme.accent).frame(width: 3, height: 24)
            }
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .contentShape(Rectangle())
    }

    private func refreshItems() {
        let fetched: [ClipboardItem]
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            fetched = module.fetchRecent(
                limit: 120,
                type: filter.contentType,
                pinnedOnly: filter == .pinned
            )
        } else {
            let searched = module.search(query: query, limit: 120, type: filter.contentType)
            fetched = filter == .pinned ? searched.filter(\.isPinned) : searched
        }
        items = fetched
        if selectedItemID == nil || !fetched.contains(where: { $0.id == selectedItemID }) {
            selectedItemID = fetched.first?.id
        }
    }
}

// MARK: - Shared Subcomponents

private final class ClipboardPreviewImageCache: @unchecked Sendable {
    static let shared = ClipboardPreviewImageCache()
    private let cache = NSCache<NSString, NSImage>()

    private init() {
        cache.countLimit = 48
    }

    func image(forPath path: String) -> NSImage? {
        cache.object(forKey: path as NSString)
    }

    func store(_ image: NSImage, forPath path: String) {
        cache.setObject(image, forKey: path as NSString)
    }
}

private final class ClipboardFileMetadataBox: NSObject {
    let exists: Bool
    let icon: NSImage?

    init(exists: Bool, icon: NSImage?) {
        self.exists = exists
        self.icon = icon
    }
}

private final class ClipboardFileMetadataCache: @unchecked Sendable {
    static let shared = ClipboardFileMetadataCache()
    private let cache = NSCache<NSString, ClipboardFileMetadataBox>()

    private init() {
        cache.countLimit = 256
    }

    func cached(forPath path: String) -> (exists: Bool, icon: NSImage?)? {
        guard let box = cache.object(forKey: path as NSString) else { return nil }
        return (box.exists, box.icon)
    }

    func load(path: String) async -> (exists: Bool, icon: NSImage?) {
        if let hit = cached(forPath: path) {
            return hit
        }
        let result: (exists: Bool, icon: NSImage?) = await Task.detached(priority: .utility) {
            let exists = FileManager.default.fileExists(atPath: path)
            let icon = exists ? NSWorkspace.shared.icon(forFile: path) : nil
            return (exists, icon)
        }.value
        cache.setObject(ClipboardFileMetadataBox(exists: result.exists, icon: result.icon), forKey: path as NSString)
        return result
    }
}

private struct ClipboardFileBadgeIcon: View {
    let path: String
    let size: CGFloat
    let fallbackSymbol: String
    let fallbackColor: Color

    @State private var metadata: (exists: Bool, icon: NSImage?)?

    var body: some View {
        Group {
            if let icon = (metadata ?? ClipboardFileMetadataCache.shared.cached(forPath: path))?.icon {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: size, height: size)
            } else {
                Image(systemName: fallbackSymbol)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(fallbackColor)
            }
        }
        .task(id: path) {
            if let hit = ClipboardFileMetadataCache.shared.cached(forPath: path) {
                metadata = hit
                return
            }
            metadata = await ClipboardFileMetadataCache.shared.load(path: path)
        }
    }
}

private struct ClipboardSpotlightRowView: View {
    let item: ClipboardItem
    let isSelected: Bool
    let onSelect: () -> Void
    let onDoubleClick: () -> Void
    let onPaste: () -> Void

    @State private var isHovered = false

    private var fallbackSymbol: String {
        switch item.contentType {
        case .text: return item.isPinned ? "bookmark" : "doc.text"
        case .image: return "photo"
        case .file: return "doc"
        }
    }

    var body: some View {
        HStack(spacing: KKSpace.sm) {
            Button(action: onSelect) {
                HStack(spacing: KKSpace.sm) {
                    leadingBadge

                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.previewText.replacingOccurrences(of: "\n", with: " "))
                            .font(KKFont.body)
                            .foregroundStyle(KKTheme.textPrimary)
                            .lineLimit(1)
                        HStack(spacing: KKSpace.xs) {
                            if !item.sourceApp.isEmpty {
                                Text(item.sourceApp)
                                    .lineLimit(1)
                            }
                            Text("·")
                            Text(KKFormat.relativeTime(item.createdAt.timeIntervalSince1970))
                        }
                        .font(KKFont.metaNumeric)
                        .foregroundStyle(KKTheme.textTertiary)
                    }

                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .simultaneousGesture(
                TapGesture(count: 2).onEnded {
                    onDoubleClick()
                }
            )

            if isHovered || isSelected {
                Button(action: onPaste) {
                    Text("粘贴")
                        .lineLimit(1)
                }
                .buttonStyle(KKPrimaryButtonStyle())
                .controlSize(.small)
                .help("粘贴到上一个应用 (↩)")
            } else if item.isPinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(KKTheme.accent)
            }
        }
        .padding(.horizontal, KKSpace.sm)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: KKSpace.radiusInner, style: .continuous)
                .fill(isSelected ? KKTheme.accent.opacity(0.13) : (isHovered ? KKTheme.glassPlatterHover : Color.clear))
        )
        .overlay(alignment: .leading) {
            if isSelected {
                Capsule().fill(KKTheme.accent).frame(width: 3, height: 22)
            }
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .onHover { hovering in
            isHovered = hovering
        }
    }

    @ViewBuilder
    private var leadingBadge: some View {
        if let swatchColor = item.parsedHexColor {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(Color(nsColor: swatchColor))
                .overlay(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.22), lineWidth: 1)
                )
                .frame(width: 14, height: 14)
                .frame(width: 16)
        } else if item.contentType == .file, let firstPath = item.filePaths.first {
            ClipboardFileBadgeIcon(
                path: firstPath,
                size: 15,
                fallbackSymbol: "doc",
                fallbackColor: isSelected ? KKTheme.accent : KKTheme.textSecondary
            )
            .frame(width: 16)
        } else {
            Image(systemName: fallbackSymbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isSelected ? KKTheme.accent : KKTheme.textSecondary)
                .frame(width: 16)
        }
    }
}

private struct ClipboardPreviewFileRowView: View {
    let path: String

    @State private var metadata: (exists: Bool, icon: NSImage?)?

    private var resolved: (exists: Bool, icon: NSImage?) {
        metadata ?? ClipboardFileMetadataCache.shared.cached(forPath: path) ?? (true, nil)
    }

    var body: some View {
        let info = resolved
        HStack(spacing: KKSpace.sm) {
            if info.exists, let icon = info.icon {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 18, height: 18)
            } else if info.exists {
                Image(systemName: "doc")
                    .font(.system(size: 12))
                    .foregroundStyle(KKTheme.textSecondary)
                    .frame(width: 18, height: 18)
            } else {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 12))
                    .foregroundStyle(KKTheme.statusWarning)
                    .frame(width: 18, height: 18)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(URL(fileURLWithPath: path).lastPathComponent)
                    .font(KKFont.bodyMedium)
                    .foregroundStyle(info.exists ? KKTheme.textPrimary : KKTheme.textSecondary)
                    .lineLimit(1)
                Text(path)
                    .font(KKFont.monoMeta)
                    .foregroundStyle(KKTheme.textTertiary)
                    .textSelection(.enabled)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 4)

            if info.exists {
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                } label: {
                    Image(systemName: "arrow.right.circle")
                        .font(.system(size: 13))
                        .foregroundStyle(KKTheme.textSecondary)
                }
                .buttonStyle(.plain)
                .help("在访达中显示")
                .accessibilityLabel("在访达中显示")
            } else {
                Text("已移除")
                    .font(KKFont.meta)
                    .foregroundStyle(KKTheme.statusWarning)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .task(id: path) {
            if let hit = ClipboardFileMetadataCache.shared.cached(forPath: path) {
                metadata = hit
                return
            }
            metadata = await ClipboardFileMetadataCache.shared.load(path: path)
        }
    }
}

private enum ClipboardFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case pinned = "置顶"
    case text = "文本"
    case image = "图片"
    case file = "文件"

    var id: String { rawValue }
    var title: String { rawValue }

    var contentType: ClipboardContentType? {
        switch self {
        case .all, .pinned: return nil
        case .text: return .text
        case .image: return .image
        case .file: return .file
        }
    }
}

private struct ClipboardItemPreviewPane: View {
    let item: ClipboardItem
    let richLabels: [String]
    let showsPasteAction: Bool
    let onPaste: () -> Void
    let onPastePlain: () -> Void
    let onCopyOnly: () -> Void
    let onCopyPlainOnly: () -> Void
    let onTogglePin: () -> Void
    let onEdit: (() -> Void)?
    let onDelete: () -> Void

    @State private var useMonospace: Bool = false
    @State private var loadedImage: NSImage? = nil
    @State private var isLoadingImage: Bool = false

    private var imageTaskID: String {
        "\(item.id):\(item.imagePath ?? ""):\(item.thumbnailPath ?? "")"
    }

    private var imageDimensionLabel: String? {
        guard let img = loadedImage else { return nil }
        if let rep = img.representations.first, rep.pixelsWide > 0 && rep.pixelsHigh > 0 {
            return "\(rep.pixelsWide) × \(rep.pixelsHigh) px"
        }
        let w = Int(img.size.width.rounded())
        let h = Int(img.size.height.rounded())
        return (w > 0 && h > 0) ? "\(w) × \(h) pt" : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Preview Meta Header
            HStack(spacing: KKSpace.sm) {
                Text(item.contentType.displayName)
                    .font(KKFont.metaMedium)
                    .foregroundStyle(KKTheme.textSecondary)
                    .lineLimit(1)

                switch item.contentType {
                case .text:
                    let charCount = item.textContent.count
                    let lineCount = max(1, item.textContent.components(separatedBy: .newlines).count)
                    Text(verbatim: "· \(charCount) 字符 · \(lineCount) 行")
                        .font(KKFont.metaNumeric)
                        .foregroundStyle(KKTheme.textTertiary)
                        .lineLimit(1)

                    ForEach(richLabels, id: \.self) { badge in
                        Text(badge)
                            .font(KKFont.monoMetaNumeric)
                            .foregroundStyle(KKTheme.accent)
                            .lineLimit(1)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(
                                Capsule()
                                    .fill(KKTheme.accentSubtle)
                            )
                    }
                case .image:
                    if let dim = imageDimensionLabel {
                        Text(verbatim: "· \(dim)")
                            .font(KKFont.metaNumeric)
                            .foregroundStyle(KKTheme.textTertiary)
                            .lineLimit(1)
                    }
                case .file:
                    Text(verbatim: "· \(item.filePaths.count) 个文件")
                        .font(KKFont.metaNumeric)
                        .foregroundStyle(KKTheme.textTertiary)
                        .lineLimit(1)
                }

                Spacer()

                HStack(spacing: 6) {
                    if item.contentType == .file {
                        Button {
                            onCopyPlainOnly()
                        } label: {
                            Text("复制路径")
                                .lineLimit(1)
                        }
                        .buttonStyle(KKSecondaryButtonStyle())
                        .controlSize(.small)
                        .help("仅复制文件路径文本")
                    }

                    if item.contentType == .text {
                        if !richLabels.isEmpty {
                            Button {
                                if showsPasteAction {
                                    onPastePlain()
                                } else {
                                    onCopyPlainOnly()
                                }
                            } label: {
                                Text(showsPasteAction ? "纯文本粘贴" : "复制纯文本")
                                    .lineLimit(1)
                            }
                            .buttonStyle(KKSecondaryButtonStyle())
                            .controlSize(.small)
                            .help("去除格式，仅保留纯文本 (⇧↩)")
                        }

                        Button {
                            useMonospace.toggle()
                        } label: {
                            Text("等宽")
                                .lineLimit(1)
                        }
                        .buttonStyle(KKGlassCapsuleButtonStyle(isSelected: useMonospace, horizontalPadding: 8, verticalPadding: 3))
                    }
                }
            }
            .frame(minHeight: 24)
            .padding(.horizontal, KKSpace.md)
            .padding(.vertical, 7)

            KKHairlineDivider()

            ScrollView {
                VStack(alignment: .leading, spacing: KKSpace.sm) {
                    if let title = item.snippetTitle, !title.isEmpty {
                        Text(title)
                            .font(KKFont.section)
                            .foregroundStyle(KKTheme.textPrimary)
                    }

                    if let swatchColor = item.parsedHexColor {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color(nsColor: swatchColor))
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.18), lineWidth: 1)
                            )
                            .frame(width: 28, height: 28)
                    }

                    switch item.contentType {
                    case .text:
                        Text(item.textContent)
                            .font(useMonospace ? KKFont.monoBody : KKFont.body)
                            .foregroundStyle(KKTheme.textPrimary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    case .image:
                        if let nsImg = loadedImage {
                            Image(nsImage: nsImg)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(maxWidth: .infinity, maxHeight: 280)
                                .clipShape(RoundedRectangle(cornerRadius: KKSpace.radiusGroup, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: KKSpace.radiusGroup, style: .continuous)
                                        .strokeBorder(KKTheme.hairlineSeparator, lineWidth: 0.75)
                                )
                        } else if isLoadingImage {
                            ProgressView()
                                .controlSize(.small)
                                .frame(maxWidth: .infinity, minHeight: 120)
                        } else {
                            Text("图片文件不可用")
                                .font(KKFont.meta)
                                .foregroundStyle(KKTheme.textSecondary)
                        }
                    case .file:
                        KKGlassPlatter(cornerRadius: KKSpace.radiusInner, padding: 0) {
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(Array(item.filePaths.enumerated()), id: \.element) { idx, path in
                                    if idx > 0 {
                                        KKHairlineDivider(leadingInset: 36)
                                    }
                                    ClipboardPreviewFileRowView(path: path)
                                }
                            }
                        }
                    }
                }
                .padding(KKSpace.md)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            KKHairlineDivider()

            HStack(spacing: KKSpace.xs) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.sourceApp.isEmpty ? item.contentType.displayName : item.sourceApp)
                        .font(KKFont.metaMedium)
                        .foregroundStyle(KKTheme.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text(KKFormat.relativeTime(item.createdAt.timeIntervalSince1970))
                        .font(KKFont.metaNumeric)
                        .foregroundStyle(KKTheme.textTertiary)
                        .lineLimit(1)
                }
                .frame(minWidth: 72, maxWidth: .infinity, alignment: .leading)
                .layoutPriority(1)

                HStack(spacing: KKSpace.xs) {
                    Button(item.isPinned ? "取消置顶" : "置顶") {
                        onTogglePin()
                    }
                    .buttonStyle(KKSecondaryButtonStyle())
                    .controlSize(.small)

                    if let onEdit {
                        Button("编辑") {
                            onEdit()
                        }
                        .buttonStyle(KKSecondaryButtonStyle())
                        .controlSize(.small)
                    }

                    if showsPasteAction {
                        Button("复制") {
                            onCopyOnly()
                        }
                        .buttonStyle(KKSecondaryButtonStyle())
                        .controlSize(.small)

                        Button("粘贴") {
                            onPaste()
                        }
                        .buttonStyle(KKPrimaryButtonStyle())
                        .controlSize(.small)
                    } else {
                        Button("复制") {
                            onCopyOnly()
                        }
                        .buttonStyle(KKPrimaryButtonStyle())
                        .controlSize(.small)
                    }

                    Button {
                        onDelete()
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(item.isPinned ? KKTheme.statusDanger : KKTheme.textSecondary)
                            .frame(width: 14, height: 14)
                    }
                    .buttonStyle(KKIconGlassButtonStyle())
                    .controlSize(.small)
                    .help(item.isPinned ? "删除置顶片段" : "删除记录")
                    .accessibilityLabel(item.isPinned ? "删除置顶片段" : "删除记录")
                }
            }
            .frame(minHeight: 30)
            .padding(.horizontal, KKSpace.md)
            .padding(.vertical, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: imageTaskID) {
            guard item.contentType == .image else {
                loadedImage = nil
                isLoadingImage = false
                return
            }
            let primaryPath = item.imagePath
            let fallbackPath = item.thumbnailPath
            if let path = primaryPath, let cached = ClipboardPreviewImageCache.shared.image(forPath: path) {
                loadedImage = cached
                isLoadingImage = false
                return
            }
            if let path = fallbackPath, let cached = ClipboardPreviewImageCache.shared.image(forPath: path) {
                loadedImage = cached
                isLoadingImage = false
                return
            }
            loadedImage = nil
            isLoadingImage = true
            let decoded: (NSImage, String)? = await Task.detached(priority: .userInitiated) {
                if let fullPath = primaryPath, let img = NSImage(contentsOfFile: fullPath) {
                    return (img, fullPath)
                }
                if let thumbPath = fallbackPath, let img = NSImage(contentsOfFile: thumbPath) {
                    return (img, thumbPath)
                }
                return nil
            }.value
            guard !Task.isCancelled else { return }
            isLoadingImage = false
            if let (img, path) = decoded {
                ClipboardPreviewImageCache.shared.store(img, forPath: path)
                loadedImage = img
            }
        }
    }
}

private struct SnippetEditorSheet: View {
    @Environment(\.dismiss) private var dismiss

    let existing: ClipboardItem?
    let onSave: (String, String) -> Bool
    @State private var saveFailed = false

    @State private var title: String = ""
    @State private var content: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: KKSpace.lg) {
            KKEditorHeading(title: existing == nil ? "新建常用片段" : "编辑常用片段", symbol: "doc.on.clipboard", tint: .purple)

            VStack(alignment: .leading, spacing: KKSpace.md) {
                VStack(alignment: .leading, spacing: KKSpace.xs) {
                    Text("片段标题（可选）")
                        .font(KKFont.metaMedium)
                        .foregroundStyle(KKTheme.textSecondary)
                    TextField("例如 常用 SSH 命令", text: $title)
                        .textFieldStyle(.roundedBorder)
                        .font(KKFont.body)
                }

                VStack(alignment: .leading, spacing: KKSpace.xs) {
                    HStack {
                        Text("文本内容")
                        Spacer()
                        Text("\(content.count) 字").monospacedDigit()
                    }
                    .font(KKFont.metaMedium)
                    .foregroundStyle(KKTheme.textSecondary)
                    TextEditor(text: $content)
                        .font(KKFont.body)
                        .frame(height: 140)
                        .padding(4)
                        .background(
                            RoundedRectangle(cornerRadius: KKSpace.radiusInner, style: .continuous)
                                .fill(KKTheme.elevatedBackground)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: KKSpace.radiusInner, style: .continuous)
                                .strokeBorder(KKTheme.hairlineSeparator, lineWidth: 1)
                        )
                }
            }

            HStack {
                Spacer()
                HStack(spacing: KKSpace.sm) {
                    Button("取消") { dismiss() }
                        .buttonStyle(KKSecondaryButtonStyle())
                        .keyboardShortcut(.cancelAction)
                    Button("保存") {
                        if onSave(title, content) { dismiss() } else { saveFailed = true }
                    }
                    .buttonStyle(KKPrimaryButtonStyle())
                    .disabled(content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .padding(KKSpace.xl)
        .frame(width: 440)
        .alert("片段未保存", isPresented: $saveFailed) {
            Button("好", role: .cancel) {}
        } message: {
            Text("请检查是否已有相同的置顶内容、原片段是否仍在，以及磁盘空间是否足够。")
        }
        .onAppear {
            if let existing {
                title = existing.snippetTitle ?? ""
                content = existing.textContent
            }
        }
    }
}
