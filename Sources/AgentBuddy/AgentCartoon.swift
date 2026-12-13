import AgentBuddyCore
import SwiftUI

/// Each agent as a cartoon of Agent Buddy's own, in its chart colour: standing
/// still while it's idle, its little feet running while it works. Claude has a
/// spark, Codex a screen for a face, Copilot goggles, Gemini a twinkle, DeepSeek
/// a fin, OpenCode braces, Qwen ears, Cursor a pointer.
struct AgentCartoon: View {
    let agent: Agent
    let running: Bool
    var size: CGFloat = 24
    /// For pictures: a stride frozen at this step (0–3); nil, live.
    var step: Int?
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion
    @SwiftUI.Environment(\.colorScheme) private var scheme

    /// How long each of the stride's four steps lasts.
    static let stepTime: TimeInterval = 0.12

    var body: some View {
        Group {
            if running, step == nil, !reduceMotion {
                TimelineView(.periodic(from: .now, by: Self.stepTime)) { context in
                    figure(Int(context.date.timeIntervalSinceReferenceDate / Self.stepTime) % 4)
                }
            } else {
                // Reduce Motion: mid-stride, still.
                figure(running ? (step ?? 0) : nil)
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement()
        .accessibilityLabel(running ? "\(agent.clientName), working" : agent.clientName)
    }

    private func figure(_ step: Int?) -> some View {
        let dark = scheme == .dark
        let agent = agent
        return Canvas { context, canvas in
            Self.draw(agent, step: step, dark: dark, in: &context, size: canvas)
        }
    }

    private enum Shape {
        case round, square, wide
    }

    private static func shape(_ agent: Agent) -> Shape {
        switch agent {
        case .codex, .opencode, .cursor: return .square
        case .deepseek: return .wide
        default: return .round
        }
    }

    /// Drawn in a unit square, scaled to the canvas. `step`: where in its stride; nil, standing.
    static func draw(_ agent: Agent, step: Int?, dark: Bool, in context: inout GraphicsContext, size: CGSize) {
        let s = min(size.width, size.height)
        func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
            CGRect(x: x * s, y: y * s, width: w * s, height: h * s)
        }
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * s, y: y * s) }
        func polygon(_ points: [(CGFloat, CGFloat)]) -> Path {
            var path = Path()
            path.addLines(points.map { point($0.0, $0.1) })
            path.closeSubpath()
            return path
        }
        func star(_ x: CGFloat, _ y: CGFloat, _ outer: CGFloat, _ inner: CGFloat) -> Path {
            polygon((0..<8).map { index in
                let angle = Double(index) * .pi / 4 - .pi / 2
                let radius = index % 2 == 0 ? outer : inner
                return (x + radius * CGFloat(cos(angle)), y + radius * CGFloat(sin(angle)))
            })
        }
        let ink = Color(white: 0.16)
        let shoe = dark ? Color(white: 0.86) : Color(white: 0.2)
        let skin = agent.chartColor
        let running = step != nil
        // Up and down with each stride.
        let bob: CGFloat = running && (step ?? 0) % 2 == 0 ? -0.03 : 0
        // Eyes a little ahead while running.
        let look: CGFloat = running ? 0.025 : 0

        // Speed lines behind, while running.
        if running {
            for (y, length) in [(0.40, 0.10), (0.55, 0.13)] as [(CGFloat, CGFloat)] {
                var line = Path()
                line.move(to: point(0.03, y + bob))
                line.addLine(to: point(0.03 + length, y + bob))
                context.stroke(line, with: .color(shoe.opacity(0.4)), style: StrokeStyle(lineWidth: 0.035 * s, lineCap: .round))
            }
        }

        // Feet: side by side standing; a four-step stride running.
        let feet: [(CGFloat, CGFloat)]
        switch step {
        case 0: feet = [(0.30, 0.87), (0.66, 0.93)]
        case 1: feet = [(0.42, 0.93), (0.56, 0.91)]
        case 2: feet = [(0.36, 0.93), (0.72, 0.87)]
        case 3: feet = [(0.46, 0.91), (0.58, 0.93)]
        default: feet = [(0.38, 0.92), (0.62, 0.92)]
        }
        for (x, y) in feet {
            context.fill(Path(ellipseIn: rect(x - 0.1, y - 0.05, 0.2, 0.1)), with: .color(shoe))
        }

        // What's behind the body: Qwen's ears, DeepSeek's fin and tail.
        switch agent {
        case .qwen:
            context.fill(polygon([(0.20, 0.30), (0.26, 0.05), (0.44, 0.20)].map { ($0.0, $0.1 + bob) }), with: .color(skin))
            context.fill(polygon([(0.56, 0.20), (0.74, 0.05), (0.80, 0.30)].map { ($0.0, $0.1 + bob) }), with: .color(skin))
        case .deepseek:
            context.fill(polygon([(0.44, 0.26), (0.58, 0.07), (0.66, 0.26)].map { ($0.0, $0.1 + bob) }), with: .color(skin))
            context.fill(polygon([(0.84, 0.52), (0.98, 0.38), (0.98, 0.64)].map { ($0.0, $0.1 + bob) }), with: .color(skin))
        default:
            break
        }

