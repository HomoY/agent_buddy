# Agent Buddy

A super light app for managing all your LLM AI tools.

- **One click, two clicks:** click the floating panel (or the menu bar icon) for your limits and tokens; double-click it for **Agent Buddy's window**, after Typeless's: New Session, Projects, a fuller Token Usage, Agent Windows and Settings, each a page beside a sidebar. While it's open, Agent Buddy is in the Dock and in ⌘Tab like any app.
- **Plan limits at a glance:** Claude (its week and where it went, each model's share of it, and a dollar allowance when your plan has one), ChatGPT's Codex (with when its free resets expire) and Copilot: how much is used and when each resets, in a floating panel and the menu bar.
- **Job reminders:** a notification or an on-screen card when an agent finishes, with its last words.
- **Agent windows:** every prompt of a session with its answer and steps, LaTeX formulas typeset, and a summary of the changes it made, on frosted glass. Search them, keep several as tabs of one window, and ask more, even while the agent works, taking along the words you've selected in Zed, Safari, Chrome, VS Code and other apps. Open the session here in Agent Buddy, or jump to where it's open; lights show where it's open and how well it's reached.
- **New sessions:** start a Claude Code or Codex session from Agent Buddy, in a folder you've worked in, on this Mac or a server.
- **Projects:** every folder your agents work in, as Claude's projects are: its sessions, a box to start one there, its instructions (CLAUDE.md, AGENTS.md) and Claude Code's memory of it, to read and edit, here or on a server. Star, name, describe or hide them.
- **Back up and migrate:** what every agent keeps on this Mac, counted: Claude Code's, Codex's and Copilot's chats, their memory and instructions, their settings, and Agent Buddy's own. One click backs it all up, or just the projects and chats you tick, into one file you choose where to keep (sign-ins stay out; keep it private, as settings can hold keys you put in them); Migrate brings a backup in, on this Mac or a new one, joining shared lists like prompt history rather than replacing them. Nothing is backed up by itself.
- **Token usage statistics:** today, 7 days and 30 days, by agent, model, server and job.
- **Remote server management:** agents you run on your servers over SSH are followed too.
- **Keep agents working:** the Mac stays awake while agents work, until they're done; once set up, with the lid closed too, and the jobs at work under your name on the lock screen.

Works with Claude Code, Codex, GitHub Copilot, DeepSeek Harness, Gemini CLI, OpenCode, Qwen Code and Cursor's agent CLI ([what each supports](#agents-it-supports)).

## A quick tour

Drawn from made-up sample jobs. Each folder under [`docs/tour`](docs/tour) has its pictures with the steps.

### Always in control of how much token is left, and when it resets ([more](docs/tour/1-usage/README.md))

**Included:** the floating panel, every limit with its reset time (on Ultra, Claude's week and Fable's share of it), everyone's next Codex reset, and finished jobs.<br>
**Here we show how to:** read your limits at a glance, open the details, and find the jobs that finished.

<img src="docs/tour/1-usage/limits.gif" width="582" alt="The floating panel and the popover: every limit and its reset time">

### Control all your agents in one place ([more](docs/tour/2-agent-windows/README.md))

**Included:** the list of agent windows, and a window's prompts, answers and tokens.<br>
**Here we show how to:** open an agent window from a finished job or the list.

<img src="docs/tour/2-agent-windows/open.gif" width="582" alt="Opening an agent window">

**Included:** latex formulas support, tables, code boxes, every step the agent took, and the change summary.<br>
**Here we show how to:** read an answer, open a step for what it printed, and see every change the agent made.

<img src="docs/tour/2-agent-windows/answers.gif" width="582" alt="Formulas, tables, code, steps and the change summary">

**Included:** the red notice when another program has a Codex chat open, with Jump, a server's signal, and windows as tabs.<br>
**Here we show how to:** see when a chat can't be sent to from here and jump to where it's open, see how well a server is reached, and keep several windows as tabs.

<img src="docs/tour/2-agent-windows/open-and-jump.gif" width="582" alt="A chat open in another program, a server's signal, and tabs">

**Included:** the message box, with + for files, the mode, model, effort and fast mode, `@` for files, `/` for commands, dictation, Stop, and sending while it works (**Queued**, **Send Now**).<br>
**Here we show how to:** ask the agent from the window, as you would in its own.

<img src="docs/tour/2-agent-windows/message-box.gif" width="582" alt="The message box">

**Included:** selections from Zed, from other apps and copied from VS Code, Accessibility, Agent Buddy's VS Code extension, and the selection shown with its prompt.<br>
**Here we show how to:** send what you've selected with a prompt, and give Agent Buddy permission to read it.

<img src="docs/tour/2-agent-windows/selections.gif" width="582" alt="Selections, Accessibility and Agent Buddy's VS Code extension">

> **Note on selections:** Zed needs no permission. VS Code (and Cursor, Windsurf, VSCodium) needs Agent Buddy's small extension: click *Install Agent Buddy's extension* under an agent window's message box, or tick **VS Code extension support** under **Settings › General › Selections**, which offers to install it if it's missing (point at it for why VS Code needs it). Other apps need **Accessibility** for Agent Buddy: allow it under **System Settings › Privacy & Security › Accessibility**. Without the extension, press **⌘C** in VS Code to copy what you selected.
>
> Chrome keeps its selection to itself: select the text and press **⌘C**, which works in VS Code too.

**Included:** the prompt tree, prompts *Edited away* by a rewind, and prompts *Sent separately*.<br>
**Here we show how to:** find what you asked before rolling back, and open it.

<img src="docs/tour/2-agent-windows/tree.gif" width="582" alt="The prompt tree">

**Included:** search (⌘F) through every prompt and answer, the words marked, and from one to the next.<br>
**Here we show how to:** find what you asked, or were told, before.

<img src="docs/tour/2-agent-windows/search.gif" width="582" alt="Searching a window's prompts and answers">

**Included:** a new Claude Code or Codex session from Agent Buddy, in a folder you've worked in, on this Mac or a server.<br>
**Here we show how to:** start one without opening the agent first: pick the folder, then send the first prompt. Or branch a session you have.

<img src="docs/tour/2-agent-windows/new-session.gif" width="582" alt="The New Session window, a new session's agent window, and its first prompt">

### Token usage summary ([more](docs/tour/3-token-usage/README.md))

**Included:** today, 7 days and 30 days by agent, model and server, day-by-day charts, and a table.<br>
**Here we show how to:** see where your tokens went.

<img src="docs/tour/3-token-usage/tokens.gif" width="582" alt="Token usage today, by day and as a table">

### Settings ([more](docs/tour/4-settings/README.md))

**Included:** Settings › General and Settings › Servers.<br>
**Here we show how to:** choose the agents to track, and follow agents on your servers.

<img src="docs/tour/4-settings/general-and-servers.gif" width="582" alt="Settings › General and Settings › Servers">

**Included:** keeping the Mac awake while agents work, with the lid closed too and under your name on the lock screen once set up, and how many jobs each agent has at work.<br>
**Here we show how to:** keep long jobs running when you step away.

<img src="docs/tour/4-settings/while-working.gif" width="582" alt="Keep agents working">

**Included:** Settings › Reminders, and a reminder card.<br>
**Here we show how to:** choose what reminds you, and how.

<img src="docs/tour/4-settings/reminders.gif" width="582" alt="Settings › Reminders, and a reminder card">

**Included:** light and dark, transparency, agent windows as frosted glass or tabs, and the text's size and typeface, for Agent Buddy and its agent windows.<br>
**Here we show how to:** change how Agent Buddy looks.

<img src="docs/tour/4-settings/appearance.gif" width="582" alt="Appearance">

<img src="docs/tour/4-settings/appearance-windows.gif" width="582" alt="Agent windows: frosted glass, dark, and in a larger serif">

### Projects ([more](docs/tour/5-projects/README.md))

**Included:** every folder Claude Code and Codex work in, its sessions, a box to start one there, its instructions and Claude Code's memory of it.<br>
**Here we show how to:** keep your projects in one place, as Claude's projects are, and change what their agents are told.

<img src="docs/tour/5-projects/projects.gif" width="582" alt="Projects: the list, a project, its instructions and memory, and CLAUDE.md being edited">

### Agent Buddy's window ([more](docs/tour/6-window/README.md))

**Included:** a double click on the floating panel: New Session, Projects, Token Usage, Agent Windows and Settings, each a page beside a sidebar, with your limits at its foot.<br>
**Here we show how to:** find everything that isn't your limits in one place, as Typeless lays out its own.

<img src="docs/tour/6-window/tokens.png" width="860" alt="Agent Buddy's window: Token Usage, with tiles, a chart, each agent with its models beside the biggest jobs, and sessions and projects">

## Agents it supports

| Agent | Plan limits | Job reminders | Agent window | Every step | Ask from the window, stay connected | Token usage | On your servers |
| --- | :-: | :-: | :-: | :-: | :-: | :-: | :-: |
| **Claude Code** | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ |
| **Codex** (ChatGPT) | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ |
| **GitHub Copilot** | ✅ | ✅ | ✅ | ⬜ | ⬜ | ✅ | ✅ |
| **DeepSeek Harness** (`dsh`) | ⬜ | ✅ | ✅ | ⬜ | ⬜ | ✅ | ⬜ |
| **Gemini CLI** | ⬜ | ✅ | ✅ | ⬜ | ⬜ | ✅ | ⬜ |
| **OpenCode** | ⬜ | ✅ | ✅ | ⬜ | ⬜ | ✅ | ⬜ |
| **Qwen Code** | ⬜ | ✅ | ✅ | ⬜ | ⬜ | ✅ | ⬜ |
| **Cursor's agent CLI** | ⬜ | ✅ | ✅ | ⬜ | ⬜ | ✅ | ⬜ |

✅ supported · ⬜ not yet. Plan limits are Claude's week, each model's week (on newer plans such as Ultra, a model's share of the week, such as Fable's *up to 50% of your week*), and its 5-hour session on plans that still have one, with the plan named as Claude names it, and any usage credits in use (from Claude Code's own engine, with a `get_usage` control request), the Codex limits on your ChatGPT plan (from the Codex CLI's `app-server`), and Copilot's premium requests this month (from GitHub's `copilot_internal/user` endpoint, with your GitHub CLI sign-in). The other agents have no plan limits to show; Agent Buddy follows them through their own session logs.

