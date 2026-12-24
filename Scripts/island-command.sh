#!/bin/zsh
# Sends one command to a running debug build of BetterNotchOut, for on-device checks.
# Usage: Scripts/island-command.sh toggle | hide | tab <id> | select <n> | step <±1> | pin
#        | hover <0|1> | click <n> | swipe <up|down|left|right> [header] | popup <text>
#        | status <leading|trailing|off> | set <key>=<value> | settings [page[#row]] | welcome [new]
#        | on <display number|pointer> | windows | press <x> <y> [right|double|hold] | drag <x1> <y1> <x2> <y2>
#        | type <text> | key <return|escape|tab|delete|left|right|up|down|cmd+x>
# Points are from the main display's top left, like `screencapture -R`; `windows` logs where each window is.
# Release builds ignore these; see App/Sources/DebugCommands.swift.

# Stop on errors and unset variables.
set -euo pipefail
# Join every argument into one command string.
command_text="$*"
# Post it as a distributed notification with Swift's interpreter (no build step needed).
/usr/bin/swift -e "import Foundation; DistributedNotificationCenter.default().postNotificationName(Notification.Name(\"io.github.zakiaminn.betternotchout.debug\"), object: CommandLine.arguments[1], userInfo: nil, deliverImmediately: true)" "$command_text"
