#!/usr/bin/env python3
"""
kkTool v1.1 End-to-End Build, Signing, Unit, Crash-Safety, FinderSync Desktop IPC,
Menu Bar, Clipboard Panel, iFanControl Thermal & MCP Verification Suite.
"""
import glob
import json
import os
import shutil
import socket
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
INSTALLED_APP = Path("/Applications/kkTools.app")
LEGACY_INSTALLED_APP = Path("/Applications/kkTool.app")
APP_BIN = INSTALLED_APP / "Contents" / "MacOS" / "kkTools"
MCP_BRIDGE = INSTALLED_APP / "Contents" / "MacOS" / "kktool-mcp"
MCP_BRIDGE_SYMLINK = INSTALLED_APP / "Contents" / "MacOS" / "kktools-mcp"
APPEX_BUNDLE = INSTALLED_APP / "Contents" / "PlugIns" / "kkToolsFinder.appex"
CONFIG_PATH = Path.home() / ".kktool" / "config.json"
TEMPLATES_DIR = Path.home() / ".kktool" / "templates"
DESKTOP_DIR = Path.home() / "Desktop"
DIAG_DIR = Path.home() / "Library" / "Logs" / "DiagnosticReports"
ARTIFACT_DIR = Path(os.environ.get("KKTOOL_ARTIFACT_DIR", str(Path(tempfile.gettempdir()) / "kktools_e2e_artifacts")))
MCP_BASE = "http://127.0.0.1:18220"

failures = []
summary = {}


def check(cond: bool, label: str, detail: str = ""):
    status = "PASS" if cond else "FAIL"
    msg = f"[{status}] {label}" + (f" — {detail}" if detail else "")
    print(msg, flush=True)
    if not cond:
        failures.append(msg)


def run(cmd, cwd=None, input_bytes=None, timeout=120):
    return subprocess.run(
        cmd,
        cwd=cwd,
        input=input_bytes,
        capture_output=True,
        timeout=timeout,
    )


def http_get_json(url: str, timeout=5):
    req = urllib.request.Request(url, method="GET")
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return resp.status, json.loads(resp.read().decode("utf-8"))