The numbers show in a small floating panel above your windows, on every Space and over full-screen apps. Claude's week shows tagged `wk`, then each model's week by its name, e.g. `CLAUDE wk 38% Fable 22%`, then `GPT 28%` and `COPILOT 27%` (a Claude plan that still has a 5-hour session shows it first, tagged `5h`). Numbers turn orange from 70% and red from 90%.

- **Moving it:** drag it anywhere. It stays on screen, snaps to an edge you drop it near, and remembers its place.
- **Clicking it:** click it for the details. Right-click for Show Details, Hide Floating Panel and Quit.

**Menu bar.** The menu bar shows Agent Buddy's symbol. Click it for the details. Right-click it to hide or show the floating panel, or to quit. In Settings, **Menu bar shows** can switch it to the usage numbers or hide it. The menu bar item and the floating panel can't both be hidden, so Agent Buddy is always reachable. Click the item to see every limit with its reset time, plus your recent jobs.

**Everyone's next Codex reset.** Besides your own weekly limit, OpenAI now and then resets everyone's Codex limits early. When it has announced the next one, Agent Buddy shows when under ChatGPT's limits, with a countdown and what was said; otherwise nothing shows. The data comes from [codex-reset.com](https://codex-reset.com/), a community tracker that isn't OpenAI's. It's asked at most every 10 minutes, and credited where it shows, as the site asks. It's on whenever **OpenAI** is ticked under **Settings › General › Agents to track**; **Settings › Reminders › OpenAI resets everyone's Codex limits** reminds you when one lands (off unless you turn it on).

## Reminders

- **Job finished.** When Claude Code, Codex or Copilot finishes a turn, you get a reminder such as *"Claude Code job finished — Agent usage menu bar app · head_show · took 3m 12s"*, optionally with the agent's last words. Failed turns and turns stopped by a usage limit are reported too; turns you interrupt are not.
- **Claude session reset.** On plans with a 5-hour session, when that window ends, you get *"Claude session reset"* so you know the full limit is back.
- **Limit warnings.** A reminder when any limit passes 90%, and when one runs out.
- **Missed while closed.** A job that finished in the 10 minutes before Agent Buddy started (or while a server was out of reach) is still listed and reminded of, unless Agent Buddy had already seen it before a restart; cleared jobs don't come back.

Reminders arrive as macOS notifications. If notifications are off for Agent Buddy, or if you choose it in Settings, Agent Buddy shows its own card at the top right of the screen instead.

**One reminder per agent window.** Jobs from the same agent window (one Claude Code session, Codex session or Copilot session, wherever it runs) fold together. When a second job finishes there, its reminder replaces the first one's and says *"Claude Code · 2 jobs finished"*, and Notification Center stacks the window's reminders together.

**Finished-jobs badge.** A blue round number in the floating panel counts the agent windows with finished jobs since you last cleared the list. It also shows in the menu bar when that shows the usage numbers. Click to see them at the top of the popover, one row per window with its number of jobs. Click a row to list its jobs.

- **One window:** swipe it left with two fingers to remove it. You can also right-click it, or click the × that appears when you point at it.
- **All of them:** press **Clear**, and the number disappears.

## Keep agents working

Under **Settings › General › Keep agents working**, one tick: **Keep the Mac awake while an agent is working.** It works like Codex's "Prevent sleep while running", but for every agent Agent Buddy watches, on this Mac and on your servers. While one is in the middle of a job, the Mac doesn't go to sleep on its own (the display still may). Under it, a line says how many jobs each agent has at work, such as "2 jobs running by Claude Code, 1 job by Codex"; point at it for each one.

