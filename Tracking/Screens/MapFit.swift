import CoreGraphics

/// Where the person in view goes on screen, and how much farther out the map stands than in the design,
/// so that the people around them stay clear of the buttons, the status bar and the sheet.
struct MapFit: Equatable {
    var spot: CGPoint
    var spread: CGFloat = 1

    struct Pin: Equatable {
        /// From the person in view, in points at the design's scale.
        var offset: CGSize = .zero
        let radius: CGFloat
        /// How far it reaches down to its tip, and to the right with its badge, where that is more than the circle.
        var below: CGFloat?
        var right: CGFloat?
    }

    struct Room: Equatable {
        /// What the buttons and the sheet leave free.
        let free: CGRect
        /// Smaller things inside it, like the map buttons and Apple's own label.
        var taken: [CGRect] = []

        /// The whole of it first, then what is left beside, above and below each thing in it.
        fileprivate var parts: [CGRect] {
            [free] + taken.flatMap { thing in
                [CGRect(x: free.minX, y: free.minY, width: thing.minX - free.minX, height: free.height),
                 CGRect(x: thing.maxX, y: free.minY, width: free.maxX - thing.maxX, height: free.height),
                 CGRect(x: free.minX, y: free.minY, width: free.width, height: thing.minY - free.minY),
                 CGRect(x: free.minX, y: thing.maxY, width: free.width, height: free.maxY - thing.maxY)]
            }.filter { $0.width > 0 && $0.height > 0 }
        }
    }

    /// Keeps the design's place and scale when everyone is clear, then moves the map, then steps back, on a small phone
    /// to less than a third of the scale. If that is not enough, whoever is farthest away is let go.
    static func around(_ person: Pin, others: [Pin], spot: CGPoint, room: Room) -> MapFit {
        // Someone who would be off the screen even at half the scale stays out of it.
        let seen = CGRect(x: 0, y: 0, width: room.free.minX + room.free.maxX, height: room.free.maxY)
        var near = others.filter { box($0, at: spot, spread: 2).intersects(seen) }
            .sorted { hypot($0.offset.width, $0.offset.height) < hypot($1.offset.width, $1.offset.height) }
        while true {
            let pins = [person] + near
            for step in 0...70 {
                let spread = 1 / (1 - CGFloat(step) / 100)
                let clear = room.parts.compactMap { place(pins, near: spot, spread: spread, in: $0) }.filter { moved in
                    pins.allSatisfy { pin in !room.taken.contains { $0.intersects(box(pin, at: moved, spread: spread)) } }
                }
                if let moved = clear.min(by: { hypot($0.x - spot.x, $0.y - spot.y) < hypot($1.x - spot.x, $1.y - spot.y) }) {
                    return MapFit(spot: moved, spread: spread)
                }
            }
            if near.popLast() == nil { return MapFit(spot: spot) }
        }
    }

    /// How many of these people stand clear of the edges and the buttons.
    func clear(_ pins: [Pin], in room: Room) -> Int { pins.count(where: { isClear($0, in: room) }) }

    func isClear(_ pin: Pin, in room: Room) -> Bool {
        let box = Self.box(pin, at: spot, spread: spread)
        return room.free.insetBy(dx: -0.5, dy: -0.5).contains(box) && !room.taken.contains { $0.intersects(box) }
    }

    /// The nearest place to `spot` that keeps every picture inside.
    private static func place(_ pins: [Pin], near spot: CGPoint, spread: CGFloat, in free: CGRect) -> CGPoint? {
        let boxes = pins.map { box($0, at: .zero, spread: spread) }
        let left = free.minX - boxes.map(\.minX).min()!, right = free.maxX - boxes.map(\.maxX).max()!
        let top = free.minY - boxes.map(\.minY).min()!, bottom = free.maxY - boxes.map(\.maxY).max()!
        guard left <= right, top <= bottom else { return nil }
        return CGPoint(x: min(right, max(left, spot.x)), y: min(bottom, max(top, spot.y)))
    }

    private static func box(_ pin: Pin, at spot: CGPoint, spread: CGFloat) -> CGRect {
        let x = spot.x + pin.offset.width / spread, y = spot.y + pin.offset.height / spread
        return CGRect(x: x - pin.radius, y: y - pin.radius, width: pin.radius + (pin.right ?? pin.radius), height: pin.radius + (pin.below ?? pin.radius))
    }
}
