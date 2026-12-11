import AppKit
import Darwin
import Foundation

// 1. Privileged CLI passthrough (e.g. `kkTool --smc-set auto` / `--smc-set manual 2800` / `--smc-set --check`)
// Runs strictly BEFORE initializing NSApplication so background/root SMC helpers exit cleanly with zero GUI overhead.
if let exitCode = ThermalFanModule.handleCLICommand(arguments: CommandLine.arguments) {
    Darwin.exit(exitCode)
}

// 2. Normal GUI / Menu Bar Application launch
// Ignore default fatal SIGTERM/SIGINT disposition early so AppDelegate's DispatchSourceSignal runs clean shutdown.
Darwin.signal(SIGTERM, SIG_IGN)
Darwin.signal(SIGINT, SIG_IGN)

let app = NSApplication.shared
let appDelegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = appDelegate
app.run()