**Set Up…** asks for your admin password once, and adds two more things to the same tick:

- **With the lid closed too.** Closing a MacBook's lid makes macOS sleep, whatever an app asks, so agents stop until it opens. Agent Buddy switches macOS's sleep off (`pmset -a disablesleep 1`) while an agent works, and back on (`0`) as soon as none is, when Agent Buddy quits, or below 20% battery on battery (putting a closed Mac to sleep then); if it's ever killed or crashes, a small watcher it leaves switches sleep back on at once, and if that can't, Agent Buddy does when it next opens. If you'd already switched sleep off yourself, it's left as you had it. A closed MacBook in a bag stays awake, and warm, while agents work.
- **Under your name on the lock screen**, as macOS's lock screen message (the one in **System Settings › Lock Screen › Show message when locked**): "Agent Buddy: 2 jobs running by Claude Code, 1 job by Codex", with "Kept awake till they're done, lid closed too" under it. A message of your own stays, under the agents, and is put back as it was when they're done, when Agent Buddy quits, or (if it ever quits without) when it next opens. macOS may read the message only as the lock screen comes up, so jobs starting or finishing while it's locked may show at the next lock.

Set Up puts in place a rule letting Agent Buddy run just those two `pmset` commands (`/etc/sudoers.d/agent-buddy-sleep`), and a small helper that writes the lock screen message and nothing else (`/Library/PrivilegedHelperTools/agent-buddy-lock-message`) with a rule for it (`/etc/sudoers.d/agent-buddy-lock-message`), both rules checked with `visudo`. **Undo…** takes them all away. Until it's set up, a quiet notification lists the agents at work while the Mac is locked; it needs notifications allowed for Agent Buddy, with **Show previews: Always**, and a Focus silences it unless Agent Buddy is among its allowed apps. `pmset -g assertions` shows the hold, naming the agents. Off unless you turn it on.

An agent counts as working from your prompt until its job ends, and a Claude Code session goes on counting after its turn while agents it sent off in the background, or a workflow run, still work (until each finishes, or goes quiet for 20 minutes). A job that goes quiet for 20 minutes stops counting. If the agent's process is still running on this Mac, it keeps counting for up to 3 hours, because a long build or test writes nothing until it's done. The section also lists who's working now.

## Agent windows

Click a reminder to open that agent window's history. This works for the macOS notification, the on-screen card, a row under Finished jobs, and a row under Agent windows. It lists every prompt you asked there, oldest first, as a tree:

