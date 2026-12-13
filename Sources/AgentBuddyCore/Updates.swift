import CryptoKit
import Foundation

/// A version of Agent Buddy as its GitHub releases have it: v1.2.0, its notes,
/// and the file to install it from (a zip or a disk image).
public struct AppRelease: Equatable, Sendable {
    /// "1.2.0", without the tag's v.
    public var version: String
    public var title: String
    /// What's new, as the release's notes say it (Markdown).
    public var notes: String
    /// The release's page.
    public var page: URL
    /// The file to install from, its name, and its size in bytes.
    public var asset: URL
    public var assetName: String
    public var size: Int
    /// "<file>.sha256" beside it, if the release has one: its SHA-256 is checked before installing.
    public var checksum: URL?
    public var published: Date?

    public init(version: String, title: String, notes: String, page: URL, asset: URL, assetName: String, size: Int,
                checksum: URL? = nil, published: Date? = nil) {
        self.version = version
        self.title = title
        self.notes = notes
        self.page = page
        self.asset = asset
        self.assetName = assetName
        self.size = size
        self.checksum = checksum
        self.published = published
    }
}

public enum Updates {
    /// GitHub's API, or a stand-in's (the self-test's).
    public static let api = URL(string: "https://api.github.com")!

    /// The latest release (not a draft nor a pre-release) of `repo`
    /// ("HomoY/agent_buddy"), from GitHub's API: no account needed, as the repo's public.
    /// - Parameter edition: the edition this copy is (nil: the plain one): only its files are installed.
    public static func latest(repo: String, api: URL = api, session: URLSession = .shared, edition: String? = nil) async -> Result<AppRelease, ReadError> {
        guard repo.split(separator: "/").count == 2, repo.allSatisfy({ $0.isLetter || $0.isNumber || "-_./".contains($0) }) else {
            return .failure(ReadError("There's no repository to look for updates in."))
        }
        // Asked afresh each time: a cached answer would hide a release just published.
        var request = URLRequest(url: api.appendingPathComponent("repos/\(repo)/releases/latest"), cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("AgentBuddy", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 20
        do {
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 404 {
                return .failure(ReadError("No releases are published yet."))
            }
            guard (200..<300).contains(status) else {
                return .failure(ReadError(status == 403 ? "GitHub is limiting how often it's asked: try again in an hour." : "GitHub answered \(status)."))
            }
            return release(from: data, edition: edition)
        } catch {
            return .failure(ReadError("Couldn't reach GitHub: \(error.localizedDescription)"))
        }
    }

    /// A release from GitHub's JSON: its version from its tag, its notes, and the
    /// file to install from (a zip before a disk image), of this copy's edition.
    public static func release(from data: Data, edition: String? = nil) -> Result<AppRelease, ReadError> {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = root["tag_name"] as? String,
              let page = (root["html_url"] as? String).flatMap(URL.init(string:))
        else { return .failure(ReadError("GitHub gave an answer Agent Buddy doesn't understand.")) }
        let assets = (root["assets"] as? [[String: Any]] ?? []).compactMap { asset -> (name: String, url: URL, size: Int)? in
            guard let name = asset["name"] as? String, let url = (asset["browser_download_url"] as? String).flatMap(URL.init(string:)) else { return nil }
            return (name, url, asset["size"] as? Int ?? 0)
        }
        guard let chosen = pick(assets.map(\.name), edition: edition), let file = assets.first(where: { $0.name == chosen }) else {
            return .failure(ReadError(edition.map { "The latest release (\(tag)) has no Agent Buddy \($0) to install." }
                ?? "The latest release (\(tag)) has no app to install."))
        }
        let checksum = assets.first { $0.name == chosen + ".sha256" }?.url
        let published = (root["published_at"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) }
        return .success(AppRelease(
            version: version(of: tag), title: (root["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? tag,
            notes: root["body"] as? String ?? "", page: page, asset: file.url, assetName: file.name, size: file.size,
            checksum: checksum, published: published))
    }

    /// "v1.2.0" → "1.2.0".
    public static func version(of tag: String) -> String {
        let trimmed = tag.trimmingCharacters(in: .whitespaces)
        return trimmed.hasPrefix("v") || trimmed.hasPrefix("V") ? String(trimmed.dropFirst()) : trimmed
    }

    /// The file to install from: Agent Buddy's zip, else its disk image (any other's
    /// last). Of this copy's edition: the plain one's "AgentBuddy-1.2.0.zip", an
    /// edition's "AgentBuddy-<Edition>-1.2.0.zip"; another edition's never.
    public static func pick(_ names: [String], edition: String? = nil) -> String? {
        let apps = names.filter { $0.lowercased().hasSuffix(".zip") || $0.lowercased().hasSuffix(".dmg") }.filter { name in
            let lower = name.lowercased()
            guard lower.hasPrefix("agentbuddy-") else { return edition == nil }
            // "AgentBuddy-[Edition-]<version>.zip|dmg" and nothing more: not "AgentBuddy-1.2.0-dSYMs.zip".
            var rest = Substring(lower.dropFirst("agentbuddy-".count).dropLast(4))
            var named: String?
            if rest.first?.isNumber != true, let dash = rest.firstIndex(of: "-") {
                named = String(rest[..<dash])
                rest = rest[rest.index(after: dash)...]
            }
            let version = rest.split(separator: ".", omittingEmptySubsequences: false)
            guard !version.isEmpty, version.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }) else { return false }
            return named == edition?.lowercased()
        }
        func rank(_ name: String) -> Int {
            let lower = name.lowercased()
            let ours = lower.contains("agentbuddy") || lower.contains("agent buddy") || lower.contains("agent-buddy") || lower.contains("agent_buddy")
            return (ours ? 0 : 2) + (lower.hasSuffix(".zip") ? 0 : 1)
        }
        return apps.min { rank($0) < rank($1) }
    }

    /// Whether `version` comes after `current`: "1.10.0" after "1.9.2", "1.2" the same as "1.2.0".
    public static func isNewer(_ version: String, than current: String) -> Bool {
        func parts(_ text: String) -> [Int] {
            let core = text.split(separator: "-").first.map(String.init) ?? text
            return core.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        }
        let a = parts(version), b = parts(current)
        for index in 0..<max(a.count, b.count) {
            let x = index < a.count ? a[index] : 0
            let y = index < b.count ? b[index] : 0
            if x != y {
                return x > y
            }
        }
        return false
    }

    /// A file downloaded afresh (never from a cache), or nil. Blocking.
    public static func download(_ url: URL, timeout: TimeInterval = 300) -> Data? {
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.setValue("AgentBuddy", forHTTPHeaderField: "User-Agent")
        final class Box: @unchecked Sendable { var data: Data? }
        let box = Box()
        let done = DispatchSemaphore(value: 0)
        session.dataTask(with: request) { data, response, _ in
            if let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status) {
                box.data = data
            }
            done.signal()
        }.resume()
        done.wait()
        return box.data
    }

    /// A file's SHA-256, in hex.
    public static func sha256(of file: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try? handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// The SHA-256 a ".sha256" file gives ("<hex>  <name>", as shasum writes it).
    public static func checksum(in text: String) -> String? {
        let first = text.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" }).first.map(String.init)?.lowercased()
        guard let first, first.count == 64, first.allSatisfy({ $0.isHexDigit }) else { return nil }
        return first
    }
}

// MARK: - Bug reports

/// What happened when Agent Buddy last quit unexpectedly, from macOS's crash
/// report: the exception, and the top of the thread that crashed. Your name and
/// home folder are taken out.
public struct CrashSummary: Equatable, Sendable {
    public var file: String
    public var date: Date
    public var version: String?
    public var exception: String
    public var frames: [String]

    public init(file: String, date: Date, version: String?, exception: String, frames: [String]) {
        self.file = file
        self.date = date
        self.version = version
        self.exception = exception
        self.frames = frames
    }

    /// The latest report of the app's (its process's name) newer than `since`, among `folder`'s.
    public static func latest(
        process: String, since: Date?,
        folder: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/DiagnosticReports")
    ) -> CrashSummary? {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let reports = files.filter { $0.lastPathComponent.hasPrefix(process + "-") && ["ips", "crash"].contains($0.pathExtension) }
            .compactMap { file -> (URL, Date)? in
                guard let date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
                      since.map({ date > $0 }) ?? true
                else { return nil }
                return (file, date)
            }
            .sorted { $0.1 > $1.1 }
        for (file, date) in reports {
            if let text = try? String(contentsOf: file, encoding: .utf8), let summary = parse(text, file: file.lastPathComponent, date: date) {
                return summary
            }
        }
        return nil
    }

    /// An .ips report: a line of JSON (its header), then the report as JSON.
    public static func parse(_ text: String, file: String, date: Date) -> CrashSummary? {
        guard let split = text.firstIndex(of: "\n") else { return nil }
        let header = try? JSONSerialization.jsonObject(with: Data(text[..<split].utf8)) as? [String: Any]
        guard let body = try? JSONSerialization.jsonObject(with: Data(text[text.index(after: split)...].utf8)) as? [String: Any] else { return nil }
        let version = (header?["app_version"] as? String) ?? ((body["bundleInfo"] as? [String: Any])?["CFBundleShortVersionString"] as? String)
        var exception = ""
        if let info = body["exception"] as? [String: Any] {
            exception = [info["type"] as? String, info["signal"] as? String, info["subtype"] as? String].compactMap { $0 }.joined(separator: " · ")
        }
        if let reason = (body["termination"] as? [String: Any])?["indicator"] as? String, !reason.isEmpty {
            exception += (exception.isEmpty ? "" : " · ") + reason
        }
        if let message = (body["asi"] as? [String: Any])?.values.compactMap({ ($0 as? [String])?.first }).first {
            exception += (exception.isEmpty ? "" : " · ") + message
        }
        let images = (body["usedImages"] as? [[String: Any]] ?? []).map { $0["name"] as? String ?? "?" }
        let threads = body["threads"] as? [[String: Any]] ?? []
        let crashed = threads.first { $0["triggered"] as? Bool == true } ?? threads.first
        let frames = (crashed?["frames"] as? [[String: Any]] ?? []).prefix(14).map { frame -> String in
            let image = (frame["imageIndex"] as? Int).flatMap { images.indices.contains($0) ? images[$0] : nil } ?? "?"
            let symbol = frame["symbol"] as? String ?? "0x" + String(frame["imageOffset"] as? Int ?? 0, radix: 16)
            return "\(image)  \(symbol)"
        }
        return CrashSummary(file: file, date: date, version: version, exception: redact(exception.isEmpty ? "Unknown" : exception),
                            frames: frames.map(redact))
    }

    /// Without your home folder's path and your user name.
    public static func redact(_ text: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let user = NSUserName()
        var cleaned = text.replacingOccurrences(of: home, with: "~")
        if user.count > 2 {
            cleaned = cleaned.replacingOccurrences(of: user, with: "<user>")
        }
        return cleaned
    }
}

public enum BugReport {
    /// A new issue on the repo's GitHub, filled in: the template to write in,
    /// the versions, and (if there's one) the crash, for you to read over and
    /// send yourself. Nothing is sent until you do.
    public static func url(repo: String, appVersion: String, build: String, system: String, machine: String,
                           details: [String] = [], crash: CrashSummary? = nil, title: String? = nil) -> URL? {
        var body = """
        **What happened**


        **What you did just before**


        **What you expected**


        ---
        Agent Buddy \(appVersion) (\(build)) · macOS \(system) · \(machine)
        """
        if !details.isEmpty {
            body += "\n" + details.map { "- \($0)" }.joined(separator: "\n")
        }
        if let crash {
            var lines = ["", "**It quit unexpectedly** (\(crash.file))", "", "`\(crash.exception)`", "", "```"]
            lines += crash.frames
            lines.append("```")
            body += "\n" + lines.joined(separator: "\n")
        }
        var parts = URLComponents(string: "https://github.com/\(repo)/issues/new")
        parts?.queryItems = [
            URLQueryItem(name: "title", value: title ?? (crash == nil ? "" : "Agent Buddy quit unexpectedly")),
            URLQueryItem(name: "labels", value: "bug"),
            // GitHub takes about 8,000 characters in a link: the rest is cut.
            URLQueryItem(name: "body", value: String(body.prefix(6000))),
        ]
        return parts?.url
    }
}
