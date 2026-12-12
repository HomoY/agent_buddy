import AppKit
import ApplicationServices

/// `AgentBuddy --probe-selection SECONDS FILE`: for working out how an app shows
/// what's selected (a PDF in Safari, Vivaldi or LaTeX Workshop's viewer): every
/// second and a half, what Accessibility shows of the app in front: the focused
/// element and those above it, and any element in its window with a selection.
/// Roles and character counts only, never the text. Chromium apps (Vivaldi, Chrome,
/// VS Code) have their accessibility switched on while it runs, and off after.
@MainActor
enum SelectionProbe {
    static func run(seconds: Double, to path: String) -> Int32 {
        FileManager.default.createFile(atPath: path, contents: nil)
        guard let out = FileHandle(forWritingAtPath: path) else { return 1 }
        let clock = DateFormatter()
        clock.dateFormat = "HH:mm:ss"
        func log(_ line: String) {
            out.write(Data((clock.string(from: Date()) + " " + line + "\n").utf8))
        }
        log("Accessibility: \(AXIsProcessTrusted() ? "allowed" : "NOT allowed")")
        var switched: [pid_t: String] = [:]
        var last = ""
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != getpid() {
                let id = front.bundleIdentifier ?? ""
                let pid = front.processIdentifier
                if chromium(id), switched[pid] == nil {
                    let was = SelectionWatcher.electronAccessibility(pid)
                    if was != true {
                        let done = set(pid, true)
                        switched[pid] = front.localizedName ?? id
                        log("switched \(front.localizedName ?? id)'s accessibility on: \(done ? "done" : "refused") (was \(was.map { "\($0)" } ?? "unknown"))")
                    } else {
                        switched[pid] = ""
                    }
                }
                var lines = describe(pid)
                // What Agent Buddy itself would read there now (a page within the page looked into).
                let started = Date()
                let read = SelectionWatcher.accessibility(pid: pid, app: front.localizedName ?? id, deep: SelectionWatcher.isChromiumBrowser(id) || SelectionWatcher.isVSCode(id),
                                                          editorPage: !SelectionWatcher.isVSCode(id))
                let took = Int(Date().timeIntervalSince(started) * 1000)
                if let selection = read.selection {
                    lines.append("Agent Buddy reads \(selection.text.count) characters, \(selection.file != nil ? "with a file" : selection.title != nil ? "with a title" : "unnamed") (\(took) ms)")
                } else {
                    lines.append("Agent Buddy reads nothing (\(took) ms): \(read.missing ?? "")")
                }
                let summary = lines.joined(separator: "\n")
                if summary != last {
                    log("\(front.localizedName ?? "?") (\(id))\n" + lines.map { "    " + $0 }.joined(separator: "\n"))
                    last = summary
                }
            }
            RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        }
        for (pid, name) in switched where !name.isEmpty {
            set(pid, false)
            log("switched \(name)'s accessibility off again")
        }
        log("done")
        try? out.close()
        return 0
    }

    /// `--probe-tree BUNDLE-ID FILE`: once, the app's focused window as
    /// Accessibility shows it, the app in front or not: how many of each role, and
    /// for the less common ones, which attributes they have (names only), and how
    /// much any says is selected. Never the text.
    static func tree(_ bundleID: String, to path: String) -> Int32 {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { return 2 }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 1)
        var lines = ["\(app.localizedName ?? bundleID): Accessibility \(AXIsProcessTrusted() ? "allowed" : "NOT allowed")"]
        func names(_ node: AXUIElement) -> [String] {
            var list: CFArray?
            return AXUIElementCopyAttributeNames(node, &list) == .success ? (list as? [String] ?? []) : []
        }
        func parameterized(_ node: AXUIElement) -> [String] {
            var list: CFArray?
            return AXUIElementCopyParameterizedAttributeNames(node, &list) == .success ? (list as? [String] ?? []) : []
        }
        // `--enhanced`: told a screen reader is there (AXEnhancedUserInterface) for the
        // look, as VoiceOver tells it; back as it was after.
        let enhanced = CommandLine.arguments.contains("--enhanced")
        let wasEnhanced = attribute(root, "AXEnhancedUserInterface") as? Bool
        if enhanced {
            let done = AXUIElementSetAttributeValue(root, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue) == .success
            lines.append("AXEnhancedUserInterface on: \(done) (was \(wasEnhanced.map { "\($0)" } ?? "unknown"))")
            RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        }
        defer {
            if enhanced {
                AXUIElementSetAttributeValue(root, "AXEnhancedUserInterface" as CFString, (wasEnhanced ?? false) ? kCFBooleanTrue : kCFBooleanFalse)
            }
        }
        lines.append("app attributes: " + names(root).joined(separator: " "))
        for name in ["AXSelectedText", "AXSelectedTextMarkerRange", "AXSelectedTextRanges"] {
            if let value = attribute(root, name) {
                lines.append("app \(name): \(CFGetTypeID(value) == CFStringGetTypeID() ? "\((value as? String)?.count ?? 0) characters" : "present")")
            }
        }
        let windows = (attribute(root, kAXWindowsAttribute) as? [AXUIElement]) ?? []
        let start = element(attribute(root, kAXFocusedWindowAttribute)) ?? windows.first
        guard let start else {
            lines.append("no window")
            try? lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
            return 0
        }
        var counts: [String: Int] = [:]
        var shown: Set<String> = []
        var queue: [(AXUIElement, Int)] = [(start, 0)]
        var visited = 0
        let common: Set<String> = ["AXButton", "AXStaticText", "AXImage", "AXRadioButton", "AXMenuButton", "AXCheckBox", "AXPopUpButton", "AXTabGroup"]
        while !queue.isEmpty, visited < 12000 {
            let (node, depth) = queue.removeFirst()
            visited += 1
            let role = attribute(node, kAXRoleAttribute) as? String ?? "?"
            let subrole = attribute(node, kAXSubroleAttribute) as? String
            let key = role + (subrole.map { "/" + $0 } ?? "")
            counts[key, default: 0] += 1
            let described = line(node)
            if described.selected {
                lines.append("SELECTED at depth \(depth): " + described.text)
            }
            if role == "AXPage", (attribute(node, "AXPageIndex") as? NSNumber)?.intValue == 0 {
                // What a page holds, a few levels down: roles, attributes and how much is selected.
                var inner: [(AXUIElement, Int)] = ((attribute(node, kAXChildrenAttribute) as? [AXUIElement]) ?? []).map { ($0, 1) }
                var seen = 0
                var roles: Set<String> = []
                while !inner.isEmpty, seen < 400 {
                    let (each, level) = inner.removeFirst()
                    seen += 1
                    let innerRole = attribute(each, kAXRoleAttribute) as? String ?? "?"
                    if !roles.contains(innerRole), level <= 4 {
                        roles.insert(innerRole)
                        lines.append("  in page 0, level \(level): " + line(each).text)
                        lines.append("      attributes: " + names(each).joined(separator: " "))
                        lines.append("      parameterized: " + parameterized(each).joined(separator: " "))
                    }
                    inner += ((attribute(each, kAXChildrenAttribute) as? [AXUIElement]) ?? []).map { ($0, level + 1) }
                }
            }
            if role == "AXPage" {
                var value: CFTypeRef?
                let error = AXUIElementCopyAttributeValue(node, kAXSelectedTextAttribute as CFString, &value)
                let kind = value.map { CFGetTypeID($0) == CFStringGetTypeID() ? "text \(($0 as? String)?.count ?? 0)" : "type \(CFGetTypeID($0))" } ?? "none"
                let index = (attribute(node, "AXPageIndex") as? NSNumber)?.intValue ?? -1
                let focused = (attribute(node, kAXFocusedAttribute) as? Bool) ?? false
                let texts = ((attribute(node, kAXChildrenAttribute) as? [AXUIElement]) ?? []).count
                lines.append("page \(index): selectedText \(error.rawValue == 0 ? kind : "error \(error.rawValue)"); \(described.text); focused \(focused); \(texts) children")
            }
            if !common.contains(role), !shown.contains(key), shown.count < 40 {
                shown.insert(key)
                let description = (attribute(node, kAXRoleDescriptionAttribute) as? String).map { " \"\($0.prefix(30))\"" } ?? ""
                lines.append("\(key)\(description) at depth \(depth): " + described.text)
                lines.append("    attributes: " + names(node).joined(separator: " "))
                let parameters = parameterized(node)
                if !parameters.isEmpty {
                    lines.append("    parameterized: " + parameters.joined(separator: " "))
                }
            }
            if let children = attribute(node, kAXChildrenAttribute) as? [AXUIElement] {
                queue += children.map { ($0, depth + 1) }
            }
        }
        lines.append("roles (\(visited) elements): " + counts.sorted { $0.value > $1.value }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))
        try? lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
        return 0
    }

    /// Chromium inside: Vivaldi, Chrome, Edge, Brave, Arc, and VS Code and its kin.
    static func chromium(_ id: String) -> Bool {
        SelectionWatcher.isVSCode(id)
            || ["com.vivaldi.Vivaldi", "com.google.Chrome", "com.microsoft.edgemac", "com.brave.Browser", "company.thebrowser.Browser"].contains { id.hasPrefix($0) }
    }

    @discardableResult
    private static func set(_ pid: pid_t, _ on: Bool) -> Bool {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        let value = on ? kCFBooleanTrue! : kCFBooleanFalse!
        let manual = AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, value) == .success
        let enhanced = AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, value) == .success
        return manual || enhanced
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private static func element(_ value: CFTypeRef?) -> AXUIElement? {
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return unsafeBitCast(value, to: AXUIElement.self)
    }

    /// "AXTextArea/AXSubrole sel 12, marker 12, value 3400": an element and how much it says is selected.
    private static func line(_ node: AXUIElement) -> (text: String, selected: Bool) {
        let role = attribute(node, kAXRoleAttribute) as? String ?? "?"
        let subrole = attribute(node, kAXSubroleAttribute) as? String
        var parts = [role + (subrole.map { "/" + $0 } ?? "")]
        var selected = false
        if let text = attribute(node, kAXSelectedTextAttribute) as? String {
            parts.append("selectedText \(text.count)")
            selected = selected || !text.isEmpty
        }
        if let range = attribute(node, "AXSelectedTextMarkerRange") {
            var value: CFTypeRef?
            let read = AXUIElementCopyParameterizedAttributeValue(node, "AXStringForTextMarkerRange" as CFString, range, &value) == .success
            let count = (value as? String)?.count ?? 0
            parts.append("markerRange \(read ? "\(count)" : "unreadable")")
            selected = selected || count > 0
        }
        if let rangeValue = attribute(node, kAXSelectedTextRangeAttribute), CFGetTypeID(rangeValue) == AXValueGetTypeID() {
            var range = CFRange()
            if AXValueGetValue(unsafeBitCast(rangeValue, to: AXValue.self), .cfRange, &range) {
                parts.append("range \(range.location)+\(range.length)")
            }
        }
        if let value = attribute(node, kAXValueAttribute) as? String {
            parts.append("value \(value.count)")
        }
        if let id = attribute(node, "AXDOMIdentifier") as? String, !id.isEmpty {
            parts.append("dom-id \(id.prefix(40))")
        }
        if let classes = attribute(node, "AXDOMClassList") as? [String], !classes.isEmpty {
            parts.append("class \(classes.prefix(3).joined(separator: " ").prefix(60))")
        }
        return (parts.joined(separator: ", "), selected)
    }

    private static func describe(_ pid: pid_t) -> [String] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        var lines: [String] = []
        if let focused = element(attribute(app, kAXFocusedUIElementAttribute)) {
            lines.append("focus: " + line(focused).text)
            var parent = element(attribute(focused, kAXParentAttribute))
            var depth = 1
            while let current = parent, depth <= 14 {
                let described = line(current)
                if described.selected || ["AXWebArea", "AXScrollArea", "AXGroup"].contains(attribute(current, kAXRoleAttribute) as? String ?? "") {
                    lines.append("  up \(depth): " + described.text)
                }
                parent = element(attribute(current, kAXParentAttribute))
                depth += 1
            }
        } else {
            lines.append("no focused element")
        }
        // Anything in the window with a selection, breadth first.
        if let window = element(attribute(app, kAXFocusedWindowAttribute)) {
            var queue: [(AXUIElement, Int)] = [(window, 0)]
            var visited = 0
            var found = 0
            var webAreas = 0
            while !queue.isEmpty, visited < 6000, found < 6 {
                let (node, depth) = queue.removeFirst()
                visited += 1
                let role = attribute(node, kAXRoleAttribute) as? String ?? ""
                if role == "AXWebArea" {
                    webAreas += 1
                }
                let described = line(node)
                if described.selected {
                    lines.append("  found at depth \(depth): " + described.text)
                    found += 1
                }
                if let children = attribute(node, kAXChildrenAttribute) as? [AXUIElement] {
                    queue += children.map { ($0, depth + 1) }
                }
            }
            lines.append("searched \(visited) elements, \(webAreas) web areas, \(found) with a selection")
        }
        return lines
    }
}