- **Each prompt** shows when you asked it, how the turn went ("done in 3m 12s", "interrupted", "stopped with an error", "working"), the tokens its turn used, and its first two lines. A bell marks the turns Agent Buddy reminded you about.
- **Reading:** the latest prompt is open, with the agent's whole answer below it, formatted from its Markdown: formulas (`$…$`, `$$…$$`, `\(…\)`, `\[…\]`) typeset by KaTeX (with dsfont's `\mathds` and bbm's `\mathbbm` too, as in 𝟙 and ℝ), code in boxes with its language and colours (a box of one line, such as a command, has a **Copy** button), tables, lists and links (web links open in your browser; links to files open in your editor, see **Files**). Click any other prompt for all of it, the start of its answer (**Show the whole answer** for the rest), and a table of each model's input, output, cache write and cache read tokens. Click its time line to fold it again. While it's open, select any of its text and press ⌘C to copy it.
- **Every step:** an open prompt shows what the agent did in its turn, each after a ● as its terminal shows it. What it wrote shows whole (black ●). Its actions (green ●) take a line or two: a run of them that went well folds into one line, such as *Read 2 files, ran 3 commands* (click it for each one), and a change shows as *Update(content/sm/07_inverse.tex) ⎿ 1 addition, 1 removal*. Click an action for what it printed. A failed one shows apart, with a red ● and its error in a line. The turn's changes come together at the end under **View changes** (the files and lines changed), each change's diff numbered by the file's lines; a change's **View** opens it there. A change over 10 lines folds until you click **Show N lines**. Claude Code's and Codex's turns show their steps (Codex's code-mode scripts too: the commands they run and the patches they apply), in a session on this Mac or on a server; they're read when you open the prompt, and kept up while it runs. Copilot's turns show the answer.
- **New session:** start a Claude Code or Codex session from Agent Buddy, without opening the agent first. **New Session** in Agent Buddy's window (or ⇧⌘N for a window of its own) lists the folders your agents worked in, newest first, on this Mac (from their logs) and on your servers (from the agent windows Agent Buddy keeps). Pick one and the agent, then **Start**; **Choose Folder…** takes any folder on this Mac, **Folder on a Server…** a path on a server. In an agent window, ⌘N (or ✎ in its title bar) begins one in the same folder, with what its box has chosen (mode, model, effort). An agent window opens, empty; your first prompt begins the session there, as `claude` or `codex` would, and from then on it's a session like any other. Codex names its session as it begins it: the window takes that name. Before the first prompt, choose how it may act: nothing can ask you for permission, so **Ask first** refuses edits.
- **Saved prompts and skills** moved to [Prompt Board](../prompt-board), an app of their own: **⌃⌥P** in any app (an agent window's message box too) finds one and pastes it there, and its board lays them out as stickers. It brought over the prompts, skills and board you kept here.
- **Branch:** branch a Claude Code or Codex session from any prompt in its tree: the branch icon at the right of a finished prompt (or right-click it, **Branch from Here**), or **Branch This Session** in the window's ✎ menu (⌥⌘N) for the latest. First you name it (it suggests *Branch of …*; type over it). The branch is a new session with the conversation up to that prompt and its answer, on this Mac or the session's server; the session itself stays as it is. Its window is titled with its name and shows that conversation, ending with a line where the branch begins. The agent keeps the name as the session's own, so it's what Agent Buddy, Claude Code's `/resume` list and Codex's thread list show. A Codex branch is made at once (`codex app-server`'s `thread/fork` through that turn, then `thread/name/set`) and its window opens on it. A Claude Code branch is made by its first prompt (`claude -p --resume ID --fork-session --resume-session-at MESSAGE --name NAME`), which goes to it; a Claude Code too old for `--name` makes it unnamed. Either way it's sent as the session's own box would (its mode, model and effort), and from then on it's a session like any other. Turns copied into a branch don't remind you again.
- **Files:** a file an answer names opens at its line when you click it. That covers a link to a file (Claude Code's `Sources/App.swift#L42`, Codex's `/Users/me/app/App.swift:42`), a path written as code (`Sources/main.swift:30`), a changed file's name in the steps, which opens at the change, and the citations Codex writes in place of a file's name (`:codex-file-citation{path="…" purpose="output"}`), which show as the file's own name — the one it wrote in Agent Buddy's blue, one it only read in grey. Codex's mark for the comment an answer replies to (`:codex-annotation{…}`) shows as a quiet *Comment 1* above the answer instead of as written. It opens in the editor the session runs in: VS Code (or Cursor, Windsurf, VSCodium) or Zed, with a session on a server opened on that server through Remote - SSH or Zed's SSH. A session in a terminal opens it in an editor you have open, or else the app that opens that kind of file. A relative path is from the session's folder, and, when it isn't there, from the folder the agent was working in: agents write a path from wherever they were (`output/paper.pdf` from a folder below the session's, or `../../main.tex` from deeper down), so Agent Buddy looks under the session's folders for a file whose path ends that way, and takes the one nearest the top. Folders that fill with built and fetched copies (`node_modules`, `build`, `dist`, `.git`…) are passed over, unless the path itself names one. A folder shows in Finder; a file that really isn't there says so under **Jump to**.
- **Text size and font:** **Settings › Appearance** has two boxes, each with a size and a typeface (System, Serif or Mono). **Agent windows** sets the prompts, answers and message box in every agent window; **Aa** at the right of an agent window's title bar sets the same, and there ⌘+ and ⌘− change it a point at a time and ⌘0 puts it back. **General display** sets the rest of Agent Buddy, as a percentage from 85% to 150%: the menu bar panel (which widens with it), the floating panel, statistics, settings, reminder cards and the agent windows' headings. Code stays monospaced.
- **Branches:** when you rewind Claude Code to edit an earlier prompt, the prompts you left behind hang off the line, marked "Edited away".
- **Frosted glass:** agent windows are frosted glass: what's behind them shows through, blurred, as in Finder's sidebar, and the message box stays solid. Turn it off under **Settings › Appearance › Agent windows: glass and tabs**; **Transparency** still applies on top.
- **Small windows:** an agent window goes down to 360 × 340. Below about 600 points tall or 520 wide, the header fits in a line, the message box grows to three lines at most, and its explanations step aside (its warnings stay), so the prompts keep their room.
- **Keeping up:** while the agent works, the window follows its session's log. A Claude Code log, and the steps of the turn at work, are read on from where the window last stopped, so a long session's log (a hundred megabytes or more) costs no more to follow than a short one's. **Refresh** (⌘R) reads it whole again. A window out of sight (covered by other windows, in the Dock, or with Agent Buddy hidden) reads nothing until it shows again, then catches up; a prompt sent from it is still followed, so you're told when it's done. Many windows open each look at their own moment, so they don't all work at once.

**Agent windows.** **Agent Windows** in Agent Buddy's window lists every agent window with finished jobs, by day, with a search. They stay there after you clear Finished jobs, for 90 days, so their prompts can still be opened. Swipe one away, or right-click it, to remove it. Windows whose jobs finished before this list existed are read back once from Agent Buddy's log.

**⌘J** in an agent window takes you to where the session runs, if its window is open (so does **Jump to VS Code** in the red notice when another program has the chat open):

| Where it runs | What Jump does |
| --- | --- |
| Zed, local or over SSH | Focuses the project's window |
| VS Code, Cursor, Windsurf or VSCodium, local or Remote-SSH | Focuses the window with the folder, then opens the conversation for Claude Code's and Codex's extensions |
| The Codex app | Opens the thread |
| Terminal or iTerm2 | Selects the tab; macOS asks once whether Agent Buddy may control them |
| Claude and other apps | Brings the app forward |

Agent Buddy finds the window from the agent's process and from the lists of open windows that VS Code and Zed keep. When the window is closed, Jump says so. The notification's **Jump to Window** button jumps without opening the history.

**Pin** (the pin in the title bar, after the close, minimize and zoom buttons) keeps an agent window above all other windows, every app's (Spotify's too), on the desktop where you pinned it; it doesn't follow you to your other desktops. Right-click the pin for the other ways: **Pin on Every Desktop** (above all windows on every desktop, and beside full-screen apps; the pin turns orange), or **Pin to Its Window** (above the window its session is open in, the one ⌘J goes to, and out of sight while another app or another of that app's windows is in front; the pin turns purple; Agent Buddy tells VS Code's and Zed's windows apart by their titles, which takes the Accessibility permission). Click the pin again to unpin.

**Tabs.** Several agent windows can be one window with tabs, each tab named for its session. Choose **Merge All Agent Windows** from the Tabs menu in a window's title bar (beside **Aa**), or turn on **Open New Agent Windows as Tabs** there or in **Settings › Appearance › Agent windows: glass and tabs**. Drag a tab out, or choose **Move Tab to New Window**, for a window of its own. ⌘⇧] and ⌘⇧[ go to the next and previous tab. Pinning a tab pins the whole window; tabs out of sight don't read their logs until you choose them.

**Search.** ⌘F, or the magnifying glass at the foot of the window, searches every prompt and answer in the session, whatever the case or accents. It says how many prompts have the words, opens the newest of them with its whole answer, and marks the words in the prompt and in the answer. Return or ⌘G goes to the next, ⇧⌘G to the one before, and Esc ends the search.

For a job on a server, Agent Buddy fetches the history over SSH, as it does for the reminders. The script there reads only session logs in the agents' own folders.

**Reply from the window.** Type in the box under the history and press Return to send the agent a prompt (Option-Return starts a new line). It works for Claude Code and Codex sessions, on this Mac and on your servers:

- The agent's own command resumes the session with no window: `claude -p --resume ID` or `codex exec resume ID`, in the session's folder, with its model, and on a server over SSH. The prompt goes in on stdin.
- It keeps the session's permission mode (Claude Code) or sandbox (Codex), but anything that would ask you for permission is refused, as nobody is there to answer. A session that skipped permission checks, or had full access, keeps the checks when sent from here.
- Codex keeps the session's permission profile (`:workspace`), and, if the session lets Codex's own reviewer approve steps beyond its sandbox (`approvals_reviewer = "auto_review"`, as VS Code's Codex can), the reviewer goes on deciding them. On a server whose sandbox can't run commands (Linux `bwrap` without the rights it needs), that's how Codex runs any command or edit, there as in VS Code.
- **The bar under the box**, as an agent's own has it. Each control starts as the session has it, and what you choose holds for what you send from that window:
  - **Pictures and files go into the box itself:** **paste** one with ⌘V (a screenshot copied with ⌃⇧⌘4, a picture copied from a web page, files copied in the Finder), or **drag** it onto the box — a file, or a picture dragged straight out of a web page, Preview or Photos. The box's edge lights up as you drag over it, and what lands there shows as a chip above the box, with × to drop it. A clipboard of plain words is typed into the box as ⌘V always did.
  - **+** adds files or pictures as well (**Add Files or Photos…**, **Paste Image or File**, and **Grab a Picture of the Screen**, which takes one of part of the screen as ⌃⇧⌘4 does: Agent Buddy's windows step out of the way while you choose, and macOS asks once to let Agent Buddy record the screen). Codex is given pictures as pictures; anything else is named at the end of the prompt for the agent to open, and Claude Code opens pictures that way too. Into a session kept open here (Connect to the session when its window opens), pictures go with the prompt itself. For a session on a server, the files are copied there first, to `~/.cache/agent-buddy/attachments` (readable only by you, kept a week).
  - **The mode:** for Claude Code, **Auto** (Claude decides what's safe), **Accept edits** or **Plan**; for Codex, **Auto** (it works in the folder, and Codex's own reviewer decides a step beyond it), **Folder only** or **Read only**. Full access is never offered: nobody is there to watch.
  - **The model and effort:** Claude Code's latest Fable, Opus, Sonnet and Haiku, each by the model it is now (such as *Fable 5.2*, as your Claude Code's own table says, read once a version), with the session's own model first if it's an older one, and effort from Low to Max; Codex's models as Codex lists them, where the session runs (`AgentBuddyChecks --codex-models [HOST]` shows them), each with the efforts it has.
  - **Fast:** fast mode, the same model with faster output (it uses more of your plan). Claude Code falls back to standard speed where a model hasn't it; for Codex, it's offered for models with a fast tier.
  - **The microphone** speaks the prompt into the box: press it, say what you want, and the words appear as you speak; press it again (or Send) to stop, and read it over before it goes. macOS does the listening, on this Mac itself wherever it can — then nothing you say leaves the Mac. It asks once for the microphone and for Speech Recognition. It listens in the Mac's language; right-click the microphone for another (your choice is remembered), or for **macOS Dictation**, the system's own, as pressing fn twice does.
  - **/** at the start of the message lists the agent's commands, as Zed's does: for Claude Code its own that a send can run (`/compact`, `/init`, `/security-review`), yours (`~/.claude/commands`, the folder's `.claude/commands`), your plugins' and your skills; for Codex, your custom prompts (`~/.codex/prompts`, filled in here before sending, as `codex exec` doesn't run them) and its skills (as `$name`). **@** lists the session folder's files and folders (what git tracks and doesn't ignore, or a walk that skips hidden and build folders), best match first, and puts in `@path`. ↑ and ↓ choose, Return or Tab puts one in, Esc closes. For a session on a server, both lists come from the server.
- Your prompt shows at once at the end of the line, marked **Sent from here**, until the session's log has it; then the answer shows as it comes, and the usual reminder comes when it's done. **Stop** ends it. If it couldn't start, its text goes back in the box. While the agent works (on a prompt from here, or one typed elsewhere), keep typing: what you send waits its turn above the box, marked **Queued**, and goes as soon as the answer is done, one after another (× takes one back). Into Codex opened here, it joins the answer under way instead, as typing into Codex while it works does. **Send Now** on one waiting sends it at once: it stops what's under way from here, as **Stop** does, and goes ahead of the others still waiting (into Codex opened here, it joins the answer under way). A prompt at work elsewhere, typed in VS Code say, can't be stopped from here, so it isn't offered then. **Stop** brings what's queued back to the box. Closing the window doesn't stop a prompt: the agent answers it, the reminder comes as usual, and the window opened again for that session shows it still under way, with **Stop**.
- **Bringing them to you:** **⌃⌥A**, from any app, brings every open agent window to the screen the pointer is on, against its right edge: the one you used last in front, each other a step to the left behind it, a window of tabs as one, each keeping its size (but no taller or wider than the screen). Press it again while they're still there, in front, to put them away: Agent Buddy hides, as with ⌘H, and the floating panel stays. Press it once more and they're back. If macOS won't give Agent Buddy the keys (another app has them), Settings says so. Choose ⌃⌥W, ⌥⌘A, ⌃⌥Space, or Off in **Settings › General › Agent windows › Bring them to the pointer's screen**.
- **Open again:** agent windows open when Agent Buddy quits (for an update, a new version, a restart, or as you log out) open again when it does, where they were, tabs together as they were; they don't take you from the app you're in. A new session's window with nothing sent yet isn't kept. Untick **Settings › General › Agent windows › Open them again when Agent Buddy opens** to start with none.
- **Staying connected:** with **Settings › General › Agent windows › Connect to the session when its window opens**, each agent window keeps its session open in Agent Buddy, in the background, with nothing on screen: the agent runs in its own long-running mode (Claude Code reading its prompts as stream-json, Codex's app-server), here or on the server through one SSH connection, and what you send from the box goes into it, as if typed there. It connects once the window has read the session and nothing is under way, reconnects (every half minute at most) if the connection drops, and leaves a Codex thread another program has open alone. If another program opens the thread while it connects, the red notice says so, and it connects by itself once that program lets go (**Stop Waiting** stops it). Closing the window ends it (once an answer under way is done), as does quitting Agent Buddy. On a server, a session whose connection drops without closing (the Mac asleep or offline) ends by itself after 10 minutes without word from Agent Buddy, once no answer is under way.
- **Signal:** for a session on a server, the header says how well it's reached: the round trip there (such as *126 ms*, by a ping, or by reaching its SSH port if the server doesn't answer pings), measured every 20 seconds, with fewer and warmer bars the slower it is; or **Disconnected** when Agent Buddy can't reach the server. If a session couldn't stay connected, a note under the title says why.
- Codex lets one program at a time write to a thread. While a Codex thread is open in VS Code's Codex panel, the Codex app or a Codex terminal, a red notice under the box says *This chat is occupied: it's open in VS Code*, and the box can't send. The notice says what frees it there, since closing the chat isn't enough — that program's Codex holds the thread until it ends or opens another chat. **Jump to VS Code** takes you there to type it instead; **Free It** ends that program's Codex (it asks first, and says what else it has open and what it's working on), which lets go of the thread. Within 20 seconds of its being freed, the box sends again. A prompt Agent Buddy sent itself holds the thread too while the agent answers it: that shows as the session at work, not as another program with it open. Claude Code has no such lock.
- If the session is still open in Zed, VS Code, a terminal or the Codex app, that window won't show this exchange, and what you type there next carries on without it. So it suits sessions whose window is closed, or a quick reply you don't need to see there. In the history, such a prompt is marked **Sent separately**.
- **Your selection goes with it.** While an agent window is open, text you select elsewhere shows above its box, such as *Selected in Zed · main.rs, lines 10–12*, and goes with your next prompt the way an editor's selection goes to Claude Code (as `<ide_selection>`). The prompt shows it in the window: where it came from under the prompt (*main.rs, lines 10–12*), and, opened, the text itself, as do selections an editor sent with a prompt; search finds words in it too. **×** leaves it out. Text you select in an agent window's answers and steps counts too (*Selected in Claude Code · Fix the login page*): select part of one session's answer, and ask about it there or in another session's window. Formulas go as their TeX, and a change's lines with their − and +. In Zed, Agent Buddy reads what's selected from Zed's own database, with no permission needed; for a project on a server, it reads those lines over SSH, on servers you've enabled. In other apps it uses Accessibility (Safari's and Mail's web pages too): allow Agent Buddy once under **System Settings › Privacy & Security › Accessibility** (the link under the box takes you there). If Agent Buddy is listed there as allowed but the link still shows, the permission is for an earlier build (macOS keeps each build's fingerprint, and switching it off and on doesn't renew it): click the link, and Agent Buddy clears that entry so macOS asks again, or remove it there with **−** and add it again. `open -n -W --stdout /dev/stdout /Applications/Agent\ Buddy.app --args --accessibility-status` says whether it's allowed, and what VS Code and Safari show now (how much is selected, never the text). VS Code (and Cursor, Windsurf, VSCodium) keeps what's selected to itself, so Agent Buddy has a small extension for it ([Extensions/vscode-selection](Extensions/vscode-selection)): Ticking **VS Code extension support** in **Settings › General › Selections** offers to install it if it's missing (and *Install* there does too), as does the link under the box; it's installed with VS Code's own command-line tool. It runs on the Mac, also in a window on a server, and while an agent window is open it writes what you select, with its file, lines and server, to a file per window in `~/Library/Application Support/AgentBuddy/selections` that only you can read; Agent Buddy clears it when the last agent window closes. It needs no Accessibility and no screen reader mode. Untick **VS Code extension support** and Agent Buddy stops asking the extension. Chrome doesn't tell at all. In either, without the extension, select and press **⌘C**: the agent window shows *Copied in VS Code · main.rs* until you send it or dismiss it. Copies are only noticed while an agent window is open, and ones a password manager marks secret are skipped. Turn it off under **Settings › General › Selections**. The text stays in memory and goes nowhere but the prompt you send.
- Each send's output is kept for a week in `~/Library/Application Support/AgentBuddy/sends`, or `~/.cache/agent-buddy/sends` on a server. `AgentBuddy --where LOG` shows the command a send would run, without sending.

## Token statistics

Click the chart button at the top of the popover to see how many tokens your agents used. Choose **Today**, **7 days** or **30 days**. Agent Buddy's window has the whole of it (**Token Usage**, or ⧉ beside the chart button): the period's totals as tiles, a taller chart with its legend, each agent with its models (point at a model for its input, output and cache) beside the biggest jobs (click one for its prompt), tokens by where they were used, and each session and project opened down to each job.

- **Total:** the period's total, with an average per day for 7 and 30 days.
- **Agents:** each agent's tokens and share.
- **Columns:** hourly for today, daily for 7 and 30 days, stacked by agent. Point at a column for its numbers, or press **Table** to see every hour or day as rows.
- **Kinds:** input, output, cache writes and cache reads. Cache reads are usually most of it: the agents re-reading earlier context.
- **Models:** the models that used the most.

**Biggest jobs**, on the window's Token Usage page, lists the period's jobs that used the most tokens: the prompt, where and when it ran, and its tokens. Click one for its prompt in its window. **Sessions and projects**, below it, lists the period's tokens **by session** or **by project** (each folder, here or on a server). Click one (or **▸**) to open it: a project for its sessions, a session for each model's tokens and its jobs, and a job for each model's tokens and a link to its prompt. Double-click a session to open its agent window. A job is one prompt and the agent's work on it. Claude Code's and Codex's sub-agents count in the job that started them. The numbers are counted the same way as the totals, and they match them exactly. Copilot reports tokens per session, not per job, so its rows are whole sessions. Jobs on your servers are read over SSH, at most every 10 minutes while the page is open.

The counts come from the session logs on your Mac:

- **Claude Code:** each message's usage, counted once even when a session is forked.
- **Codex:** each model response's usage record.
- **Copilot:** each session's totals, counted when the session ends.

The first count reads the last 35 days, which took about a second for 200 MB of logs. After that, a cache in `~/Library/Application Support/AgentBuddy` means only new log lines are read.

### Servers you work on over SSH

When you run Claude Code or Codex in a remote terminal (VS Code Remote-SSH, Zed remote, or plain ssh), their logs stay on the server. Tick the server under **Settings › Servers** and Agent Buddy covers it like your Mac:

- **Finished jobs remind you.** Agent Buddy keeps one SSH connection open to the server. A small watcher there follows the agents' session logs and streams a slimmed copy of each new line: only the fields that show a turn finished, with text cut to 400 characters. The lines go through the same trackers as your Mac's, so a job finishing on the server gets the same reminder, card and badge, marked "on <server>". If the connection drops, Agent Buddy reconnects after 5, 10, 20, 40, then every 60 seconds.
- **Tokens count.** A small counter runs on the server and brings back only token counts. Each later count reads only new log lines. The Statistics page shows how much was used on this Mac and on each server.

Agent Buddy suggests the hosts from `~/.ssh/config`, Zed's SSH connections and VS Code's Remote-SSH settings, and you can add any `user@server`.

- **Sign-in:** it uses `ssh -o BatchMode=yes`, which never asks for a password, so the server must accept your SSH key, as it does for VS Code and Zed.
- **Requirements:** the server needs Python 3.6 or later. Nothing is installed or left on it, and the watcher exits when Agent Buddy disconnects.
- **Offline servers:** a server that can't be reached keeps showing its last counts, with the reason. Settings shows whether each server is connected ("Watching") or reconnecting, and why.

Your plan limits already include remote use, since they come from your accounts and not from the logs. A server's Codex may be signed in to another ChatGPT account, so its rate-limit snapshots don't change the ChatGPT percentages shown.

## Build and install

Requires macOS 13 or later and Swift 5.9 or later (the Xcode Command Line Tools are enough).

```bash
scripts/build-app.sh              # builds build/Agent Buddy.app
scripts/build-app.sh --install    # also copies it to /Applications (or ~/Applications) and starts it
scripts/build-app.sh --universal  # for Apple silicon and Intel Macs both
scripts/make-dmg.sh               # build/AgentBuddy-<version>.dmg, a disk image to install from
scripts/make-dmg.sh --skip-notarize   # the same, without asking Apple to notarize it
```

**From the disk image.** Open `AgentBuddy-<version>.dmg` and drag **Agent Buddy** onto **Applications**. It runs on Apple silicon and Intel Macs with macOS 13 or later. The images released here are signed with a Developer ID certificate and notarized by Apple, so they open at the first double-click on any Mac.

An image you built yourself is signed with whatever certificate you have — an Apple Development one, or ad hoc — and Apple notarizes neither, so a Mac that *downloaded* it blocks the first open. On macOS 15 or later, open Agent Buddy once, click **Done**, then go to **System Settings › Privacy & Security** and click **Open Anyway** (right-click › Open no longer gets past this). On macOS 13 or 14, right-click Agent Buddy in Applications, choose **Open**, then **Open** again. On the Mac that built it, it opens as is.

To update by hand, quit Agent Buddy from its menu, then drag the new one over the old (from 1.1 on, it updates itself: see below).

**Permissions after a change of certificate.** macOS ties the permissions you give an app to the signature it carries, so a version signed with a different certificate than the one you allowed starts out with none of them. This happens once, on the way from 1.0.0 to 1.1: 1.0.0 wasn't signed with a Developer ID, and every version from 1.1 is.

- **Accessibility** is the one to do by hand, because it doesn't ask. Agent Buddy uses it to read what you've selected in other apps, and to tell editor windows apart for **Pin to Its Window**. Go to **System Settings › Privacy & Security › Accessibility**: if Agent Buddy is listed, select it, remove it with **−**, and add it back with **+**. A tick left over from the old version stays showing but no longer counts.
- **Automation** and the **microphone** look after themselves: macOS asks again the next time you press Jump or the microphone, and you allow it as you did the first time.
- **Notifications**, your settings, your pinned windows and your history are untouched.

The first time it starts, macOS asks whether Agent Buddy may send notifications. Choose **Allow**. If you missed it, turn it on in **System Settings › Notifications › Agent Buddy**.

To start Agent Buddy when you log in, tick **Launch at login** in its Settings.

### Updates and bug reports

Agent Buddy looks for a new version once a day, in this repository's [releases](https://github.com/HomoY/agent_buddy/releases) (no account needed: GitHub's API, nothing about you sent). When there's one, a notification says so, once, and the panel shows it at the top: **What's new** (the release's notes), **Install and Relaunch**, or **Later**. Installing downloads the release's disk image (or zip), checks its SHA-256 against the `.sha256` file published with it, checks that the app inside is signed by the same developer team as the copy you have (and is the version announced), puts it in place of yours, and opens it; if anything doesn't check, it isn't installed, and the panel says why, with a way to the release's page. Untick **Check for updates once a day** (first in Settings › General › Updates) to stay on the version you have: nothing is looked for or installed, and a version already offered isn't any more. With **Install them by themselves** (just under it, on unless you turn it off), it installs while nothing's at work: no agent working, no session open in Agent Buddy, no agent window open, and you away for 10 minutes. **Check Now** looks at once. Copies of 1.0.0 have no updater: install 1.1 by hand once.

**Report a Bug** (at the foot of the panel, and in Settings) opens a new issue here on GitHub, filled in with Agent Buddy's and macOS's versions, your Mac's model, and which agents you track (not your servers' names, nor anything you've asked them), for you to read over, add to and send; nothing is sent until you do. If Agent Buddy quit unexpectedly since it last ran, the panel offers **Report It**: the issue then has what went wrong, from macOS's crash report (the exception and the top of the thread that crashed), with your user name and home folder taken out.

### Publishing a release

```bash
scripts/release.sh 1.1.0             # sets the version (and the build number) in Support/Info.plist, then build/AgentBuddy-1.1.0.dmg and its .sha256
scripts/release.sh 1.1.0 --publish   # then publishes both as GitHub release v1.1.0 (gh), with build/notes-1.1.0.md as its notes if you wrote one
```

Build releases on the Mac that holds your **Developer ID Application** certificate, which `scripts/build-app.sh` signs with when it finds one: copies check that a new version is signed by the same team before installing it. The repository they look in is `AgentBuddyUpdateRepo` in `Support/Info.plist`.

**Signing and notarizing.** Two things are set up once, and only a paid Apple Developer account has them:

1. **The certificate.** In Xcode › Settings › Accounts, add the Apple ID of the developer account, select it, click **Manage Certificates**, then **+** › **Developer ID Application**. `security find-identity -v -p codesigning` then lists it, with your Team ID in brackets.
2. **The credentials for Apple's notary service**, saved in your keychain under the name the scripts look for:

   ```bash
   xcrun notarytool store-credentials "Agent Buddy" \
     --apple-id <that Apple ID> --team-id <that Team ID> \
     --password <an app-specific password, made at appleid.apple.com>
   ```

`scripts/build-app.sh` then signs the app with that certificate, under the hardened runtime Apple asks for, with the two entitlements in `Support/AgentBuddy.entitlements` (Apple Events, for Jump; the microphone, for speaking a prompt). `scripts/make-dmg.sh` sends the app and the image to Apple in turn, and staples Apple's answer into both, so they open even on a Mac that's offline. Without the certificate it all still builds — just unsigned by a Developer ID, and so not notarized.

Switching from an Apple Development certificate to a Developer ID one changes the signature macOS knows Agent Buddy by, so the permissions it was given no longer hold — see **Permissions after a change of certificate** above, which is what the people updating will meet too.

**It used to be called HeadShow.** On its first launch, Agent Buddy takes over what HeadShow kept: its settings, finished jobs, agent windows, token count caches and log. Installing quits and removes `HeadShow.app`, so reminders don't come twice. macOS treats Agent Buddy as a new app, so it asks again about notifications. If HeadShow was set to launch at login, tick **Launch at login** again in Agent Buddy.

## How it works

Nothing leaves your Mac except the usage requests each vendor's own tools already make, and the codex-reset.com forecast (while OpenAI is tracked). Opening a server job's history runs one short script over SSH that sends back that session's prompts (cut short) and answers. Sending a prompt from a window runs the agent's own command, on the server over SSH for a server's session.

- **Claude:** starts `claude -p` in stream-json mode with hooks and MCP servers disabled and no session saved, asks `get_usage`, then stops it. No message is sent to a model. Your Claude Code sign-in is used as is.
- **ChatGPT (Codex):** starts `codex app-server` (your installed Codex CLI, or the one inside ChatGPT.app), asks for rate limits, then stops it. If that fails, it uses the latest rate-limit snapshot in `~/.codex/sessions`.
- **Copilot:** gets your token from `gh auth token` (or gh's keychain item or `hosts.yml`) and sends it only to `api.github.com`. The token is never stored.
- **Answers:** drawn by WebKit from files bundled with the app (KaTeX 0.19.1, marked 18.1.1 and highlight.js 11.12.0, with their licences, in `Companion/AgentBuddyRemoteKit/Sources/AgentBuddyMarkdown/Web`). Nothing is fetched to show them, and an answer's own HTML is shown as text, never run.
- **Everyone's Codex resets:** `GET https://codex-reset.com/api/forecast`, naming Agent Buddy in its User-Agent and sending nothing about you, at most every 10 minutes.
- **Finished jobs:** watches the agents' session logs with FSEvents and reads only the new lines:
  - Claude Code: `~/.claude/projects/<project>/<session>.jsonl` (assistant `stop_reason: end_turn`, or the stop-hook summary)
  - Codex: `~/.codex/sessions/**/rollout-*.jsonl` (`task_complete`)
  - Copilot: `~/.copilot/session-state/<session>/events.jsonl` (the `agentStop` record), written by the Copilot CLI and by VS Code's Copilot agent host
- **The other agents:** a session is read whole when its log changes (a second and a half after it settles), and its turns compared with the last read: a turn that has just ended reminds (not one you stopped), one under way counts as working.
  - DeepSeek Harness: `~/.dsh/sessions/--<folder>--/<session>/session.vN.jsonl.zstd` (`$DSH_HOME` moves it): events, a turn closed by `turn/end`. Harness compresses its logs with Zstandard, which macOS can't read itself: Agent Buddy undoes it with Node, which Harness runs on (22.15 or later).
  - Gemini CLI: `~/.gemini/tmp/<project>/chats/session-*.json` (and `.jsonl` in newer versions, with their patches and rewinds); a turn ends with a reply that calls no more tools. The project's folder comes from `~/.gemini/projects.json`.
  - OpenCode: its database, `~/.local/share/opencode/opencode.db` (read, never written): a turn ends with a reply that stopped rather than called tools.
  - Qwen Code: `~/.qwen/projects/<project>/chats/<session>.jsonl`, a turn closed by its `turn_result` record.
  - Cursor's agent CLI: `~/.cursor/chats/<workspace>/<chat>/store.db`. Its layout is unpublished, so it's read as best it can be: its messages and its name. It keeps no times or tokens per message, so a chat's last change dates its last answer, and its tokens don't count.

Limits refresh every 5 minutes (adjustable), when you open the popover, and a few seconds after a job finishes. Agent Buddy changes no agent's settings and installs no hooks.

## Settings

Open Agent Buddy's window (double-click the floating panel, or ⧉ at the top of the popover) and choose **Settings**. It has four tabs, each in boxes:

- **General:** **Limits** (how often they refresh, first); **Agents to track**; **Selections** (what you select elsewhere showing in agent windows; and VS Code's, through Agent Buddy's extension); **Agent windows** (connecting to the session when its window opens); **Keep agents working** (the Mac awake while agents work; once set up, with the lid closed too and the jobs under your name on the lock screen); **Startup** (Launch at login)
- **Reminders:** **Notify me when** (**All reminders** turns every one on, or all of them off; **An agent finishes a job** has each of the eight agents), and **How reminders come**: macOS notification, on-screen card or both, with the agent's last words and a sound, and a test
- **Appearance:** Agent Buddy's look follows Typeless's (as Prompt Board's does): a warm off-white page, white cards with hairline edges, black pill buttons and one blue accent. **Light and dark** (System, Light or Dark, for all of Agent Buddy's windows and panels); **Transparency** (how see-through the floating panel and the agent windows are, down to 40%, so a pinned agent window shows your editor behind it); what the **menu bar** shows (the app icon, the usage numbers, or nothing) and the **floating panel**, where an agent at work has … after its name; **agent cartoons** in the floating panel, standing still while an agent is idle and running on little feet while it works; agent windows as **frosted glass**, and opened as **tabs** of one window; the text size and typeface for **agent windows** and for the rest of Agent Buddy (**General display**)
- **Servers:** the servers whose agents Agent Buddy watches over SSH

## Checks

XCTest isn't part of the Command Line Tools, so the checks are a small program:

```bash
swift run AgentBuddyChecks                  # parsers, trackers and a real FSEvents watcher test
swift run AgentBuddyChecks --live           # read your real Claude, ChatGPT and Copilot limits
swift run AgentBuddyChecks --stats          # count your real token usage for today, 7 and 30 days
swift run AgentBuddyChecks --remote HOST    # count a server's token usage over ssh
swift run AgentBuddyChecks --parity         # check the server counter against the Mac's on this Mac's logs
swift run AgentBuddyChecks --slim-parity FILE...   # check that slimmed lines find the same finished jobs
swift run AgentBuddyChecks --replay <file>  # run a real session log through its tracker
swift run AgentBuddyChecks --history <file> # print a session log's prompt tree, with each prompt's tokens
swift run -c release AgentBuddyChecks --time-history <file>      # how long reading a Claude Code log takes, step by step
swift run -c release AgentBuddyChecks --reading-parity <file>... # grow copies of logs in pieces; reading on must match reading whole
swift run AgentBuddyChecks --job-parity <file>...   # check each job's tokens against the totals
swift run AgentBuddyChecks --codex-resets  # ask codex-reset.com once for everyone's Codex resets
swift run AgentBuddyChecks --zed-selection # what Zed's database says is selected now (where, not the text)
```

Two more flags help with troubleshooting:

```bash
"/Applications/Agent Buddy.app/Contents/MacOS/AgentBuddy" --notification-status   # allowed or denied?
.build/debug/AgentBuddy --snapshot /tmp/agentbuddy                            # render the UI to PNGs
.build/debug/AgentBuddy --tour docs/tour                                      # redraw the tour's GIFs, from sample data only
.build/debug/AgentBuddy --selftest-panel                                      # drag, drop and click a real floating panel
.build/debug/AgentBuddy --selftest-popover                                    # its popover stays where it opens, through every page (unseen)
.build/debug/AgentBuddy --selftest-projects [--picture FOLDER]                 # the Projects window, from samples (nothing of yours read)
.build/debug/AgentBuddy --selftest-hub [--picture FOLDER]                      # Agent Buddy's window, each page from samples (nothing of yours read)
.build/debug/AgentBuddyChecks --projects                                       # how many sessions and projects on this Mac, and how fast they're read (no names)
.build/debug/AgentBuddyChecks --backup-scan                                    # what a backup of this Mac would hold, counted (nothing read or written)
.build/debug/AgentBuddy --selftest-update "build/Agent Buddy.app" [--picture PNG]  # install updates from a stand-in for GitHub into a scratch copy (yours isn't touched)
swift run AgentBuddyChecks --watch 60                                         # print what the watcher sees for a minute
.build/debug/AgentBuddy --where <session log> [--on SERVER]                   # where a session runs, what Jump would do and what a send would run
.build/debug/AgentBuddy --selftest-history <session log>                      # open its history window off screen and check it
.build/release/AgentBuddy --probe-window [--app] [SECONDS] <session log>...  # an agent window per log (on copies): CPU each second, memory and GPU, sitting, waiting, streaming, mostly out of sight
.build/debug/AgentBuddy --selftest-markdown [PNG]                             # draw a sample answer (formulas, code, a table) and check it
.build/debug/AgentBuddy --working                                           # the agents working now, and what keeping awake would hold
.build/debug/AgentBuddy --time-tokens                                       # how long Token Usage's sums take on this Mac's logs
.build/debug/AgentBuddy --selftest-awake                                    # hold and release "keep awake", checked in macOS's power assertions
```

If a finished job doesn't show up, look in `~/Library/Logs/AgentBuddy/agentbuddy.log`. It records each session the watcher opens, each finished turn and whether it reminded. To log every file read as well, turn on the debug setting and restart Agent Buddy:

```bash
defaults write io.github.homoy.agentbuddy debugWatcher -bool YES   # and -bool NO to turn it off
```

## Project layout

```
Sources/AgentBuddyCore/        quota readers, session trackers, FSEvents watcher (no UI)
Sources/AgentBuddy/            the menu bar app (AppKit + SwiftUI)
Sources/AgentBuddyChecks/      self-checks
Support/                       Info.plist and the app icon
Companion/AgentBuddyRemoteKit/ Swift package: the answer renderer (Markdown, formulas and code boxes)
Extensions/vscode-selection/   Agent Buddy's VS Code extension: what you select there
scripts/                       build-app.sh, make-dmg.sh, make-icon.swift, make-vscode-extension.sh
```

## License

Copyright 2026 Haomu Yuan. Licensed under the [Apache License, Version 2.0](LICENSE).

The answer renderer bundles KaTeX and marked (MIT) and highlight.js (BSD-3-Clause), each under its own licence, in `Companion/AgentBuddyRemoteKit/Sources/AgentBuddyMarkdown/Web`.
