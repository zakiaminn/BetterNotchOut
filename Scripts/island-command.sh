#!/bin/zsh
# Sends one command to a running debug build of BetterNotchOut, for on-device checks.
# Usage: Scripts/island-command.sh toggle | hide | tab <id> | select <n> | step <±1> | pin
#        | hover <0|1> | click <n> | swipe <up|down|left|right> [header] | popup <text>
#        | status <leading|trailing|off> | set <key>=<value> | settings [page]
# Release builds ignore these; see App/Sources/DebugCommands.swift.

# Stop on errors and unset variables.
set -euo pipefail
# Join every argument into one command string.
command_text="$*"
# Post it as a distributed notification with Swift's interpreter (no build step needed).
/usr/bin/swift -e "import Foundation; DistributedNotificationCenter.default().postNotificationName(Notification.Name(\"io.github.zakiaminn.betternotchout.debug\"), object: CommandLine.arguments[1], userInfo: nil, deliverImmediately: true)" "$command_text"
