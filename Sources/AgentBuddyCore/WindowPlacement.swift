import CoreGraphics

/// Where agent windows go when a shortcut brings them to the screen the pointer
/// is on: against its right edge, under its top, the one used last in front and
/// each behind it a step to the left, so its edge shows.
public enum WindowPlacement {
    /// One frame per size, front first; none wider or taller than the room
    /// leaves, none past its left edge. Each behind starts a step left of the
    /// one in front of it, however wide.
    public static func rightAligned(_ sizes: [CGSize], in room: CGRect, margin: CGFloat = 12, step: CGFloat = 28) -> [CGRect] {
        var placed: [CGRect] = []
        for size in sizes {
            let width = max(1, min(size.width, room.width - 2 * margin))
            let height = max(1, min(size.height, room.height - 2 * margin))
            var x = room.maxX - margin - width
            if let front = placed.last {
                x = min(x, front.minX - step)
            }
            x = max(room.minX + margin, x)
            placed.append(CGRect(x: x, y: room.maxY - margin - height, width: width, height: height))
        }
        return placed
    }

    /// Whether a window is still where it was put (to a point or two).
    public static func same(_ a: CGRect, _ b: CGRect, within slack: CGFloat = 2) -> Bool {
        abs(a.minX - b.minX) <= slack && abs(a.minY - b.minY) <= slack
            && abs(a.width - b.width) <= slack && abs(a.height - b.height) <= slack
    }
}
