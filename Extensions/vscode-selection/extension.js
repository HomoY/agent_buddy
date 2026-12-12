"use strict";
// Agent Buddy Selection: tells Agent Buddy, on this Mac, what you select in
// VS Code (or Cursor, Windsurf, VSCodium), so it can go with a prompt you send
// from one of its agent windows. It runs on the Mac even in a window on a
// server, and writes only while Agent Buddy has an agent window open (Agent
// Buddy says so with a file of its own, "watching"): a file per window, only
// yours to read, which Agent Buddy clears when its last agent window closes.
// Nothing leaves the Mac.
const vscode = require("vscode");
const fs = require("fs");
const os = require("os");
const path = require("path");

const folder = path.join(os.homedir(), "Library", "Application Support", "AgentBuddy", "selections");
const marker = path.join(folder, "watching");
// As much of a selection as goes with a prompt.
const most = 20000;

function activate(context) {
  const mine = path.join(folder, "selection-" + String(vscode.env.sessionId).replace(/[^A-Za-z0-9-]/g, "_") + ".json");
  // When this window last came to the front: of several, Agent Buddy takes the latest's.
  let focusedAt = vscode.window.state.focused ? Date.now() : 0;
  let timer;
  let watcher;

  function watching() {
    try {
      return fs.statSync(marker).isFile();
    } catch (error) {
      return false;
    }
  }

  function write() {
    timer = undefined;
    if (!watching()) return;
    try {
      fs.mkdirSync(folder, { recursive: true, mode: 0o700 });
      const temporary = mine + ".tmp";
      fs.writeFileSync(temporary, JSON.stringify(describe(vscode.window.activeTextEditor, focusedAt)), { mode: 0o600 });
      fs.renameSync(temporary, mine);
    } catch (error) {
      // Agent Buddy's folder isn't writable: nothing to tell it.
    }
  }

  // Selecting by dragging changes it many times a second: written once it rests.
  function soon() {
    clearTimeout(timer);
    timer = setTimeout(write, 120);
  }

  context.subscriptions.push(
    vscode.window.onDidChangeTextEditorSelection((event) => {
      if (event.textEditor === vscode.window.activeTextEditor) soon();
    }),
    vscode.window.onDidChangeActiveTextEditor(() => soon()),
    // A webview or a PDF viewer coming to the front: Agent Buddy reads its selection itself.
    ...(vscode.window.tabGroups ? [vscode.window.tabGroups.onDidChangeTabs(() => soon()), vscode.window.tabGroups.onDidChangeTabGroups(() => soon())] : []),
    vscode.workspace.onDidChangeConfiguration((event) => {
      if (event.affectsConfiguration("editor.accessibilitySupport")) soon();
    }),
    vscode.window.onDidChangeWindowState((state) => {
      if (state.focused) {
        focusedAt = Date.now();
        soon();
      }
    }),
    {
      dispose() {
        clearTimeout(timer);
        if (watcher) watcher.close();
        try {
          fs.unlinkSync(mine);
        } catch (error) {}
      },
    },
  );
  // An agent window opened (Agent Buddy began watching): what's selected now.
  try {
    fs.mkdirSync(folder, { recursive: true, mode: 0o700 });
    watcher = fs.watch(folder, (event, name) => {
      if (name === "watching") soon();
    });
  } catch (error) {}
  soon();
}

/// What's selected in `editor`, as Agent Buddy reads it.
function describe(editor, focusedAt) {
  const shared = {
    version: 1,
    app: vscode.env.appName,
    appRoot: vscode.env.appRoot,
    window: vscode.env.sessionId,
    workspace: vscode.workspace.name || null,
    focusedAt: focusedAt,
    text: "",
    // "off": Agent Buddy may switch VS Code's accessibility on (for a webview's
    // selection) without it going into screen reader mode.
    accessibilitySupport: vscode.workspace.getConfiguration("editor").get("accessibilitySupport") || null,
  };
  if (!editor) {
    const tab = front();
    if (tab) shared.tab = tab;
    return shared;
  }
  if (editor.selection.isEmpty) return shared;
  const selection = editor.selection;
  let text = editor.document.getText(selection);
  if (text.length > most) text = text.slice(0, most) + "\n…";
  const uri = editor.document.uri;
  let file = null;
  let host = null;
  if (uri.scheme === "file") {
    file = uri.fsPath;
  } else if (uri.scheme === "vscode-remote") {
    file = uri.path;
    host = remoteHost(uri.authority);
  }
  const start = selection.start.line + 1;
  let end = selection.end.line + 1;
  // A selection of whole lines ends at the start of the next.
  if (selection.end.character === 0 && end > start) end -= 1;
  return Object.assign(shared, { text: text, file: file, host: host, name: path.posix.basename(uri.path), start: start, end: end });
}

/// The tab in front, when it's a webview (LaTeX Workshop's PDF viewer) or a
/// custom editor (a PDF opened as one) and not a text editor.
function front() {
  const group = vscode.window.tabGroups && vscode.window.tabGroups.activeTabGroup;
  const tab = group && group.activeTab;
  if (!tab || !tab.input) return null;
  const input = tab.input;
  if (typeof vscode.TabInputWebview === "function" && input instanceof vscode.TabInputWebview) {
    return { kind: "webview", viewType: input.viewType, label: tab.label };
  }
  if (typeof vscode.TabInputCustom === "function" && input instanceof vscode.TabInputCustom) {
    const uri = input.uri;
    return {
      kind: "custom", viewType: input.viewType, label: tab.label,
      file: uri.scheme === "file" ? uri.fsPath : uri.path,
      host: uri.scheme === "vscode-remote" ? remoteHost(uri.authority) : null,
    };
  }
  return null;
}

/// "ssh-remote+gpu" is gpu; Remote - SSH writes a host with odd characters as
/// hex of {"hostName": …, "user": …}. Other remotes (containers, WSL) as they are.
function remoteHost(authority) {
  const plus = authority.indexOf("+");
  if (plus < 0) return authority;
  const kind = authority.slice(0, plus);
  const rest = authority.slice(plus + 1);
  if (kind === "ssh-remote" && /^([0-9a-f]{2})+$/i.test(rest)) {
    try {
      const said = JSON.parse(Buffer.from(rest, "hex").toString("utf8"));
      if (said && said.hostName) return (said.user ? said.user + "@" : "") + said.hostName;
    } catch (error) {}
  }
  return rest;
}

function deactivate() {}

module.exports = { activate, deactivate, describe, remoteHost };
