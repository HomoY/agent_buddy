// swift-tools-version:5.9
import PackageDescription

// Agents' answers drawn from Markdown, with formulas and code boxes, for
// Agent Buddy's agent windows.
let package = Package(
    name: "AgentBuddyRemoteKit",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "AgentBuddyMarkdown", targets: ["AgentBuddyMarkdown"]),
    ],
    targets: [
        // The page that draws an answer, with KaTeX, marked and highlight.js, bundled.
        .target(name: "AgentBuddyMarkdown", resources: [.copy("Web")]),
    ]
)
