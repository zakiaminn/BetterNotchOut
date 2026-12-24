// AppKit provides the application object.
import AppKit

// A program of its own, so that Sparkle's code never runs inside the app that holds Accessibility and, with Face
// Unlock, the login password. See docs/adr/0012.

// The program's delegate; NSApplication doesn't keep it, so it's kept here.
let delegate = UpdaterDelegate(request: UpdateRequest(arguments: CommandLine.arguments))
// What it needs to run.
NSApplication.shared.delegate = delegate
// Until the check is over.
NSApplication.shared.run()
