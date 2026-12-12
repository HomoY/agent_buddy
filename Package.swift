// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "AgentBuddy",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "AgentBuddy", targets: ["AgentBuddy"]),
        .executable(name: "AgentBuddyChecks", targets: ["AgentBuddyChecks"]),
    ],
    dependencies: [
        // Agents' answers drawn from Markdown, with formulas and code boxes.
        .package(path: "Companion/AgentBuddyRemoteKit"),
    ],
    targets: [
        // Quota readers, transcript trackers and the file watcher. No UI.
        .target(name: "AgentBuddyCore"),
        // The menu bar app.
        .executableTarget(name: "AgentBuddy", dependencies: [
            "AgentBuddyCore",
            // Answers in agent windows: Markdown with formulas and code boxes.
            .product(name: "AgentBuddyMarkdown", package: "AgentBuddyRemoteKit"),
        ]),
        // Self-checks: `swift run AgentBuddyChecks` (fixtures), `--live`, `--replay <file>`.
        .executableTarget(name: "AgentBuddyChecks", dependencies: ["AgentBuddyCore"]),
    ]
)
