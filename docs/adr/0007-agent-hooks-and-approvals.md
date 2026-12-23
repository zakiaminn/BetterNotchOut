# 0007. Hooks and approvals for coding agents

- Status: accepted
- Date: 2026-12-23
- Milestone: M11

## Context

Claude Code and Codex stop and ask before they run a command or change a file. The question sits in a terminal that may be behind other windows, so people miss it. The island should show it, and take the answer.

Both programs run **hooks**: commands from a settings file (`~/.claude/settings.json`, `~/.codex/hooks.json`) that get the question as JSON and may answer it. So there are three things to get right:

- the settings files belong to the user and to other tools, and must survive us;
- whoever can answer a question can make an agent run a command, so only a person's click may count;
- an agent must never hang, or run something, because this app is closed, slow or gone.

Long Commands has the first and the third problem as well, with `~/.zshrc`, and uses the same parts.

## Decision

**The hook is a small shell script** in the app's own folder. It sends the question to the app over a Unix socket and prints whatever comes back. It holds no logic and no secret. The line in the settings file runs it only if it's there:

```
[ ! -x "…/agents/hook.sh" ] || "…/agents/hook.sh" claude
```

If the app was deleted, isn't running or doesn't answer, the script prints nothing and ends with 0. For both agents that means "no decision", and they ask in the terminal as always.

**Two minutes.** The app closes the connection without an answer after 120 seconds, and the question goes to the terminal. Behind that are two more limits, in case the app hangs: 125 seconds in the script and 130 in the settings file.

**Settings files are changed by text, not by writing JSON again.** A small scanner finds where our entry belongs, and only those characters are put in. Key order, spacing and everything else stay as they were, byte for byte. Before the first change the file is copied to a backup. A file that isn't valid JSON, names a key twice or isn't shaped as expected is left alone, and Settings says so. Removing puts the original bytes back if nobody else changed the file since, and otherwise takes out our entry only. A file or a list that we made is removed again if nothing else is in it.

**Long Commands works the same way.** Four lines at the end of `~/.zshrc` load a script from the app's own folder, if it's there. The script tells the app when a command begins and ends, and what it was. It waits for nothing, changes nothing about the command and is silent while the app isn't running. A space in front of a command keeps it out of the shell's history, and out of here too.

**Hooks go when the switch goes.** Turning off the feature, or one agent, removes the entry. Quitting the app doesn't, since the script is silent without it.

**What the island can answer.** Allow or deny, for this one question. Some questions need more than that (a choice between options, a plan to approve). Those only show that the agent waits, with a button to its terminal.

**Always Allow is ours, not the agent's.** It's a list in the app, shown in Settings with a button to take back each entry. One entry covers the same agent, in the same folder, with exactly the same command or the same file. There are no patterns: a prefix like `git ` would also cover `git x; rm -rf ~`.

## Security pass

Checked against the code, by a second reader who hadn't written it, and by tests (`AgentApprovalsTests`, `HookFileTests`, `ConfigFileTests`, `LocalSocketTests`, `LongCommandsTests`):

| Rule | How it's kept | Checked by |
|---|---|---|
| Off by default | No hook is written, no socket exists and no script is installed until the feature is on. | `everyFeatureCleansUpAfterStop`; a trial run with an empty home folder |
| Only this user can connect | The socket is in a folder with mode 0700 and has mode 0600 itself. The app also asks the system for the user at the other end and drops anyone else. No port, so no web page and no other computer. | `socketIsPrivate` |
| Only a click answers | Links, Shortcuts, the local API, knocks and the palette can't allow or deny. There's no command for it. | Reading the code; `noCommandAnswers` |
| No click by accident | The buttons do nothing in the first 0.7 seconds after a question comes into view, and again after the question changes. | `ignoresEarlyClicks`, `waitsWhenItAppears` |
| What you see is what runs | A command that doesn't fit has no Allow button. Review opens the whole text, and Allow works there once its end was on screen. The strip measures its text as it's drawn, at every size. Characters that can't be seen or that turn text around are shown as codes. | `longCommandsNeedReview`, `stripShowsEverything`, `noticesCutText`, `readsToTheEnd`, `showsHiddenCharacters` |
| Nothing is left out | The question shows every field, and the name of any tool that isn't one of the agent's own basic ones. The one exception is Claude Code's description of its own command. In Codex the description can be the question itself (which server a command wants to reach), so it's shown and has to match. Input of an unknown shape isn't asked about here. | `questions`, `codexNetworkQuestions`, `leavesStrangeInputAlone` |
| The agent isn't held up | Only a question waits. A finished reply is let go before the app does anything with it, even if the app is busy. | `neverHoldsUpAReply` |
| No answer means no decision | Closing the island, quitting, a crash, a timeout, a question over 4 MB or one that can't be read all end without an answer. | `givesNoAnswerInTime`, `givesNoAnswerWhenStopped` |
| An answer reaches its own question | Each connection carries one question and gets one answer. If the agent hangs up first, because it was answered in the terminal, the question leaves the island. | `answersTheRightQuestion`, `leavesWhenAnsweredElsewhere` |
| Standing approvals can't widen | Exact match on agent, folder, tool and input. Kept in a file only the user can read. | `standingApprovalsAreExact` |
| The user's settings survive | Byte-for-byte tests over many shapes of file, links to other folders included. If our backup is lost, only our own part is taken out. Tests and trial runs use a temporary home folder. | `HookFileTests`, `ConfigFileTests`, `restoresTheFile` |
| Nothing of a question or a command in the log | The log names the agent and the kind of event, and problems with a file. | Reading the code |

What it doesn't protect against:

- **A program running as the same user.** It can already change the settings files, read the agent's logs and run commands itself. It could also pretend to be an agent and show a question; the answer would then go to that program and to nobody else.
- **Settings files somewhere else.** Only the usual places are changed. With `CLAUDE_CONFIG_DIR`, `CODEX_HOME` or `ZDOTDIR` set to another folder, the agent or shell doesn't see the hook, and nothing happens.
- **A command that hides what it does.** The island shows the text, not the effect: `./build.sh` says nothing about what's in the script. The terminal has the same limit.

## Things to know about the agents

- **Claude Code** reads changed settings while it runs. In its main window it asks in the terminal at the same time, and the first answer counts.
- **Codex** runs a new or changed hook only after the user has trusted it with `/hooks`. Settings says so. It asks in the terminal only once the hook has ended, so there the two minutes are really a wait.
- Codex refuses fields it doesn't know in `hooks.json`, so our entry carries no mark of its own. It's recognized by the path of the script.

## Consequences

- Another agent needs a reader for its question and a place for its entry, and nothing else.
- The script is installed again at every start, so an update of the app can change it. Its path must not change: Codex would ask for trust again.
- If someone sorts or reformats a settings file while the hook is on, removing still works, but the original bytes don't come back.
