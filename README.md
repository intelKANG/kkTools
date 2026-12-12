# kkTools

纯原生 macOS 效率工具箱。零第三方依赖，基于系统原生框架构建，内置本地 MCP 服务，面向 **macOS 14.0+（Apple Silicon）**。

[![Release](https://img.shields.io/github/v/release/intelKANG/kkTools?style=flat-square&label=Release)](https://github.com/intelKANG/kkTools/releases/latest)
[![Platform](https://img.shields.io/badge/macOS-14.0%2B%20Apple%20Silicon-black?style=flat-square)](#安装与更新)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue?style=flat-square)](LICENSE)

---

## 界面预览

<table>
  <tr>
    <td align="center" valign="middle">
      <img src="docs/screenshots/menubar-popover.png" height="320" alt="菜单栏弹窗" />
      <br /><sub>菜单栏控制中心</sub>
    </td>
    <td align="center" valign="middle">
      <img src="docs/screenshots/standlock.png" height="320" alt="久坐提醒与番茄钟" />
      <br /><sub>久坐提醒与番茄钟</sub>
    </td>
  </tr>
  <tr>
    <td align="center" valign="middle">
      <img src="docs/screenshots/thermal.png" width="440" alt="温控与风扇" />
      <br /><sub>Apple Silicon 温控与风扇曲线</sub>
    </td>
    <td align="center" valign="middle">
      <img src="docs/screenshots/ai-mcp.png" width="440" alt="AI 与 MCP" />
      <br /><sub>本地 MCP 服务与权限控制</sub>
    </td>
  </tr>
</table>

---

## 功能一览

| 模块 | 说明 |
| :--- | :--- |
| **用机时长** | 统计每日活跃时长、媒体观看与浏览器域名，离座自动扣减并自动跳过无痕窗口 |
| **剪贴板与片段** | 记录文本、图片与文件，支持全文检索、常用片段置顶、左侧双击即复制，自动避开密码类应用 |
| **截图与识别** | 多屏冻结截图、标注与方块/磨砂双样式马赛克、独立扫码与离线 OCR、可缩放桌面钉图、取色器 |
| **访达右键模板** | 访达右键新建常用办公/自定义模板文件，一键在此打开终端、用编辑器打开或复制路径 |
| **久坐与番茄** | 久坐提醒与番茄钟双模式（支持菜单栏直切），含 25 组护眼拉伸引导、3 档约束与通话自动推迟 |
| **精选壁纸** | 多屏横竖屏独立换图与定时轮换，支持 Picsum / Bing 4K / Unsplash / Pexels 及本地收藏 |
| **快捷键与触发** | 统一管理全局快捷键、应用一键直达与递归按键树（兼容 Leader Key JSON 导入导出） |
| **菜单栏设置** | 自定义菜单栏图标、15 项实时指标排序，以及原生菜单栏图标收纳与始终隐藏区 |
| **局域网唤醒** | 发送 Wake-on-LAN 魔术包（绕过 VPN 干扰），支持局域网扫描与在线状态探测 |
| **防休眠** | 原生防休眠开关，支持 30 分钟 / 1 小时 / 永久与低电量自动恢复休眠 |
| **流量与端口** | 实时网速与每日流量统计，按需查看本机监听端口并安全结束占用进程 |
| **温控与风扇** | 读取 Apple Silicon 传感器与外置硬盘温度，默认智能静音，支持自定义曲线与无风扇机型自动适配 |
| **窗口分屏** | 全局快捷键控制半屏、居中、最大化与跨屏移动 |
| **本地 MCP 服务** | 仅监听 `127.0.0.1:18220`，提供 34 个可分模块授权的工具，支持 `stdio`、Streamable HTTP 与 SSE |

---

## 安装与更新

1. 前往 [GitHub Releases](https://github.com/intelKANG/kkTools/releases/latest) 下载最新的 `kkTools-vX.Y.Z-arm64.dmg`。
2. 双击打开镜像，将 `kkTools.app` 拖入「应用程序（Applications）」即可。
3. **自动更新**：首次启动默认开启，优先经由国内加速镜像检查、校验并后台静默下载（失败自动回退 GitHub），可在「设置 → 软件更新」中随时开关或切换线路。

> 若首次打开出现 macOS 门禁提示，可在终端执行一次：
> ```bash
> xattr -dr com.apple.quarantine /Applications/kkTools.app
> ```

---

## 连接 AI（MCP）

在主面板打开「AI 与 MCP」并启用服务后，可直接点击 **「复制 AI 指令词」** 发送给支持 MCP 的 AI 客户端完成接入，或手动填写：

- **stdio**：`/Applications/kkTools.app/Contents/MacOS/kktool-mcp`
- **Streamable HTTP**：`http://127.0.0.1:18220/mcp`
- **SSE**：`http://127.0.0.1:18220/sse`

```json
{
  "mcpServers": {
    "kkTools": {
      "command": "/Applications/kkTools.app/Contents/MacOS/kktool-mcp"
    }
  }
}
```

---

## 源码构建

需要 macOS 14.0+（Apple Silicon）与 Xcode Command Line Tools：

```bash
./Scripts/build.sh            # 编译并签名（无证书时自动 ad-hoc 签名）
./Scripts/build.sh --install  # 编译、安装到 /Applications 并注册访达扩展
./Scripts/build.sh --package  # 打包已签名 DMG 并输出 SHA-256
```

---

## 本地数据与权限

所有数据与配置均保存在本机 `~/.kktool/`，无账号体系、无云端遥测。按需授予以下系统权限即可：

- **辅助功能**：窗口统计、窗口分屏与剪贴板直接粘贴
- **屏幕录制**：截图、钉图、离线 OCR 与扫码
- **本地网络**：局域网唤醒与设备在线探测
- **自动化 / 访达扩展**：读取前台浏览器域名，以及在「系统设置 → 通用 → 登录项与扩展 → 访达扩展」启用 `kkTools`

---

## 鸣谢

设计思路与部分系统能力参考并致谢以下开源项目与社区：

[StandLock](https://github.com/yagizdo/StandLock) (MIT) ·
[Hidden Bar](https://github.com/dwarvesf/hidden) (MIT) ·
[Leader Key](https://github.com/mikker/LeaderKey.app) (MIT) ·
[Thor](https://github.com/gbammc/Thor) (MIT) ·
[Stats](https://github.com/exelban/stats) (MIT) ·
[Port Killer](https://github.com/productdevbook/port-killer) (MIT) ·
[KeepingYouAwake](https://github.com/newmarcel/KeepingYouAwake) (MIT) ·
[KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts) (MIT) ·
[Picsum](https://picsum.photos) / [Unsplash](https://unsplash.com) / [Pexels](https://www.pexels.com) / Bing UHD

---

## 开源协议

基于 [MIT License](LICENSE) 开源。
