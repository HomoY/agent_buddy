# Projects

**Included:** every folder Claude Code and Codex work in, its sessions, a box to start one there, its instructions and Claude Code's memory of it.<br>
**Here we show how to:** keep your projects in one place, as Claude's projects are, and change what their agents are told.

<img src="projects.gif" width="582" alt="Projects: the list, a project, its instructions and memory, and CLAUDE.md being edited">

Choose **Projects** in [Agent Buddy's window](../6-window/README.md) (double-click the floating panel), or press **⇧⌘P** in any Agent Buddy window.

1. **Every project, as a card.** A project is a folder Claude Code or Codex has worked in, on this Mac (from their session logs) or on your servers (from the agent windows Agent Buddy keeps). Each card shows its name, its description or folder, the agents that worked there, how many sessions it has and when it was last used. Search them, show the **Starred** ones, or sort by **Activity** or **Name**. Point at a card for its ☆; right-click it to star it, give it a name and description, show it in Finder, or hide it from the list (**Show hidden** brings it back). **New Project** adds a folder before any agent has worked there: on this Mac, or, with servers in Settings, **Folder on** a server, typed or picked from those used there, checked over SSH (and made, if you tick it).
2. **A project.** Type in the box at the top and press Return to start a session there, in **Claude Code** or **Codex**: its [agent window](../2-agent-windows/README.md) opens with your prompt as the first. Below, every session there, newest first, with its name and first prompt: click one to open its agent window and carry on. **⌘[** goes back to the list.
3. **Instructions and memory.** **Instructions** are what every session in the folder is told: Claude Code reads **CLAUDE.md** (or **.claude/CLAUDE.md**, and your own **CLAUDE.local.md**), Codex reads **AGENTS.md**; one not made yet is offered, to write. **Memory** is what Claude Code has learned there and keeps between sessions: **MEMORY.md**, its index, and the notes it points to. Right-click a memory to **Forget** it (it goes to the Trash).
4. **Edited here.** Click a file to read and change it; **Save** (**⌘S**) puts it where the agents read it, as they start. If an agent changed it while you had it open, Agent Buddy says so before saving over it.

Names, descriptions, stars and hidden projects stay in Agent Buddy; the agents don't see them. A project on a server shows its sessions and starts new ones there, and its instructions and Claude Code's memory of it are read and saved there over SSH (with python3, as the token counter is); Forget moves a memory into `memory-forgotten` beside it, to put back by hand.
