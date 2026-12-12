"use strict";
// Checks the extension with a stand-in for VS Code's API, in a scratch home:
//   node Extensions/vscode-selection/check.js
// (AgentBuddyChecks runs it when node is there.) Prints "ok"/"FAIL" lines; exits with the failures.
const Module = require("module");
const fs = require("fs");
const os = require("os");
const path = require("path");

const home = fs.mkdtempSync(path.join(os.tmpdir(), "ab-extension-"));
process.env.HOME = home;
const folder = path.join(home, "Library", "Application Support", "AgentBuddy", "selections");

const heard = { selection: [], editor: [], window: [], tabs: [], config: [] };
const on = (list) => (listener) => {
  list.push(listener);
  return { dispose() {} };
};
class TabInputWebview {
  constructor(viewType) {
    this.viewType = viewType;
  }
}
class TabInputCustom {
  constructor(uri, viewType) {
    this.uri = uri;
    this.viewType = viewType;
  }
}
const settings = { accessibilitySupport: "off" };
const vscode = {
  TabInputWebview,
  TabInputCustom,
  env: { appName: "Visual Studio Code", appRoot: "/Applications/Visual Studio Code.app/Contents/Resources/app", sessionId: "window/1" },
  workspace: {
    name: "score",
    getConfiguration: () => ({ get: (name) => settings[name] }),
    onDidChangeConfiguration: on(heard.config),
  },
  window: {
    state: { focused: true },
    activeTextEditor: undefined,
    onDidChangeTextEditorSelection: on(heard.selection),
    onDidChangeActiveTextEditor: on(heard.editor),
    onDidChangeWindowState: on(heard.window),
    tabGroups: { activeTabGroup: { activeTab: undefined }, onDidChangeTabs: on(heard.tabs), onDidChangeTabGroups: on(heard.tabs) },
  },
};
const load = Module._load;
Module._load = function (request, ...rest) {
  return request === "vscode" ? vscode : load.call(this, request, ...rest);
};
const extension = require("./extension.js");

let failures = 0;
function check(ok, what) {
  console.log((ok ? "  ok    " : "  FAIL  ") + what);
  if (!ok) failures++;
}
const pause = (ms) => new Promise((done) => setTimeout(done, ms));
const mine = path.join(folder, "selection-window_1.json");
const read = () => (fs.existsSync(mine) ? JSON.parse(fs.readFileSync(mine, "utf8")) : null);

function editor(text, start, end, uri) {
  return {
    selection: { isEmpty: text === "", start, end },
    document: { getText: () => text, uri },
  };
}

(async () => {
  console.log("The Agent Buddy Selection extension (with a stand-in for VS Code)");
  const subscriptions = [];
  extension.activate({ subscriptions });
  await pause(300);
  check(!fs.existsSync(mine), "nothing written while Agent Buddy isn't watching");

  fs.writeFileSync(path.join(folder, "watching"), "");
  await pause(500);
  const first = read();
  check(first !== null && first.text === "" && first.app === "Visual Studio Code" && first.focusedAt > 0,
        "Agent Buddy starts watching: the window says what's selected now (nothing)");
  check(first !== null && (fs.statSync(mine).mode & 0o777) === 0o600, "a file only you can read");

  vscode.window.activeTextEditor = editor("\\begin{lemma}\nThe generator is closable.\n", { line: 39, character: 0 }, { line: 41, character: 0 },
    { scheme: "vscode-remote", authority: "ssh-remote+100.0.0.7", path: "/home/me/score/sm/05_cat.tex", fsPath: "/home/me/score/sm/05_cat.tex" });
  heard.selection.forEach((listener) => listener({ textEditor: vscode.window.activeTextEditor }));
  await pause(300);
  const remote = read();
  check(remote && remote.text.startsWith("\\begin{lemma}") && remote.file === "/home/me/score/sm/05_cat.tex" && remote.host === "100.0.0.7",
        "a selection in a window on a server: its text, file and server");
  check(remote && remote.start === 40 && remote.end === 41, "lines 40–41: whole lines end where the next begins");

  const hex = Buffer.from(JSON.stringify({ hostName: "gpu.example.org", user: "me" })).toString("hex");
  check(extension.remoteHost("ssh-remote+" + hex) === "me@gpu.example.org" && extension.remoteHost("ssh-remote+gpu") === "gpu"
        && extension.remoteHost("dev-container+abc") === "abc", "a server named as Remote - SSH writes it, plain or as hex");

  vscode.window.activeTextEditor = editor("x".repeat(25000), { line: 0, character: 0 }, { line: 0, character: 25000 },
    { scheme: "file", authority: "", path: "/Users/me/a.txt", fsPath: "/Users/me/a.txt" });
  heard.selection.forEach((listener) => listener({ textEditor: vscode.window.activeTextEditor }));
  await pause(300);
  const local = read();
  check(local && local.file === "/Users/me/a.txt" && local.host === null && local.text.length === 20002, "a file on this Mac; a long selection cut at 20,000 characters");

  vscode.window.activeTextEditor = editor("", { line: 3, character: 2 }, { line: 3, character: 2 }, { scheme: "file", path: "/Users/me/a.txt", fsPath: "/Users/me/a.txt" });
  heard.selection.forEach((listener) => listener({ textEditor: vscode.window.activeTextEditor }));
  await pause(300);
  check(read() && read().text === "", "unselected: nothing to show");

  // LaTeX Workshop's PDF viewer in front: no text editor, a webview; Agent Buddy reads its selection.
  vscode.window.activeTextEditor = undefined;
  vscode.window.tabGroups.activeTabGroup.activeTab = { label: "View: 05_cat.pdf", input: new TabInputWebview("mainThreadWebview-latex-workshop-pdf") };
  heard.tabs.forEach((listener) => listener({}));
  await pause(300);
  const viewer = read();
  check(viewer && viewer.text === "" && viewer.tab && viewer.tab.kind === "webview" && viewer.tab.label === "View: 05_cat.pdf"
        && viewer.accessibilitySupport === "off", "a PDF viewer in front: the tab named, and VS Code's screen reader setting");
  vscode.window.tabGroups.activeTabGroup.activeTab = {
    label: "05_cat.pdf",
    input: new TabInputCustom({ scheme: "vscode-remote", authority: "ssh-remote+gpu", path: "/home/me/score/05_cat.pdf", fsPath: "/home/me/score/05_cat.pdf" }, "latex-workshop.pdf"),
  };
  heard.tabs.forEach((listener) => listener({}));
  await pause(300);
  const custom = read();
  check(custom && custom.tab && custom.tab.kind === "custom" && custom.tab.file === "/home/me/score/05_cat.pdf" && custom.tab.host === "gpu",
        "a PDF opened in a custom editor, on a server: its file and server");
  settings.accessibilitySupport = "auto";
  heard.config.forEach((listener) => listener({ affectsConfiguration: (name) => name === "editor.accessibilitySupport" }));
  await pause(300);
  check(read() && read().accessibilitySupport === "auto", "the setting changed: said again");
  vscode.window.tabGroups.activeTabGroup.activeTab = undefined;

  const before = read().focusedAt;
  await pause(20);
  heard.window.forEach((listener) => listener({ focused: true }));
  await pause(300);
  check(read().focusedAt > before, "the window to the front again: the latest of several");

  subscriptions.forEach((each) => each.dispose());
  check(!fs.existsSync(mine), "its window closed: its file goes");
  fs.rmSync(home, { recursive: true, force: true });
  console.log(failures === 0 ? "Extension checks passed." : failures + " extension checks failed.");
  process.exit(failures);
})();
