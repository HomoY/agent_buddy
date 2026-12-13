import Foundation

/// A project's instructions and Claude Code's memory of it, on a server you
/// reach over SSH: listed, read, written and forgotten there by a small Python
/// script, as on this Mac. Only the files asked for come back.
public enum RemoteProjectFiles {
    /// A save: done (the file's new time), or not, the file having changed there since it was read.
    public enum Saved: Equatable, Sendable {
        case saved(modified: Double)
        case changed
    }

    /// Its instructions (CLAUDE.md, or .claude/CLAUDE.md where that's the one;
    /// CLAUDE.local.md if there is one; AGENTS.md) and Claude Code's memory of it.
    /// - Parameter claudeLog: one of its Claude Code session logs there, if known:
    ///   its memory is beside it. Else `~/.claude/projects/<name>` there.
    public static func list(host: String, folder: String, claudeLog: String?, transport: [String]? = nil)
        -> Result<(instructions: [Projects.File], memory: [Projects.File]), ReadError> {
        var request: [String: Any] = ["op": "list", "folder": folder, "name": Projects.claudeName(of: folder)]
        if let claudeLog {
            request["claudeDir"] = (claudeLog as NSString).deletingLastPathComponent
        }
        return run(host: host, request, transport: transport).map { answer in
            func files(_ key: String) -> [Projects.File] {
                answer[key].array.map { item in
                    Projects.File(
                        name: item["name"].string ?? "", path: item["path"].string ?? "", exists: item["exists"].bool ?? false,
                        modified: item["modified"].double.map { Date(timeIntervalSince1970: $0) }, lines: item["lines"].int ?? 0, host: host)
                }
            }
            return (files("instructions"), files("memory"))
        }
    }

    /// A file's text and its time there; nil text, not made yet.
    public static func read(host: String, path: String, transport: [String]? = nil) -> Result<(text: String?, modified: Double?), ReadError> {
        run(host: host, ["op": "read", "path": path], transport: transport).map { answer in
            let text = answer["text"].string.flatMap { Data(base64Encoded: $0) }.map { String(decoding: $0, as: UTF8.self) }
            return (text, answer["modified"].double)
        }
    }

    /// Writes it, making its folder if need be, unless it changed there since it
    /// was read (`expected`: its time then; nil, not made then). `force` writes anyway.
    public static func write(host: String, path: String, text: String, expected: Double?, force: Bool = false,
                             transport: [String]? = nil) -> Result<Saved, ReadError> {
        var request: [String: Any] = ["op": "write", "path": path, "text": Data(text.utf8).base64EncodedString(), "force": force]
        if let expected {
            request["expected"] = expected
        }
        return run(host: host, request, transport: transport).map { answer in
            answer["conflict"].bool == true ? .changed : .saved(modified: answer["modified"].double ?? 0)
        }
    }

    /// Moves a memory out of Claude Code's way, into `memory-forgotten` beside its
    /// folder there, to put back by hand; where it went.
    public static func forget(host: String, path: String, transport: [String]? = nil) -> Result<String, ReadError> {
        run(host: host, ["op": "forget", "path": path], transport: transport).map { $0["moved"].string ?? "" }
    }

    /// A folder on the server, as its full path (`~` and `..` worked out), if it's
    /// there; made first if `make`. A new project is added by it.
    public static func folder(host: String, path: String, make: Bool, transport: [String]? = nil) -> Result<String, ReadError> {
        run(host: host, ["op": "folder", "path": path, "make": make], transport: transport).flatMap { answer in
            guard answer["isDir"].bool == true, let full = answer["path"].string else {
                return .failure(ReadError("There's no folder \(path) on \(host)."))
            }
            return .success(full)
        }
    }

    static func run(host: String, _ request: [String: Any], transport: [String]?) -> Result<JSON, ReadError> {
        let transport = transport ?? RemoteTokenSource.ssh(host)
        guard let data = try? JSONSerialization.data(withJSONObject: request), let program = transport.first else {
            return .failure(ReadError("Couldn't prepare the request for \(host)"))
        }
        let source = script.replacingOccurrences(of: "__REQUEST__", with: data.base64EncodedString())
        guard let result = ProcessRunner.run(
            URL(fileURLWithPath: program), Array(transport.dropFirst()), environment: Environment.engineEnvironment(),
            input: Data(source.utf8), timeout: 30)
        else { return .failure(ReadError("\(host) didn't answer within 30 s")) }
        guard result.status == 0 else {
            let detail = String(decoding: result.errorOutput, as: UTF8.self)
                .split(whereSeparator: \.isNewline).last.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
            switch result.status {
            case 255: return .failure(ReadError("Couldn't connect to \(host)\(detail.isEmpty ? "" : ": \(detail)")"))
            case 127: return .failure(ReadError("python3 isn't installed on \(host)"))
            default: return .failure(ReadError("\(host): \(detail.isEmpty ? "it stopped (exit \(result.status))" : detail)"))
            }
        }
        // The last line that's JSON: a server's shell may print a greeting before it.
        let lines = String(decoding: result.output, as: UTF8.self).split(whereSeparator: \.isNewline)
        guard let answer = lines.reversed().lazy.compactMap({ JSON.parse(String($0)) }).first ?? JSON.parse(result.output)
        else { return .failure(ReadError("\(host) answered with nothing readable")) }
        if let problem = answer["error"].string {
            return .failure(ReadError("\(host): \(problem)"))
        }
        return .success(answer)
    }

