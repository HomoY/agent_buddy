# Agent Buddy's window

**Included:** a double click on the floating panel: New Session, Projects, Token Usage, Agent Windows and Settings, each a page beside a sidebar, with your limits at its foot.<br>
**Here we show how to:** find everything that isn't your limits in one place, as Typeless lays out its own.

One click on the floating panel (or the menu bar icon) opens the popover: your limits, and with the chart button, your tokens. **Double-click** the floating panel for Agent Buddy's window; ⧉ at the top of the popover opens it too, and so does **Open Agent Buddy** when you right-click the floating panel or the menu bar icon.

While the window is open, Agent Buddy is in the Dock and in **⌘Tab** like any app, with its own menus (**Agent Buddy › Settings…**, **⌘,**); click its Dock icon to bring the window back. Close the window and Agent Buddy is back in the menu bar alone.

<img src="tokens.png" width="860" alt="Token Usage">

- **Token Usage:** the period's totals as tiles (tokens, with a day's average; input, output, cache write and cache read, each with its share), a taller chart by hour or day with each agent's colour named (point at a column for its numbers), each **agent with its models** (point at a model for its input, output and cache) beside the **biggest jobs** (click one for its prompt and answer), as tall as each other, tokens by **where** (this Mac or a server), and **sessions and projects**. **Today**, **7 days** or **30 days**; ↻ counts again.
  - **Sessions and projects:** **By session**, each session of the period with its tokens and share, or **By project**, each folder (here or on a server). Click one (or **▸**) to open it: a session for each model's tokens, a link to its agent window, and its jobs; a job for its own; a project for its sessions. Double-click a session to open its agent window.

<img src="tokens-sessions.png" width="640" alt="Token Usage: sessions and projects, a project opened down to a job">

<img src="projects.png" width="860" alt="Projects">

- **Projects:** every folder your agents work in, as Claude's projects are: [more](../5-projects/README.md).

<img src="new-session.png" width="860" alt="New Session">

- **New Session:** a Claude Code or Codex session in a folder you've worked in, here or on a server; **Start** opens its agent window, and your first prompt begins it. ⇧⌘N still opens it as a window of its own.

<img src="windows.png" width="860" alt="Agent Windows">

- **Agent Windows:** every agent window with finished jobs, by day, kept for 90 days, with a search. Click one for its prompts; ↗ goes to where it runs.

<img src="backup.png" width="860" alt="Back Up & Migrate">

- **Backup:** what every agent keeps on this Mac, counted: Claude Code's, Codex's and Copilot's chats (with the oldest), their memory and instructions (Claude Code's memory for each project, CLAUDE.md, AGENTS.md, Codex's memories), their settings and customizations (settings, skills, commands, subagents, MCP servers), and Agent Buddy's own settings. Nothing is backed up by itself.
  - **What to back up:** **Everything** (each agent's chats, memory and settings, ticked or not), or **Projects and chats**: every project on this Mac with its Claude Code and Codex chats; tick a project for all its chats, or open it and tick some, with Claude Code's memory of each project if you like. Search finds projects and chats by name.

    <img src="backup-chosen.png" width="860" alt="Backing up chosen projects and chats">

  - **Back Up Everything…** (or **Back Up Chosen Chats…**) puts what's ticked into one zip, where you choose. Sign-ins (`.credentials.json`, `auth.json`, and the API key in `~/.claude.json`), caches and logs are never in it; keep it private, as settings can hold keys you put in them (an MCP server's, say). Claude Code deletes chats it hasn't touched for 30 days (its `cleanupPeriodDays`): a backup keeps them.
  - **Migrate from a Backup…** opens one and shows what's in it: tick what to bring in, and whether what's on this Mac is kept (what's missing added) or replaced. On a Mac with another home folder, Claude Code's chats follow it. Agent Buddy's own settings take effect when it opens again (**Relaunch Agent Buddy**).

<img src="settings.png" width="860" alt="Settings">

- **Settings:** its four tabs, each group with room to breathe: its title and what it's for above it, its choices on a card: [more](../4-settings/README.md).

At the foot of the sidebar, your limits as the floating panel shows them.
