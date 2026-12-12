import Foundation

/// A file an agent's answer names, and where in it, from a link's target or a
/// path in code as agents write them: Claude Code's "Sources/App.swift#L42"
/// (or "#L42-L50", "#L42C7"), relative to the session's folder; Codex's
/// "/Users/me/app/App.swift:42" (or ":42:7"); "file:///…"; "%20" for a space.
public struct FileMention: Equatable, Sendable {
    public var path: String
    public var line: Int?
    public var column: Int?

    public init(path: String, line: Int? = nil, column: Int? = nil) {
        self.path = path
        self.line = line
        self.column = column
    }

    /// Nil for what isn't a file's: a web address, an empty path.
    public static func parse(_ target: String) -> FileMention? {
        var text = target.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("<"), text.hasSuffix(">") {
            text = String(text.dropFirst().dropLast())
        }
        if text.lowercased().hasPrefix("file://") {
            text = String(text.dropFirst("file://".count))
            if text.lowercased().hasPrefix("localhost/") {
                text = String(text.dropFirst("localhost".count))
            }
        } else if text.range(of: "^[A-Za-z][A-Za-z0-9+.-]*://", options: .regularExpression) != nil
                    || text.range(of: "^(mailto|tel|data|javascript):", options: [.regularExpression, .caseInsensitive]) != nil {
            return nil
        }
        var line: Int?
        var column: Int?
        if let hash = text.lastIndex(of: "#") {
            let fragment = String(text[text.index(after: hash)...])
            if let numbers = numbers(in: fragment, "^L(\\d+)(?:C(\\d+))?(?:-L?\\d+(?:C\\d+)?)?$") {
                (line, column) = numbers
            }
            text = String(text[..<hash])
        }
        text = text.removingPercentEncoding ?? text
        if line == nil, let range = text.range(of: ":\\d+(?::\\d+)?(?:-\\d+(?::\\d+)?)?$", options: .regularExpression) {
            (line, column) = numbers(in: String(text[range]), "^:(\\d+)(?::(\\d+))?") ?? (nil, nil)
            text = String(text[..<range.lowerBound])
        }
        while text.hasPrefix("./") {
            text = String(text.dropFirst(2))
        }
        guard !text.isEmpty else { return nil }
        return FileMention(path: text, line: line.flatMap { $0 > 0 ? $0 : nil }, column: column.flatMap { $0 > 0 ? $0 : nil })
    }

    private static func numbers(in text: String, _ pattern: String) -> (Int?, Int?)? {
        guard let expression = try? NSRegularExpression(pattern: pattern),
              let match = expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
        else { return nil }
        func group(_ index: Int) -> Int? {
            Range(match.range(at: index), in: text).flatMap { Int(text[$0]) }
        }
        return (group(1), group(2))
    }

    public var isAbsolute: Bool {
        path.hasPrefix("/")
    }

    /// The whole path: a relative one from `folder` (the session's), "~/" from
    /// `home`; "." and ".." taken out. As it was when neither is known.
    public func resolved(in folder: String?, home: String?) -> FileMention {
        var copy = self
        if path == "~" || path.hasPrefix("~/") {
            guard let home else { return self }
            copy.path = Self.tidy(home + path.dropFirst())
        } else if isAbsolute {
            copy.path = Self.tidy(path)
        } else if let folder {
            copy.path = Self.tidy(folder + "/" + path)
        }
        return copy
    }

    /// "path:42:7", as editors' command-line tools take a place in a file.
    public var withPosition: String {
        guard let line else { return path }
        return "\(path):\(line)" + (column.map { ":\($0)" } ?? "")
    }

    /// A server's home, as far as a folder on it tells: "/home/me" from "/home/me/app".
    public static func home(around folder: String?) -> String? {
        guard let folder else { return nil }
        let parts = folder.split(separator: "/")
        if parts.first == "root" {
            return "/root"
        }
        guard parts.count >= 2, parts[0] == "home" || parts[0] == "Users" else { return nil }
        return "/\(parts[0])/\(parts[1])"
    }

    /// "/a/./b/../c" as "/a/c", without asking the disk (the file may be on a server).
    static func tidy(_ path: String) -> String {
        var parts: [Substring] = []
        for part in path.split(separator: "/") {
            if part == "." {
                continue
            }
            if part == ".." {
                if !parts.isEmpty {
                    parts.removeLast()
                }
                continue
            }
            parts.append(part)
        }
        return "/" + parts.joined(separator: "/")
    }
}