    static let script = #"""
import base64, json, os, sys, time

req = json.loads(base64.b64decode("__REQUEST__"))

def info(path, name):
    if not os.path.isfile(path):
        return {"name": name, "path": path, "exists": False}
    with open(path, "rb") as f:
        text = f.read().decode("utf-8", "replace")
    return {"name": name, "path": path, "exists": True, "modified": os.stat(path).st_mtime, "lines": len(text.split("\n"))}

def answer(value):
    sys.stdout.write(json.dumps(value))

try:
    op = req["op"]
    if op == "list":
        folder = os.path.expanduser(req["folder"])
        plain, inside = os.path.join(folder, "CLAUDE.md"), os.path.join(folder, ".claude", "CLAUDE.md")
        claude = inside if not os.path.isfile(plain) and os.path.isfile(inside) else plain
        files = [info(claude, ".claude/CLAUDE.md" if claude == inside else "CLAUDE.md")]
        personal = os.path.join(folder, "CLAUDE.local.md")
        if os.path.isfile(personal):
            files.append(info(personal, "CLAUDE.local.md"))
        files.append(info(os.path.join(folder, "AGENTS.md"), "AGENTS.md"))
        base = req.get("claudeDir") or os.path.join(os.path.expanduser("~/.claude/projects"), req["name"])
        memory = os.path.join(os.path.expanduser(base), "memory")
        names = [n for n in (os.listdir(memory) if os.path.isdir(memory) else []) if n.endswith(".md")]
        names.sort(key=lambda n: (0 if n == "MEMORY.md" else 1, n.lower()))
        answer({"instructions": files, "memory": [info(os.path.join(memory, n), n) for n in names]})
    elif op == "read":
        path = os.path.expanduser(req["path"])
        if os.path.isfile(path):
            with open(path, "rb") as f:
                data = f.read()
            answer({"text": base64.b64encode(data).decode(), "modified": os.stat(path).st_mtime})
        else:
            answer({})
    elif op == "write":
        # Through a link (CLAUDE.md -> AGENTS.md): what it points to is written, the link kept.
        path = os.path.realpath(os.path.expanduser(req["path"]))
        expected = req.get("expected")
        now = os.stat(path).st_mtime if os.path.isfile(path) else None
        # Made, removed or changed there since it was read: not over it unseen.
        if not req.get("force") and ((now is None) != (expected is None) or (now is not None and abs(now - expected) > 0.0005)):
            answer({"conflict": True})
        else:
            os.makedirs(os.path.dirname(path), exist_ok=True)
            draft = path + ".agent-buddy-%d" % os.getpid()
            try:
                with open(draft, "wb") as f:
                    f.write(base64.b64decode(req["text"]))
                if now is not None:
                    os.chmod(draft, os.stat(path).st_mode & 0o7777)
                os.replace(draft, path)
            finally:
                if os.path.exists(draft):
                    os.remove(draft)
            answer({"modified": os.stat(path).st_mtime})
    elif op == "folder":
        path = os.path.abspath(os.path.expanduser(req["path"]))
        if req.get("make") and not os.path.exists(path):
            os.makedirs(path)
        answer({"path": path, "isDir": os.path.isdir(path)})
    elif op == "forget":
        path = os.path.expanduser(req["path"])
        folder = os.path.join(os.path.dirname(os.path.dirname(path)), "memory-forgotten")
        os.makedirs(folder, exist_ok=True)
        moved = os.path.join(folder, os.path.basename(path))
        if os.path.exists(moved):
            stem, ext = os.path.splitext(moved)
            moved = "%s-%s%s" % (stem, time.strftime("%Y%m%d-%H%M%S"), ext)
        os.rename(path, moved)
        answer({"moved": moved})
    else:
        answer({"error": "unknown request"})
except Exception as e:
    answer({"error": "%s: %s" % (type(e).__name__, e)})
"""#
}