def http_post_json(url: str, payload: dict, timeout=20):
    data = json.dumps(payload).encode("utf-8")
    req = urllib.request.Request(
        url,
        data=data,
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            return resp.status, json.loads(resp.read().decode("utf-8"))
    except urllib.error.HTTPError as e:
        raw = e.read().decode("utf-8", errors="replace")
        try:
            return e.code, json.loads(raw)
        except Exception:
            return e.code, {"raw": raw}


def wait_for_health(timeout=15):
    deadline = time.time() + timeout
    while time.time() < deadline:
        try:
            code, data = http_get_json(f"{MCP_BASE}/health", timeout=2)
            if code == 200 and data.get("status") == "ok":
                return data
        except Exception:
            pass
        time.sleep(0.3)
    return None


def get_memory_stats(pid: int):
    res = run(["ps", "-o", "rss=,pcpu=,comm=", "-p", str(pid)])
    out = res.stdout.decode("utf-8", errors="replace").strip()
    rss_mb = None
    if out:
        parts = out.split()
        rss_mb = int(parts[0]) / 1024.0
    fp_mb = None
    fp_res = run(["footprint", "-p", str(pid)])
    fp_out = fp_res.stdout.decode("utf-8", errors="replace")
    for line in fp_out.splitlines():
        if "Footprint:" in line:
            seg = line.split("Footprint:", 1)[1].strip().split()
            if len(seg) >= 2:
                val = float(seg[0])
                unit = seg[1].upper()
                if unit == "KB":
                    fp_mb = val / 1024.0
                elif unit == "GB":
                    fp_mb = val * 1024.0
                else:
                    fp_mb = val
            break
    return fp_mb, rss_mb, out


def list_kktool_windows(pid: int):
    swift_code = r'''
import CoreGraphics
import Foundation
let pid = Int32(CommandLine.arguments[1])!
let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
var out: [[String: Any]] = []
for w in list {
    if let ownerPid = w[kCGWindowOwnerPID as String] as? Int32, ownerPid == pid,
       let bounds = w[kCGWindowBounds as String] as? [String: Any],
       let wid = w[kCGWindowNumber as String] as? Int {
        let layer = w[kCGWindowLayer as String] as? Int ?? 0
        let name = w[kCGWindowName as String] as? String ?? ""
        out.append([
            "wid": wid,
            "layer": layer,
            "name": name,
            "x": bounds["X"] as? Double ?? 0,
            "y": bounds["Y"] as? Double ?? 0,
            "w": bounds["Width"] as? Double ?? 0,
            "h": bounds["Height"] as? Double ?? 0,
        ])
    }
}
let data = try! JSONSerialization.data(withJSONObject: out, options: [])
print(String(data: data, encoding: .utf8)!)
'''
    res = run(["swift", "-e", swift_code, str(pid)], timeout=15)
    if res.returncode != 0:
        return []
    try:
        return json.loads(res.stdout.decode("utf-8").strip() or "[]")
    except Exception:
        return []


def list_crash_reports():
    if not DIAG_DIR.exists():
        return set()
    return {p.name for p in DIAG_DIR.glob("kkTool*")} | {p.name for p in DIAG_DIR.glob("kkTools*")}


def verify_ooxml(path: Path, required_parts: list):
    if not path.exists():
        check(False, f"OOXML exists: {path.name}", f"missing at {path}")
        return False
    try:
        with zipfile.ZipFile(path, "r") as zf:
            bad = zf.testzip()
            names = set(zf.namelist())
        missing = [p for p in required_parts if p not in names]
        ok = (bad is None) and (len(missing) == 0)
        check(ok, f"OOXML valid ZIP: {path.name}", f"entries={len(names)}, missing={missing}, bad={bad}")
        return ok
    except Exception as e:
        check(False, f"OOXML valid ZIP: {path.name}", str(e))
        return False


def stop_app(proc):
    if proc is not None:
        proc.terminate()
        try:
            proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            proc.kill()
    run(["pkill", "-TERM", "-x", "kkTools"])
    run(["pkill", "-TERM", "-x", "kkTool"])
    for _ in range(30):
        if run(["pgrep", "-x", "kkTools"]).returncode != 0 and run(["pgrep", "-x", "kkTool"]).returncode != 0:
            break
        time.sleep(0.15)


def main():
    ARTIFACT_DIR.mkdir(parents=True, exist_ok=True)
    crashes_before = list_crash_reports()

    print("=== 1. Clean Build, Zero Warnings, Signing & Install ===", flush=True)
    run(["pkill", "-x", "kkTools"])
    run(["pkill", "-x", "kkTool"])
    time.sleep(0.5)

    build_res = run(["bash", str(ROOT / "Scripts" / "build.sh"), "--install"], cwd=str(ROOT), timeout=180)
    build_out = build_res.stdout.decode("utf-8", errors="replace")
    build_err = build_res.stderr.decode("utf-8", errors="replace")
    has_warnings = ("warning:" in build_out.lower()) or ("warning:" in build_err.lower())
    check(build_res.returncode == 0, "Scripts/build.sh --install succeeded", f"rc={build_res.returncode}")
    if build_res.returncode != 0:
        print("--- BUILD STDOUT ---\n" + build_out)
        print("--- BUILD STDERR ---\n" + build_err)
        sys.exit(1)
    check(not has_warnings, "Zero compiler warnings in build.sh --install", build_err.strip()[:300] if has_warnings else "0 warnings")
    check(not LEGACY_INSTALLED_APP.exists(), "Legacy /Applications/kkTool.app removed cleanly")
    check(MCP_BRIDGE_SYMLINK.is_symlink() and os.path.realpath(MCP_BRIDGE_SYMLINK) == os.path.realpath(MCP_BRIDGE), "kktools-mcp symlink resolves to kktool-mcp")

    cs_app = run(["codesign", "--verify", "--deep", "--strict", str(INSTALLED_APP)])
    check(cs_app.returncode == 0, "codesign --verify --deep --strict /Applications/kkTools.app", cs_app.stderr.decode().strip())

    cs_ext = run(["codesign", "--verify", "--strict", str(APPEX_BUNDLE)])
    check(cs_ext.returncode == 0, "codesign --verify --strict kkToolsFinder.appex", cs_ext.stderr.decode().strip())

    # Verify FinderSync is uniquely registered from /Applications/kkTools.app AND actively connected in Finder's launchd domain
    pk_list = run(["pluginkit", "-m", "-D", "-v", "-i", "com.kang.kktool.findersync"])
    pk_out = pk_list.stdout.decode("utf-8", errors="replace").strip()
    summary["findersync_pluginkit"] = pk_out
    check(
        "+    com.kang.kktool.findersync" in pk_out
        and "/Applications/kkTools.app/Contents/PlugIns/kkToolsFinder.appex" in pk_out
        and "(1 plug-in)" in pk_out,
        "FinderSync uniquely registered & enabled from /Applications/kkTools.app",
        pk_out.splitlines()[0] if pk_out else pk_list.stderr.decode().strip(),
    )
    finder_pid_res = run(["pgrep", "-xU", str(os.getuid()), "Finder"])
    finder_pid = finder_pid_res.stdout.decode().strip().splitlines()[0] if finder_pid_res.stdout.decode().strip() else ""
    lc_out = run(["launchctl", "print", f"pid/{finder_pid}"]).stdout.decode("utf-8", errors="replace") if finder_pid else ""
    live_workers = [ln.strip() for ln in lc_out.splitlines() if "com.kang.kktool.findersync." in ln and "apple-extension-service" not in ln and not ln.strip().startswith("0 ")]
    summary["findersync_finder_workers"] = live_workers
    check(
        len(live_workers) == 1,
        "FinderSync has exactly 1 live XPC worker in Finder's launchd domain",
        live_workers[0] if live_workers else f"finder_pid={finder_pid}, workers=0",
    )

    # Verify NSExtensionPrincipalClass == FinderSync
    plist_res = run(["defaults", "read", str(APPEX_BUNDLE / "Contents" / "Info"), "NSExtension"])
    plist_out = plist_res.stdout.decode("utf-8", errors="replace")
    check("NSExtensionPrincipalClass = FinderSync;" in plist_out, "FinderSync Info.plist NSExtensionPrincipalClass == FinderSync")

    du_res = run(["du", "-sk", str(INSTALLED_APP)])
    size_kb = int(du_res.stdout.decode().split()[0])
    size_mb = size_kb / 1024.0
    summary["bundle_size_mb"] = round(size_mb, 2)
    check(size_mb < 15.0, "App bundle size < 15 MB", f"{size_mb:.2f} MB ({size_kb} KB)")

    print("\n=== 2. Automated Swift Unit Tests (-warnings-as-errors) ===", flush=True)
    unit_bin = Path("/tmp/kktool_unit_tests_bin")
    core_files = sorted(str(p) for p in (ROOT / "Sources" / "Core").glob("*.swift"))
    mod_files = sorted(str(p) for p in (ROOT / "Sources" / "Modules").rglob("*.swift"))
    ui_files = sorted(str(p) for p in (ROOT / "Sources" / "UI").glob("*.swift") if p.name != "main.swift")
    cmd = [
        "swiftc", "-swift-version", "5", "-target", "arm64-apple-macosx14.0",
        "-Onone", "-parse-as-library", "-warnings-as-errors",
        "-lsqlite3",
        "-framework", "Foundation", "-framework", "AppKit", "-framework", "SwiftUI",
        "-framework", "Combine", "-framework", "Carbon", "-framework", "Network",
        "-framework", "IOKit", "-framework", "CoreAudio", "-framework", "CoreMediaIO",
        "-framework", "EventKit", "-framework", "Vision",
        "-framework", "ScreenCaptureKit", "-framework", "ServiceManagement",
        "-framework", "ApplicationServices", "-framework", "CoreGraphics",
        "-framework", "QuartzCore", "-framework", "UniformTypeIdentifiers",
        "-framework", "FinderSync",
        *core_files, *mod_files, *ui_files,
        str(ROOT / "Sources" / "FinderSync" / "FinderSync.swift"),
        str(ROOT / "Tests" / "UnitTests.swift"),
        "-o", str(unit_bin),
    ]
    uc = run(cmd, timeout=120)
    check(uc.returncode == 0, "Tests/UnitTests.swift compiles (-warnings-as-errors)", uc.stderr.decode().strip()[:400])
    if uc.returncode == 0:
        ur = run([str(unit_bin)], timeout=60)
        unit_out = ur.stdout.decode().strip()
        summary["unit_tests"] = unit_out.splitlines()[-1] if unit_out else ""
        check(ur.returncode == 0, "Swift UnitTests passed", summary["unit_tests"])
        if ur.returncode != 0:
            print(ur.stdout.decode())
            print(ur.stderr.decode())
        unit_bin.unlink(missing_ok=True)

    # Verify FinderSync.monitoredDirectoryURLs() includes real ~/Desktop and zero container paths
    fs_test_swift = Path("/tmp/kktool_fs_check.swift")
    fs_test_bin = Path("/tmp/kktool_fs_check_bin")
    fs_test_swift.write_text(
        '''
import Foundation
@main struct FSCheck {
    static func main() {
        let urls = FinderSync.monitoredDirectoryURLs().map { $0.path }
        let realDesktop = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop").path
        let coversDesktop = urls.contains("/") || urls.contains(realDesktop)
        let hasContainer = urls.contains { $0.contains("/Library/Containers/") }
        print("coversDesktop=\\(coversDesktop) container=\\(hasContainer) count=\\(urls.count)")
        if !coversDesktop || hasContainer { exit(1) }
    }
}
''',
        encoding="utf-8",
    )
    fsc = run([
        "swiftc", "-swift-version", "5", "-target", "arm64-apple-macosx14.0",
        "-parse-as-library", "-warnings-as-errors",
        "-framework", "Cocoa", "-framework", "FinderSync",
        str(ROOT / "Sources" / "FinderSync" / "FinderSync.swift"),
        str(fs_test_swift),
        "-o", str(fs_test_bin),
    ])
    if fsc.returncode == 0:
        fsr = run([str(fs_test_bin)])
        check(fsr.returncode == 0, "FinderSync.monitoredDirectoryURLs() covers real ~/Desktop (zero container paths)", fsr.stdout.decode().strip())
    else:
        check(False, "FinderSync.swift compiles cleanly (-warnings-as-errors)", fsc.stderr.decode().strip()[:300])
    fs_test_swift.unlink(missing_ok=True)
    fs_test_bin.unlink(missing_ok=True)

    # Backup user's existing config
    config_backup = None
    if CONFIG_PATH.exists():
        config_backup = CONFIG_PATH.read_bytes()
        try:
            cfg = json.loads(config_backup.decode("utf-8"))
            cfg["mcpEnabled"] = True
            cfg["mcpPort"] = 18220
            cfg["mcpAllowWriteOps"] = False
            CONFIG_PATH.write_text(json.dumps(cfg, indent=2), encoding="utf-8")
        except Exception:
            pass

    stop_app(None)
    proc = None
    desktop_created = []
    try:
        print("\n=== 3. Requirement #1: Menu Bar Floating Panel Position (Zero Top Clipping) ===", flush=True)
        proc = subprocess.Popen([str(APP_BIN), "--open-menubar"], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        health = wait_for_health(timeout=15)
        check(health is not None, "kkTool launched with --open-menubar & /health 200 OK", json.dumps(health) if health else "timeout")
        time.sleep(1.2)
        wins = list_kktool_windows(proc.pid)
        mb_panel = next((w for w in wins if 300 <= w["w"] <= 360 and w["h"] >= 320), None)
        if mb_panel is None:
            run(["open", "-a", str(INSTALLED_APP), "kktools://menubar"], timeout=10)
            time.sleep(1.0)
            wins = list_kktool_windows(proc.pid)
            mb_panel = next((w for w in wins if 300 <= w["w"] <= 360 and w["h"] >= 320), None)
        summary["menubar_panel_bounds"] = mb_panel
        if mb_panel:
            # Menu bar panel may open on any active display (including left/top secondary monitors with negative CG origin y).
            # Check relative to the display containing mb_panel's horizontal center!
            disp_swift = r'''
import CoreGraphics
let x = Double(CommandLine.arguments[1])!
let y = Double(CommandLine.arguments[2])!
var count: UInt32 = 0
CGGetActiveDisplayList(0, nil, &count)
var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
CGGetActiveDisplayList(count, &ids, &count)
for id in ids {
    let b = CGDisplayBounds(id)
    if x >= b.minX && x <= b.maxX && y >= b.minY - 50 && y <= b.maxY {
        print("\(b.minY)")
        exit(0)
    }
}
print("0")
'''
            dr = run(["swift", "-e", disp_swift, str(mb_panel["x"] + mb_panel["w"] / 2.0), str(mb_panel["y"])], timeout=10)
            disp_min_y = float(dr.stdout.decode().strip() or "0")
            top_clear = (mb_panel["y"] - disp_min_y) >= 24.0
            check(top_clear, "MenuBar floating panel top edge cleanly below menu bar (rel_y >= 24) & full height (>= 320)", f"bounds={mb_panel}, disp_min_y={disp_min_y}")
            mb_shot = ARTIFACT_DIR / "menubar_panel.png"
            sc = run(["screencapture", "-x", "-l", str(mb_panel["wid"]), str(mb_shot)], timeout=10)
            check(sc.returncode == 0 and mb_shot.exists(), "Captured MenuBar panel screenshot", str(mb_shot))
            summary["screenshot_menubar"] = str(mb_shot)
        else:
            check(False, "Locate full-height MenuBar floating panel window", f"windows={wins}")

        stop_app(proc)
        proc = None

        print("\n=== 4. Requirement #6: Clipboard Floating Panel (720 x 480) ===", flush=True)
        proc = subprocess.Popen([str(APP_BIN), "--open-clipboard"], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        health = wait_for_health(timeout=15)
        check(health is not None, "kkTool launched with --open-clipboard & /health 200 OK")
        time.sleep(1.5)
        wins = list_kktool_windows(proc.pid)
        clip_panel = next((w for w in wins if w["w"] >= 650 and w["h"] >= 400), None)
        summary["clipboard_panel_bounds"] = clip_panel
        if clip_panel:
            size_ok = abs(clip_panel["w"] - 720) <= 4 and abs(clip_panel["h"] - 480) <= 4
            check(size_ok, "Clipboard floating panel exact 720 x 480 size", f"bounds={clip_panel}")
            clip_shot = ARTIFACT_DIR / "clipboard_panel.png"
            sc = run(["screencapture", "-x", "-l", str(clip_panel["wid"]), str(clip_shot)], timeout=10)
            check(sc.returncode == 0 and clip_shot.exists(), "Captured Clipboard floating panel screenshot", str(clip_shot))
            summary["screenshot_clipboard"] = str(clip_shot)
        else:
            check(False, "Locate 720x480 Clipboard floating panel", f"windows={wins}")

        stop_app(proc)
        proc = None

        print("\n=== 5. Requirement #7: Thermal View (iFanControl Parity) & Live NVMe SMART + MCP ===", flush=True)
        proc = subprocess.Popen([str(APP_BIN), "--open-dashboard", "--tab", "thermal"], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        health = wait_for_health(timeout=15)
        check(health is not None, "kkTool launched with --open-dashboard --tab thermal")
        time.sleep(3.0)  # Let SMC + NVMe SMART external drive polling complete

        fp_dash, rss_dash, ps_dash = get_memory_stats(proc.pid)
        summary["footprint_dashboard_mb"] = round(fp_dash, 2) if fp_dash else None
        check(fp_dash is not None and fp_dash < 220.0, "Dashboard ThermalView memory healthy (5K Canvas)", f"footprint={fp_dash:.1f} MB, rss={rss_dash:.1f} MB")

        wins = list_kktool_windows(proc.pid)
        dash_win = next((w for w in wins if w["w"] >= 700 and w["h"] >= 500), None)
        if dash_win:
            therm_shot = ARTIFACT_DIR / "thermal_view.png"
            sc = run(["screencapture", "-x", "-l", str(dash_win["wid"]), str(therm_shot)], timeout=10)
            check(sc.returncode == 0 and therm_shot.exists(), "Captured upgraded ThermalView screenshot", str(therm_shot))
            summary["screenshot_thermal"] = str(therm_shot)
        else:
            check(False, "Locate ThermalView Dashboard window", f"windows={wins}")

        # Verify OOXML templates
        verify_ooxml(TEMPLATES_DIR / "Document.docx", ["[Content_Types].xml", "word/document.xml"])
        verify_ooxml(TEMPLATES_DIR / "Spreadsheet.xlsx", ["[Content_Types].xml", "xl/workbook.xml"])
        verify_ooxml(TEMPLATES_DIR / "Presentation.pptx", ["[Content_Types].xml", "ppt/presentation.xml"])

        # MCP tools/list
        code, list_resp = http_post_json(f"{MCP_BASE}/mcp", {"jsonrpc": "2.0", "id": 2, "method": "tools/list", "params": {}})
        tools = list_resp.get("result", {}).get("tools", [])
        tool_names = [t.get("name") for t in tools]
        summary["mcp_tool_count"] = len(tool_names)
        expected_tools = {
            "usage_summary", "usage_timeline", "wol_list", "wol_wake", "wol_add",
            "caffeinate_set", "net_stats", "ports_list", "port_kill", "window_snap",
            "clipboard_recent", "clipboard_search", "clipboard_copy", "snippets_list",
            "screen_ocr", "screen_capture_active",
            "thermal_status", "fan_set", "fan_curve_set", "fan_schedule_list", "fan_schedule_set",
            "finder_new_file",
            "standlock_status", "standlock_take_break", "standlock_snooze", "standlock_pause",
            "wallpaper_list", "wallpaper_next", "wallpaper_set",
        }
        missing_tools = sorted(expected_tools - set(tool_names))
        check(code == 200 and not missing_tools, f"MCP tools/list ({len(tool_names)} tools)", f"missing={missing_tools}")

        # Live standlock_status MCP check
        c_sl, resp_sl = http_post_json(f"{MCP_BASE}/mcp", {"jsonrpc": "2.0", "id": 12, "method": "tools/call", "params": {"name": "standlock_status", "arguments": {}}})
        sl_text = resp_sl.get("result", {}).get("content", [{}])[0].get("text", "")
        sl_json = json.loads(sl_text) if sl_text else {}
        summary["standlock_status"] = sl_json
        check(
            c_sl == 200 and "seconds_until_next_break" in sl_json and "enforcement_mode" in sl_json,
            "Live standlock_status MCP returns countdown & enforcement mode",
            f"countdown={sl_json.get('menu_bar_text')}, mode={sl_json.get('enforcement_mode')}",
        )

        # Live pap.er gallery fetch via wallpaper_list MCP check
        c_wp, resp_wp = http_post_json(f"{MCP_BASE}/mcp", {"jsonrpc": "2.0", "id": 13, "method": "tools/call", "params": {"name": "wallpaper_list", "arguments": {"category": "explore", "limit": 6}}}, timeout=30)
        wp_text = resp_wp.get("result", {}).get("content", [{}])[0].get("text", "")
        wp_json = json.loads(wp_text) if wp_text else {}
        wp_entries = wp_json.get("items", wp_json.get("entries", [])) if isinstance(wp_json, dict) else []
        has_paper_cdn = any("img.paperapp.net" in (e.get("thumb_url", "") + e.get("full_url", "") + e.get("thumbURL", "") + e.get("fullURL", "")) for e in wp_entries if isinstance(e, dict))
        summary["wallpaper_list_count"] = len(wp_entries)
        check(
            c_wp == 200 and len(wp_entries) >= 1 and has_paper_cdn,
            "Live wallpaper_list MCP returns real img.paperapp.net pap.er entries",
            f"count={len(wp_entries)}, first={wp_entries[0].get('id') if wp_entries else None}",
        )

        # Live thermal_status MCP check (2 consecutive calls to prove zero AppleNVMeSMARTUserClient leak!)
        c, resp = http_post_json(f"{MCP_BASE}/mcp", {"jsonrpc": "2.0", "id": 10, "method": "tools/call", "params": {"name": "thermal_status", "arguments": {}}})
        c2, resp2 = http_post_json(f"{MCP_BASE}/mcp", {"jsonrpc": "2.0", "id": 11, "method": "tools/call", "params": {"name": "thermal_status", "arguments": {}}})
        content_text = resp2.get("result", {}).get("content", [{}])[0].get("text", "")
        tjson = json.loads(content_text) if content_text else {}
        ext_drives = tjson.get("external_drives", [])
        wd_drive = next((d for d in ext_drives if "SN7100" in d.get("display_name", "") or "WD_BLACK" in d.get("display_name", "")), None)
        summary["thermal_status"] = {
            "cpu_avg_c": tjson.get("cpu_avg_c"),
            "cpu_max_c": tjson.get("cpu_max_c"),
            "composite_c": tjson.get("composite_c"),
            "curve_raw_temp_c": tjson.get("curve_raw_temp_c"),
            "curve_smoothed_temp_c": tjson.get("curve_smoothed_temp_c"),
            "gpu_c": tjson.get("gpu_c"),
            "ssd_c": tjson.get("ssd_c"),
            "has_fans": tjson.get("has_fans"),
            "fans": tjson.get("fans"),
            "active_mode": tjson.get("active_mode"),
            "curve_config": tjson.get("curve_config"),
            "curve_preset_slots": tjson.get("curve_preset_slots"),
            "safety_guard": tjson.get("safety_guard"),
            "external_drives": ext_drives,
        }
        check(
            c == 200 and c2 == 200 and wd_drive is not None and isinstance(wd_drive.get("temperature_c"), (int, float)) and 15 <= wd_drive["temperature_c"] <= 90,
            "Live thermal_status (2x consecutive) reads WD_BLACK SN7100 external drive temperature",
            json.dumps(wd_drive, ensure_ascii=False) if wd_drive else f"ext_drives={ext_drives}",
        )
        check(
            isinstance(tjson.get("fans"), list) and len(tjson.get("fans", [])) >= 1 and "curve_config" in tjson,
            "Live thermal_status exposes per-fan status & curve_config",
            f"fans={tjson.get('fans')}",
        )
        slots = tjson.get("curve_preset_slots", [])
        smooth_c = tjson.get("curve_smoothed_temp_c")
        comp_c = tjson.get("composite_c")
        check(
            isinstance(comp_c, (int, float)) and isinstance(smooth_c, (int, float)) and smooth_c >= 30.0
            and isinstance(slots, list) and len(slots) == 3
            and len(slots[0].get("config", {}).get("custom_points", [])) >= 5,
            "Live thermal_status exposes composite_c, non-cold-seeded curve_smoothed_temp_c (>=30°C), and 5-point Slot 0 preset",
            f"composite_c={comp_c}, smooth_c={smooth_c}, slot0_pts={len(slots[0].get('config', {}).get('custom_points', [])) if slots else 0}",
        )

        # Write-op gate check
        c, kill_resp = http_post_json(f"{MCP_BASE}/mcp", {"jsonrpc": "2.0", "id": 99, "method": "tools/call", "params": {"name": "port_kill", "arguments": {"pid": 999999}}})
        refused = bool(kill_resp.get("error")) or (kill_resp.get("result", {}).get("isError") is True)
        check(refused, "Write-op gate refuses port_kill when mcpAllowWriteOps=false")

        # Live kktool-mcp stdio bridge check (including KKTOOL_MCP_URL=.../mcp & JSON-RPC batch array)
        stdio_payload = (
            json.dumps({"jsonrpc": "2.0", "id": 101, "method": "initialize", "params": {"protocolVersion": "2024-11-05", "capabilities": {}, "clientInfo": {"name": "verifier-3", "version": "1.2"}}}) + "\n" +
            json.dumps({"jsonrpc": "2.0", "id": 102, "method": "tools/list", "params": {}}) + "\n" +
            json.dumps([{"jsonrpc": "2.0", "id": 103, "method": "ping"}, {"jsonrpc": "2.0", "id": 104, "method": "ping"}]) + "\n"
        ).encode("utf-8")
        bridge_env = dict(os.environ)
        bridge_env["KKTOOL_MCP_URL"] = f"{MCP_BASE}/mcp"
        bridge_res = subprocess.run([str(MCP_BRIDGE)], input=stdio_payload, env=bridge_env, capture_output=True, timeout=15)
        parsed = [json.loads(ln) for ln in bridge_res.stdout.decode().splitlines() if ln.strip()]
        bridge_tools = next((len(p.get("result", {}).get("tools", [])) for p in parsed if isinstance(p, dict) and p.get("id") == 102), 0)
        has_batch = any(isinstance(p, list) and len(p) == 2 for p in parsed)
        check(bridge_res.returncode == 0 and bridge_tools == len(tool_names) and has_batch, "kktool-mcp stdio bridge healthy with KKTOOL_MCP_URL=.../mcp & batch array", f"tools={bridge_tools}, batch={has_batch}")

        # Live MCP HTTP malformed Content-Length (400 / 413) & Streamable HTTP GET/DELETE 405 checks
        def send_raw_http(raw_bytes: bytes) -> str:
            with socket.create_connection(("127.0.0.1", 18220), timeout=5) as s:
                s.sendall(raw_bytes)
                resp_chunks = []
                while True:
                    chunk = s.recv(4096)
                    if not chunk:
                        break
                    resp_chunks.append(chunk)
                return b"".join(resp_chunks).decode("utf-8", errors="replace")

        neg_http = send_raw_http(b"POST /mcp HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: -1\r\n\r\n{}")
        huge_http = send_raw_http(b"POST /mcp HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: 9223372036854775807\r\n\r\n{}")
        get_mcp_http = send_raw_http(b"GET /mcp HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n")
        del_mcp_http = send_raw_http(b"DELETE /mcp HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n")
        check("400 " in neg_http.splitlines()[0], "Live MCPServer rejects Content-Length: -1 with 400 (no crash)", neg_http.splitlines()[0])
        check("413 " in huge_http.splitlines()[0], "Live MCPServer rejects Int.max Content-Length with 413 (no overflow)", huge_http.splitlines()[0])
        check("405 " in get_mcp_http.splitlines()[0] and "405 " in del_mcp_http.splitlines()[0], "GET /mcp & DELETE /mcp return 405 Method Not Allowed", f"GET={get_mcp_http.splitlines()[0]}, DELETE={del_mcp_http.splitlines()[0]}")
        check(proc.poll() is None, "kkTool stays alive after malformed HTTP probes")

        print("\n=== 6. Requirement #3: Capture / OCR / Screen Capture Live NO-CRASH Check ===", flush=True)
        live_pid = proc.pid
        for idx, tname in [(301, "screen_capture_active"), (302, "screen_ocr")]:
            c, cap_resp = http_post_json(
                f"{MCP_BASE}/mcp",
                {"jsonrpc": "2.0", "id": idx, "method": "tools/call", "params": {"name": tname, "arguments": {"target": "main_screen"}}},
                timeout=60,
            )
            res_obj = cap_resp.get("result", {})
            txt = res_obj.get("content", [{}])[0].get("text", "") if res_obj.get("content") else ""
            # Note: even if Screen Recording permission is not granted, app MUST NOT crash!
            alive = (proc.poll() is None)
            check(alive, f"kkTool stays ALIVE during MCP {tname}", f"pid={live_pid}, http={c}, preview={txt[:100].replace(chr(10), ' ')}")
            if tname == "screen_capture_active" and txt:
                try:
                    p = json.loads(txt).get("path")
                    if p and Path(p).exists():
                        Path(p).unlink(missing_ok=True)
                except Exception:
                    pass

        # Verify health still responds on SAME PID
        h_after_cap = wait_for_health(timeout=5)
        check(proc.poll() is None and h_after_cap is not None, "kkTool PID alive & /health 200 OK after capture/OCR calls", f"pid={live_pid}")

        print("\n=== 7. Requirement #4: Real ~/Desktop New File via BOTH IPC Channels ===", flush=True)
        desktop_before = set(DESKTOP_DIR.iterdir())

        # Channel A: DistributedNotificationCenter JSON-in-object (exact FinderSync primary path)
        req_id = str(uuid.uuid4())
        payload = json.dumps({
            "action": "newfile",
            "template": "Document.docx",
            "dir": str(DESKTOP_DIR),
            "id": req_id,
        })
        dist_swift = r'''
import Foundation
let payload = CommandLine.arguments[1]
DistributedNotificationCenter.default().postNotificationName(
    Notification.Name("com.kang.kktool.finderAction"),
    object: payload,
    userInfo: nil,
    deliverImmediately: true
)
RunLoop.main.run(until: Date().addingTimeInterval(0.3))
'''
        dr = run(["swift", "-e", dist_swift, payload], timeout=15)
        time.sleep(1.0)
        new_after_dist = sorted(set(DESKTOP_DIR.iterdir()) - desktop_before)
        docx_dist = [p for p in new_after_dist if p.suffix.lower() == ".docx"]
        desktop_created.extend(new_after_dist)
        check(len(docx_dist) == 1, "DistributedNotificationCenter IPC creates valid .docx on real ~/Desktop", f"created={[p.name for p in new_after_dist]}, rc={dr.returncode}")
        if docx_dist:
            verify_ooxml(docx_dist[0], ["[Content_Types].xml", "word/document.xml"])

        # Deduplication check: sending same req_id via kktool:// URL must NOT create a duplicate!
        dup_url = f"kktool://finder?action=newfile&template=Document.docx&dir={urllib.parse.quote(str(DESKTOP_DIR))}&id={req_id}"
        run(["open", dup_url], timeout=10)
        time.sleep(0.8)
        after_dup = sorted(set(DESKTOP_DIR.iterdir()) - desktop_before - set(desktop_created))
        desktop_created.extend(after_dup)
        check(len(after_dup) == 0, "Request ID deduplication suppresses duplicate kktool:// delivery", f"extra={[p.name for p in after_dup]}")

        # Channel B: Fresh kktool://finder URL fallback targeting real ~/Desktop
        fresh_url = f"kktool://finder?action=newfile&template=Document.docx&dir={urllib.parse.quote(str(DESKTOP_DIR))}&id={uuid.uuid4()}"
        run(["open", fresh_url], timeout=10)
        time.sleep(1.0)
        new_after_url = sorted(set(DESKTOP_DIR.iterdir()) - desktop_before - set(desktop_created))
        docx_url = [p for p in new_after_url if p.suffix.lower() == ".docx"]
        desktop_created.extend(new_after_url)
        check(len(docx_url) == 1, "kktool://finder URL fallback creates valid .docx on real ~/Desktop", f"created={[p.name for p in new_after_url]}")
        if docx_url:
            verify_ooxml(docx_url[0], ["[Content_Types].xml", "word/document.xml"])

        # Clean up temporary Desktop test files
        for p in desktop_created:
            try:
                if p.is_dir():
                    shutil.rmtree(p)
                else:
                    p.unlink(missing_ok=True)
            except Exception:
                pass
        remaining = [p.name for p in desktop_created if p.exists()]
        check(len(remaining) == 0, "Cleaned up temporary Desktop test files", f"remaining={remaining}")

        # Open StandLockView, WallpaperView, WolView, and Settings -> Menu Bar tab via kktools:// deep links + capture screenshots
        for tab_name, shot_name, delay_s in [
            ("standlock", "standlock_view.png", 1.5),
            ("wallpaper", "wallpaper_view.png", 4.0),
            ("wol", "wol_view.png", 1.5),
        ]:
            run(["open", "-a", str(INSTALLED_APP), f"kktools://dashboard?tab={tab_name}"], timeout=10)
            time.sleep(delay_s)
            wins_tab = list_kktool_windows(proc.pid)
            d_win = next((w for w in wins_tab if w["w"] >= 700 and w["h"] >= 500), None)
            if d_win:
                shot_path = ARTIFACT_DIR / shot_name
                sc = run(["screencapture", "-x", "-l", str(d_win["wid"]), str(shot_path)], timeout=10)
                check(sc.returncode == 0 and shot_path.exists(), f"Captured {tab_name} Dashboard screenshot", str(shot_path))
                summary[f"screenshot_{tab_name}"] = str(shot_path)
            else:
                check(False, f"Locate Dashboard window for tab={tab_name}", f"windows={wins_tab}")

        run(["open", "-a", str(INSTALLED_APP), "kktools://dashboard?tab=settings&subtab=menubar"], timeout=10)
        time.sleep(1.0)
        check(proc.poll() is None, "Settings -> 菜单栏 customization tab opens cleanly without crash")

        # Live System Events verification of NSApp.mainMenu (kkTools / 编辑 / 窗口)
        osa_menu = '''
tell application "System Events"
    tell process "kkTools"
        set frontmost to true
        delay 0.25
        set mbNames to name of every menu bar item of menu bar 1
        set editItems to name of every menu item of menu 1 of menu bar item "编辑" of menu bar 1
        set winItems to name of every menu item of menu 1 of menu bar item "窗口" of menu bar 1
        return (mbNames as string) & "||" & (editItems as string) & "||" & (winItems as string)
    end tell
end tell
'''
        osa_res = run(["osascript", "-e", osa_menu], timeout=15)
        osa_out = osa_res.stdout.decode("utf-8", errors="replace").strip()
        menu_ok = (
            osa_res.returncode == 0
            and "kkTools" in osa_out
            and "编辑" in osa_out
            and "窗口" in osa_out
            and all(k in osa_out for k in ["撤销", "复制", "粘贴", "全选", "关闭窗口"])
        )
        check(menu_ok, "Live NSApp.mainMenu exposes kkTools / 编辑 (撤销,复制,粘贴,全选) / 窗口 (关闭窗口)", osa_out[:160])

        # Clean SIGTERM exit check (0 exit code & 0 crash reports)
        proc.send_signal(15)
        sigterm_rc = proc.wait(timeout=8)
        proc = None
        check(sigterm_rc == 0, "SIGTERM exits cleanly via applicationWillTerminate (rc=0)", f"rc={sigterm_rc}")

        # Crash report check
        crashes_after = list_crash_reports()
        new_crashes = sorted(crashes_after - crashes_before)
        summary["new_crash_reports"] = new_crashes
        check(len(new_crashes) == 0, "ZERO new crash reports in ~/Library/Logs/DiagnosticReports/kkTool*", f"new={new_crashes}")

    finally:
        for p in desktop_created:
            try:
                if p.is_dir():
                    shutil.rmtree(p)
                else:
                    p.unlink(missing_ok=True)
            except Exception:
                pass
        stop_app(proc)
        if config_backup is not None:
            CONFIG_PATH.write_bytes(config_backup)

    # Launch newly installed /Applications/kkTools.app cleanly in background accessory mode
    run(["open", "-a", str(INSTALLED_APP)])
    final_health = wait_for_health(timeout=15)
    check(final_health is not None and final_health.get("name") == "kkTools", "Final installed /Applications/kkTools.app running cleanly", json.dumps(final_health) if final_health else "timeout")
    time.sleep(1.5)
    pg = run(["pgrep", "-x", "kkTools"])
    if pg.returncode == 0 and pg.stdout.decode().strip():
        idle_pid = int(pg.stdout.decode().strip().splitlines()[0])
        fp_idle, rss_idle, ps_idle = get_memory_stats(idle_pid)
        summary["footprint_idle_mb"] = round(fp_idle, 2) if fp_idle else None
        check(fp_idle is not None and fp_idle < 55.0, "Idle physical footprint (dashboard closed) < 55 MB", f"footprint={fp_idle:.1f} MB, rss={rss_idle:.1f} MB")

    print("\n=== SUMMARY JSON ===")
    print(json.dumps(summary, ensure_ascii=False, indent=2))
    print(f"\nTotal failures: {len(failures)}")
    sys.exit(1 if failures else 0)


if __name__ == "__main__":
    main()
