import CoreGraphics
import Testing
@testable import KeepsakeTracking

@Suite struct MapFitTests {
    private let nora = MapFit.Pin(radius: 36.5, below: 66.5)
    private let others = [
        MapFit.Pin(offset: CGSize(width: -139, height: -103), radius: 24.5),
        MapFit.Pin(offset: CGSize(width: 143, height: -101), radius: 24.5),
        MapFit.Pin(offset: CGSize(width: -95, height: 166), radius: 24.5),
    ]
    private let spot = CGPoint(x: 201, y: 222)

    private func room(top: CGFloat, sheet: CGFloat = 449) -> MapFit.Room {
        MapFit.Room(free: CGRect(x: 8, y: top, width: 386, height: sheet - 4 - top), taken: [CGRect(x: 0, y: sheet - 30, width: 116, height: 30)])
    }

    private func box(_ pin: MapFit.Pin, _ fit: MapFit) -> CGRect {
        CGRect(x: fit.spot.x + pin.offset.width / fit.spread - pin.radius, y: fit.spot.y + pin.offset.height / fit.spread - pin.radius,
               width: pin.radius * 2, height: pin.radius + (pin.below ?? pin.radius))
    }

    private func holds(_ room: MapFit.Room, _ pin: MapFit.Pin, _ fit: MapFit) -> Bool {
        let box = box(pin, fit)
        return room.free.insetBy(dx: -0.01, dy: -0.01).contains(box) && !room.taken.contains { $0.intersects(box) }
    }

    @Test func keepsTheDesignWhereEveryoneIsClear() {
        #expect(MapFit.around(nora, others: others, spot: spot, room: room(top: 84)) == MapFit(spot: spot))
    }

    @Test func clearsTheButtonsUnderAStatusBar() {
        let room = room(top: 122)
        let fit = MapFit.around(nora, others: others, spot: spot, room: room)
        for pin in [nora] + others { #expect(holds(room, pin, fit)) }
        #expect(fit.spread < 1.2)
    }

    @Test func leavesOutWhoeverTheDesignWouldNotShow() {
        let far = MapFit.Pin(offset: CGSize(width: 9_000, height: 0), radius: 24.5)
        #expect(MapFit.around(nora, others: others + [far], spot: spot, room: room(top: 84)) == MapFit(spot: spot))
    }

    @Test func keepsThePersonInViewWhenNotEveryoneFits() {
        let room = room(top: 122, sheet: 240)
        #expect(holds(room, nora, MapFit.around(nora, others: others, spot: CGPoint(x: 201, y: 150), room: room)))
    }
}
