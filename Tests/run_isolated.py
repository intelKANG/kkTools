"""Run the existing Swift suite and storage regressions in an isolated profile.

Run Scripts/build.sh first to provide the local stdio bridge. This runner never
installs an app and routes clipboard tests to a unique named pasteboard.
"""
from pathlib import Path
import os
import shutil
import subprocess
import tempfile
import uuid

ROOT = Path(__file__).resolve().parents[1]


def main():
    bridge = ROOT / "build/kkTools.app/Contents/MacOS/kktool-mcp"
    if not os.access(bridge, os.X_OK):
        raise SystemExit("Build the bridge first with bash Scripts/build.sh --mcp-only")
    with tempfile.TemporaryDirectory(prefix="kkTools-check-") as scratch:
        root = Path(scratch)
        home = root / "home"
        home.mkdir()
        suite = f"isolated.{uuid.uuid4()}"
        for directory in ["Sources", "Tests", "Resources"]:
            shutil.copytree(ROOT / directory, root / directory)
        (root / "build").symlink_to(ROOT / "build")
        unit = root / "Tests/UnitTests.swift"
        body = unit.read_text()
        anchor = "        testUsageDayBoundary()"
        if body.count(anchor) != 1:
            raise SystemExit("Unexpected unit test entry point")
        checks = (root / "Tests/StorageChecks.swift.inc").read_text()
        unit.write_text(body.replace(anchor, checks + "\n" + anchor))
        for path in root.rglob("*.swift"):
            text = path.read_text()
            text = text.replace("NSPasteboard.general", f'NSPasteboard(name: NSPasteboard.Name("{suite}"))')
            text = text.replace("FileManager.default.homeDirectoryForCurrentUser",
                                'URL(fileURLWithPath: ProcessInfo.processInfo.environment["KK_TEST_HOME"]!, isDirectory: true)')
            path.write_text(text.replace('"com.kang.kktool.shared"', f'"{suite}"'))
        frameworks = ("Foundation AppKit SwiftUI Combine Carbon Network IOKit CoreAudio CoreMediaIO "
                      "EventKit Vision ScreenCaptureKit ServiceManagement ApplicationServices "
                      "CoreGraphics QuartzCore UniformTypeIdentifiers FinderSync")
        sources = [str(file) for folder in ("Core", "Modules", "UI", "FinderSync")
                   for file in sorted((root / "Sources" / folder).rglob("*.swift")) if file.name != "main.swift"]
        binary = root / "unit"
        flags = [arg for framework in frameworks.split() for arg in ("-framework", framework)]
        subprocess.run(["swiftc", "-j", "4", "-swift-version", "5", "-target", "arm64-apple-macosx14.0",
                        "-Onone", "-parse-as-library", "-warnings-as-errors", "-lsqlite3",
                        *flags, *sources, unit, "-o", binary], check=True)
        env = dict(os.environ, HOME=str(home), CFFIXED_USER_HOME=str(home), KK_TEST_HOME=str(home))
        subprocess.run([binary], cwd=root, env=env, timeout=125, check=True)


if __name__ == "__main__":
    main()
