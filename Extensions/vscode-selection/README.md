# Agent Buddy Selection

Tells [Agent Buddy](../../README.md) on your Mac what you select in VS Code (or Cursor, Windsurf, VSCodium), so it can go with a prompt you send from one of its agent windows, as Zed's selection does. VS Code then needn't be switched into its screen reader mode, which plays sounds.

- It runs on the Mac, also in a window on a server (Remote - SSH): the selection's file and lines say which server.
- It writes only while Agent Buddy has an agent window open, to `~/Library/Application Support/AgentBuddy/selections` (a file per window, only yours to read). Agent Buddy clears it when its last agent window closes. Nothing leaves the Mac, and nothing is sent anywhere unless you send a prompt with it.
- No settings, no commands.

Agent Buddy installs it from **Settings › General › Selections**. To build it yourself: `scripts/make-vscode-extension.sh`, then `code --install-extension build/agent-buddy-selection.vsix`.
