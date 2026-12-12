# kkTools

轻量级、纯原生 macOS 效率工具套件——**零第三方依赖**，仅基于 Apple 系统框架（Swift 5 / AppKit + SwiftUI / ScreenCaptureKit / Vision / Network / IOKit / FinderSync）与 `libsqlite3`，面向 macOS 14.0+（Apple Silicon `arm64`，深度适配 macOS 26+ 原生液态玻璃 Liquid Glass 视觉语言）。

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![Platform](https://img.shields.io/badge/macOS-14.0%2B%20(arm64)-black.svg)](#安装与构建)

---

## 核心模块（13 大原生工具）

- **用机时长 (`usage`)**：5 秒低功耗轮询，离座自动回溯扣减，区分主动操作与媒体观看，支持自定义切日时间（默认 04:00），事件驱动采集 Safari / Edge / Arc / Brave 域名（自动跳过无痕窗口）。
- **剪贴板与片段 (`clipboard`)**：基于 `NSPasteboard.changeCount` 零轮询负载监听，支持文本 / 图片 / 文件与 SQLite FTS5 全文检索、常用片段置顶、左侧列表双击即复制，自动跳过 Apple 密码 / 1Password / Bitwarden / KeePassXC / 钥匙串等隐私应用。
- **截图与识别 (`capture`)**：多屏 `ScreenCaptureKit` 全屏就地冻结截图、窗口自动吸边、十字线与 11×11 像素放大镜取色、双行深色液态玻璃浮动工具栏（矩形 / 圆形 / 直线 / 箭头 / 绘画 / 荧光笔 / 中文 IME 文本 / 数字点 / 方块与磨砂双样式马赛克 / 独立二维码识别 / 圆角 / 1px 描边 / AirDrop）、增强桌面钉图（拖拽边缘缩放、滚轮/捏合缩放、`⌘ + 滚轮` 透明度、悬停关闭）、Apple `Vision` 离线中英日 OCR 与二维码扫描。
- **访达右键模板 (`finder`)**：内置沙盒 `FinderSync` 扩展（Word / Excel / PowerPoint / TXT / Markdown / 文件夹 + 自定义模板目录 `~/.kktool/templates/`、在此打开终端、用编辑器打开、复制路径）。
- **久坐与番茄 (`standlock`)**：支持「久坐提醒」与「番茄钟」双模式切换（含菜单栏直切），内置 25 组中文拉伸与护眼引导、进程级智能会议识别（自动排除语音输入法）、温和 / 确认（23 字长句防粘贴且完美支持中文输入法 + 10 秒长按跳过）/ 严格 3 档强度，以及顶部菜单栏实时倒计时。
- **精选壁纸 (`wallpaper`)**：多屏横竖屏独立壁纸管理与自动轮换，默认展示「最新」，接入 Picsum、Unsplash 官方 5K API、Pexels 官方 API 与 Bing 4K UHD，支持本地画廊与收藏。
- **快捷键与触发 (`quick_shortcuts`)**：融合全局快捷键管理、应用直达（前置自动隐藏）与快捷键面板递归分组按键树，兼容上游 `mikker/LeaderKey` JSON 导入导出。
- **菜单栏设置 (`menubar_hider`)**：自定义菜单栏图标（徽章 / SF Symbol / 纯文本 / 隐藏）、15 项可排序实时指标显示，以及纯原生 Hidden Bar 菜单栏收纳（支持始终隐藏区与多显示器自适应）。
- **局域网唤醒 (`wol`)**：物理网卡绑定 BSD UDP 广播 102 字节魔术包（绕过 TUN/VPN 路由干扰），支持 ARP 局域网扫描、TCP/ICMP 在线状态探测与唤醒后轮询。
- **防休眠 (`caffeinate`)**：原生 `IOPMAssertion` 零子进程防休眠，支持定时、永久与电池低电量自动保护。
- **流量与端口 (`netports`)**：基于 `SCDynamicStore` 与 64 位 `RTM_IFINFO2` 的低开销实时网速监控与每日流量统计，按需扫描本机监听 TCP/UDP 端口并安全结束进程。
- **温控与风扇 (`thermal`)**：纯 Swift `IOKit AppleSMC` 动态枚举 Apple Silicon 传感器与风扇，支持无风扇机型自动适配、PCHIP 平滑温控曲线、外置硬盘 SMART/NVMe 温度监控与分时段定时调速。
- **窗口分屏 (`windowsnap`)**：`AXUIElement` 轻量全局分屏（左右半屏、上下半屏、居中、最大化、跨屏移动与还原）。
- **内建本地 MCP 服务**：仅监听 `127.0.0.1:18220`，提供 34 个只读/可控写工具，同时支持 Streamable HTTP (`POST /mcp`)、SSE (`GET /sse`) 与 `kktool-mcp` stdio 桥接。
- **自动更新（中国大陆镜像优先）**：首次启动默认开启后台静默检查，优先经由中国大陆加速镜像（EdgeOne / gh-proxy / ghfast / jsDelivr CN）获取清单与下载更新包，失败自动回退 GitHub 官方源，强制校验 **SHA-256** 与 `codesign` 完整性后原子替换重启。

---

## 安装与构建

### 方式一：直接下载（推荐）

前往 [GitHub Releases](https://github.com/intelKANG/kkTools/releases) 下载最新 `kkTools-vX.Y.Z-arm64.dmg`，双击挂载后将 `kkTools.app` 拖入 `Applications` 即可使用。

> 如未经过 Apple 公证（Notarization），首次打开若遇到 macOS 门禁提示，可在终端执行：
> ```bash
> xattr -dr com.apple.quarantine /Applications/kkTools.app
> ```

### 方式二：源码编译

需要 macOS 14.0+、Apple Silicon (`arm64`) 与 Xcode Command Line Tools（推荐使用 macOS 26+ SDK 以启用完整原生液态玻璃效果）：

```bash
# 1. 编译、生成图标并完成代码签名（自动识别本机证书，无证书时使用 ad-hoc 签名）
./Scripts/build.sh

# 2. 编译并安装到 /Applications/kkTools.app（自动注册 FinderSync 扩展并重启）
./Scripts/build.sh --install

# 3. 编译、签名并打包 Release DMG（输出 SHA-256 供 updates/latest.json 使用）
./Scripts/build.sh --package
```

常用参数：
- `--debug`：关闭优化加速本地增量编译
- `--regen-icon`：重新生成 `Resources/kkTool.icns`
- `--mcp-only`：仅编译 `kktool-mcp` stdio 桥接程序
- `--no-sign`：使用 ad-hoc 签名
- `--package`：生成已签名 `build/kkTools-v<version>-arm64.dmg` 并输出 SHA-256

---

## 数据目录

所有本地数据保存在 `~/.kktool/`（纯本地存储，无云端遥测）：
- `~/.kktool/kktool.db`：SQLite WAL 数据库（用机记录、剪贴板与 FTS5 索引、WoL 设备、每日流量）
- `~/.kktool/config.json`：模块开关、快捷键、菜单栏显示配置、MCP 权限与自动更新设置
- `~/.kktool/capture_config.json` / `standlock_config.json` / `wallpaper_config.json` / `fan_config.json` / `quick_shortcuts.json`：各模块独立配置
- `~/.kktool/templates/`：访达右键新建文件模板目录（放入任意文件即可自动出现在右键菜单）

---

## 连接 AI 客户端（MCP）

确保 `kkTools.app` 正在运行并在「AI 与 MCP」中开启了 MCP 服务（默认端口 `18220`），也可直接点击页面中的「复制 AI 指令词」发送给任意 AI 客户端完成自动接入。

### 方式一：stdio（通用，兼容 Claude Code / Cursor / Codex / Antigravity）

```json
{
  "mcpServers": {
    "kkTools": {
      "command": "/Applications/kkTools.app/Contents/MacOS/kktool-mcp"
    }
  }
}
```

### 方式二：Streamable HTTP / SSE

- Streamable HTTP：`http://127.0.0.1:18220/mcp`
- SSE：`http://127.0.0.1:18220/sse`
- 健康检查：`http://127.0.0.1:18220/health`

```bash
curl -s http://127.0.0.1:18220/health
/Applications/kkTools.app/Contents/MacOS/kktool-mcp --health
```

---

## 权限说明

- **辅助功能 (Accessibility)**：用于窗口标题统计、窗口分屏与剪贴板直接粘贴。
- **屏幕录制 (Screen Recording)**：用于区域截图、桌面贴图、离线 OCR 与二维码扫描。
- **本地网络 (Local Network)**：用于局域网唤醒 (WoL) 广播与设备在线探测。
- **自动化 (Automation)**：用于读取浏览器当前域名及配合访达快捷新建。
- **访达扩展 (FinderSync)**：在「系统设置 → 通用 → 登录项与扩展 → 访达扩展」中勾选 `kkTools`。

---

## 鸣谢（Acknowledgments）

kkTools 在架构设计、交互理念与底层 macOS 系统 API 实践上，吸收并致谢以下优秀开源项目与社区生态：

| 项目 / 来源 | 协议 | 致谢说明 |
| :--- | :--- | :--- |
| [StandLock](https://github.com/yagizdo/StandLock) (`yagizdo/StandLock`) | MIT | 久坐提醒 3 档约束强度、25 组拉伸护眼动作与离座/通话推迟设计参考 |
| [Hidden Bar](https://github.com/dwarvesf/hidden) (`dwarvesf/hidden`) | MIT | 菜单栏分隔符折叠与常隐双分区交互理念 |
| [Leader Key](https://github.com/mikker/LeaderKey.app) (`mikker/LeaderKey.app`) | MIT | 递归按键树交互范式与 JSON 配置互操作格式 |
| [Thor](https://github.com/gbammc/Thor) (`gbammc/Thor`) | MIT | 全局直达快捷键与前置应用一键切换隐藏体验 |
| [Stats](https://github.com/exelban/stats) (`exelban/stats`) | MIT | `SCDynamicStore` 物理主网卡解析与 64 位 `RTM_IFINFO2` 流量采样思路 |
| [Port Killer](https://github.com/productdevbook/port-killer) (`productdevbook/port-killer`) | MIT | 本地监听端口扫描与进程工作目录关联方案 |
| [KeepingYouAwake](https://github.com/newmarcel/KeepingYouAwake) (`newmarcel/KeepingYouAwake`) | MIT | 防休眠定时与电池电量保护设计参考 |
| [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts) (`sindresorhus/KeyboardShortcuts`) | MIT | 原生 AppKit 快捷键录制器（`RecorderCocoa`）事件监听模式 |
| [Picsum Photos](https://picsum.photos) / [Unsplash](https://unsplash.com) / [Pexels](https://www.pexels.com) / Bing UHD | Public APIs | 精选壁纸画廊多源公开图片接口 |
| Apple 原生框架 & macOS 效率工具社区 | — | SwiftUI / AppKit / ScreenCaptureKit / Vision / IOKit / Network / FinderSync，以及 Maccy、Rectangle、Snipaste、HapiGo 等工具带来的交互启发 |

---

## 开源协议

本项目基于 [MIT License](LICENSE) 开源。
