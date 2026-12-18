import AgentBuddyCore
import CoreGraphics

/// The agent windows' shortcut: where each goes on the pointer's screen.
func checkWindowPlacement() {
    print("Agent windows brought to the pointer")
    // A screen to the right of the main one, below a 25-point menu bar.
    let room = CGRect(x: 3024, y: 0, width: 3440, height: 1415)
    let sizes = [CGSize(width: 760, height: 900), CGSize(width: 600, height: 700), CGSize(width: 900, height: 2000)]
    let places = WindowPlacement.rightAligned(sizes, in: room)
    check(places[0] == CGRect(x: 3024 + 3440 - 12 - 760, y: 1415 - 12 - 900, width: 760, height: 900),
          "the one used last: against the right edge, under the top, its size kept: \(places[0])")
    check(places[1].minX == places[0].minX - 28 && places[1].maxY == places[0].maxY,
          "the next behind it, though narrower: a step left of it, so its edge shows; tops in line: \(places[1])")
    check(places[2].minX <= places[1].minX - 28 && places[2].maxX == places[0].maxX, "a wider one behind: against the edge, its own width past theirs: \(places[2])")
    check(places[2].height == 1415 - 24 && places[2].minY == 12,
          "one taller than the screen: as tall as it leaves: \(places[2])")
    let narrow = WindowPlacement.rightAligned([CGSize(width: 1200, height: 600), CGSize(width: 1200, height: 600)],
                                              in: CGRect(x: 0, y: 0, width: 1000, height: 800))
    check(narrow.allSatisfy { $0.minX >= 12 && $0.maxX <= 988 }, "on a small screen: none past either edge: \(narrow)")
    check(WindowPlacement.same(places[0], places[0].offsetBy(dx: 1, dy: -1)) && !WindowPlacement.same(places[0], places[0].offsetBy(dx: 40, dy: 0)),
          "a window still where it was put, to a point; moved, not")
}