        // The body.
        let body: Path
        switch shape(agent) {
        case .round: body = Path(ellipseIn: rect(0.15, 0.14 + bob, 0.70, 0.70))
        case .square: body = Path(roundedRect: rect(0.16, 0.16 + bob, 0.68, 0.66), cornerRadius: 0.2 * s)
        case .wide: body = Path(ellipseIn: rect(0.10, 0.22 + bob, 0.78, 0.60))
        }
        context.fill(body, with: .color(skin))
        // A soft light on top, for roundness.
        context.fill(Path(ellipseIn: rect(0.28, 0.20 + bob, 0.30, 0.12)), with: .color(.white.opacity(0.18)))

        // What's on top: Claude's spark, Gemini's twinkle, Cursor's pointer, Codex's screen, Copilot's goggles.
        switch agent {
        case .claude:
            context.fill(star(0.5, 0.10 + bob, 0.10, 0.035), with: .color(skin))
        case .gemini:
            context.fill(star(0.68, 0.11 + bob, 0.09, 0.03), with: .color(skin))
            context.fill(star(0.82, 0.24 + bob, 0.05, 0.018), with: .color(skin.opacity(0.8)))
        case .cursor:
            var stem = Path()
            stem.move(to: point(0.5, 0.17 + bob))
            stem.addLine(to: point(0.5, 0.09 + bob))
            context.stroke(stem, with: .color(shoe), style: StrokeStyle(lineWidth: 0.035 * s, lineCap: .round))
            context.fill(polygon([(0.47, 0.0), (0.47, 0.12), (0.51, 0.09), (0.55, 0.14), (0.57, 0.13), (0.53, 0.08), (0.58, 0.07)]
                .map { ($0.0, $0.1 + bob) }), with: .color(shoe))
        case .codex:
            context.fill(Path(roundedRect: rect(0.24, 0.30 + bob, 0.52, 0.36), cornerRadius: 0.08 * s), with: .color(.white.opacity(0.9)))
        case .copilot:
            context.fill(Path(rect(0.15, 0.40 + bob, 0.70, 0.06)), with: .color(ink.opacity(0.55)))
            for x in [0.39, 0.61] as [CGFloat] {
                let lens = Path(ellipseIn: rect(x - 0.11, 0.335 + bob, 0.22, 0.22))
                context.fill(lens, with: .color(.white.opacity(0.75)))
                context.stroke(lens, with: .color(ink), lineWidth: 0.035 * s)
            }
        default:
            break
        }

        // Cheeks, eyes and mouth.
        if agent != .codex {
            for x in [0.27, 0.65] as [CGFloat] {
                context.fill(Path(ellipseIn: rect(x, 0.53 + bob, 0.08, 0.05)), with: .color(Color(red: 1, green: 0.55, blue: 0.6).opacity(0.45)))
            }
        }
        for x in [0.40, 0.60] as [CGFloat] {
            context.fill(Path(ellipseIn: rect(x - 0.055 + look, 0.395 + bob, 0.11, 0.11)), with: .color(ink))
            context.fill(Path(ellipseIn: rect(x - 0.015 + look, 0.41 + bob, 0.04, 0.04)), with: .color(.white))
        }
        if running {
            context.fill(Path(ellipseIn: rect(0.455 + look, 0.545 + bob, 0.09, 0.07)), with: .color(ink))
        } else {
            var smile = Path()
            smile.move(to: point(0.43, 0.555 + bob))
            smile.addQuadCurve(to: point(0.57, 0.555 + bob), control: point(0.5, 0.63 + bob))
            context.stroke(smile, with: .color(ink), style: StrokeStyle(lineWidth: 0.035 * s, lineCap: .round))
        }

        // OpenCode's braces, for arms.
        if agent == .opencode {
            context.draw(Text("{").font(.system(size: 0.34 * s, weight: .bold, design: .monospaced)).foregroundColor(shoe),
                         at: point(0.08, 0.52 + bob))
            context.draw(Text("}").font(.system(size: 0.34 * s, weight: .bold, design: .monospaced)).foregroundColor(shoe),
                         at: point(0.92, 0.52 + bob))
        }
    }
}

/// "…" after an agent's name while it works: one dot, two, three, none, in a
/// space as wide as three so nothing moves.
struct WorkingDots: View {
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion
    static let beat: TimeInterval = 0.45

    var body: some View {
        ZStack(alignment: .leading) {
            Text("...").hidden()
            if reduceMotion {
                Text("...")
            } else {
                TimelineView(.periodic(from: .now, by: Self.beat)) { context in
                    Text(String(repeating: ".", count: Int(context.date.timeIntervalSinceReferenceDate / Self.beat) % 4))
                }
            }
        }
        .accessibilityLabel("working")
    }
}
