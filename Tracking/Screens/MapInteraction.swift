import CoreGraphics
import Foundation

struct MemberPaging {
    private(set) var slot = 0

    mutating func advance(_ direction: Int) { slot += direction }

    static func index(from index: Int, by direction: Int, count: Int) -> Int? {
        guard count > 1 else { return nil }
        return ((index + direction) % count + count) % count
    }

    static func direction(translation: CGFloat, velocity: CGFloat, stride: CGFloat) -> Int {
        let projected = translation + velocity * 0.15
        let threshold = min(100, stride * 0.27)
        return projected < -threshold ? 1 : projected > threshold ? -1 : 0
    }
}

struct MapFlight: Equatable {
    let id = UUID()

    struct Arc {
        let altitude: Double
        let travel: Double

        func distance(from start: Double, to end: Double, at progress: Double) -> Double {
            let peak = max(altitude, start, end)
            let fraction = progress <= 0.5 ? progress * 2 : (1 - progress) * 2
            let eased = fraction * fraction * (3 - 2 * fraction)
            let base = max(1, progress <= 0.5 ? start : end)
            return base * pow(peak / base, eased)
        }
    }

    static func arc(hop: Double, destination: Double) -> Arc? {
        guard hop > 5_000 else { return nil }
        return Arc(altitude: min(20_000_000, max(destination, hop * 1.3)),
                   travel: min(1, log10(hop / 5_000) / 3))
    }

    func isCurrent(_ latest: Self?, cancelled: Bool) -> Bool { !cancelled && self == latest }

    static func routeFraction(at progress: Double) -> Double {
        let ahead = pow(progress, 4)
        return ahead / (ahead + pow(1 - progress, 4))
    }

    static func longitude(from start: Double, to end: Double, fraction: Double) -> Double {
        let delta = (end - start).remainder(dividingBy: 360)
        return (start + delta * fraction).remainder(dividingBy: 360)
    }

    static func pinOrder(isSelected: Bool, isDeparture: Bool) -> Int {
        isSelected ? 2 : isDeparture ? 1 : 0
    }
}

struct MapEdgeLayout {
    struct Badge {
        let center: CGPoint
        let target: CGPoint
        let compactness: CGFloat
    }

    static let diameter = Design.Size.edgeAvatar
    static let touch = Design.Size.tap
    static let spacing = Design.Size.edgeSpacing
    static let mergeDistance = Design.Size.edgeMerge
    static let inset = Design.Size.edgeInset

    static func attribution(atFloor floor: CGFloat, actualMapFloor: CGFloat) -> CGRect {
        CGRect(x: 0, y: min(floor, actualMapFloor) - 38, width: 112, height: abs(floor - actualMapFloor) + 38)
    }

    static func badges(for points: [CGPoint], in viewport: CGRect, avoiding obstacles: [CGRect]) -> [Badge?] {
        let half = touch / 2
        guard viewport.width >= touch, viewport.height >= touch else { return points.map { _ in nil } }
        let rim = viewport.insetBy(dx: diameter / 2 + inset, dy: half)
        let targets = viewport.insetBy(dx: half, dy: half)
        var occupied = obstacles
        return points.map { point in
            guard point.x.isFinite, point.y.isFinite else { return nil }
            let clearance = min(point.x - rim.minX, rim.maxX - point.x, point.y - rim.minY, rim.maxY - point.y)
            guard clearance < mergeDistance else { return nil }
            let compactness = 1 - max(0, clearance) / mergeDistance
            let origin = CGPoint(x: rim.midX, y: rim.midY)
            let dx = point.x - origin.x
            let dy = point.y - origin.y
            let side = abs(dx) / max(1, rim.width) >= abs(dy) / max(1, rim.height)
            let ideal: CGPoint
            if rim.contains(point) {
                let edges = [CGPoint(x: rim.minX, y: point.y), CGPoint(x: rim.maxX, y: point.y),
                             CGPoint(x: point.x, y: rim.minY), CGPoint(x: point.x, y: rim.maxY)]
                ideal = edges.min { distance($0, point) < distance($1, point) } ?? point
            } else if side, dx != 0 {
                let x = dx < 0 ? rim.minX : rim.maxX
                ideal = CGPoint(x: x, y: clamp(origin.y + dy * (x - origin.x) / dx, rim.minY, rim.maxY))
            } else if dy != 0 {
                let y = dy < 0 ? rim.minY : rim.maxY
                ideal = CGPoint(x: clamp(origin.x + dx * (y - origin.y) / dy, rim.minX, rim.maxX), y: y)
            } else {
                ideal = CGPoint(x: rim.minX, y: origin.y)
            }
            let alongX = stride(from: rim.minX, through: rim.maxX, by: touch + spacing)
            let alongY = stride(from: rim.minY, through: rim.maxY, by: touch + spacing)
            let candidates = [ideal]
                + alongX.flatMap { [CGPoint(x: $0, y: rim.minY), CGPoint(x: $0, y: rim.maxY)] }
                + alongY.flatMap { [CGPoint(x: rim.minX, y: $0), CGPoint(x: rim.maxX, y: $0)] }
            for location in candidates.sorted(by: { distance($0, ideal) < distance($1, ideal) }) {
                let center = CGPoint(x: point.x + (location.x - point.x) * compactness,
                                     y: point.y + (location.y - point.y) * compactness)
                let target = CGPoint(x: clamp(center.x, targets.minX, targets.maxX), y: clamp(center.y, targets.minY, targets.maxY))
                let frame = CGRect(x: target.x - half, y: target.y - half, width: touch, height: touch)
                guard !occupied.contains(where: { $0.intersects(frame) }) else { continue }
                occupied.append(frame.insetBy(dx: -spacing, dy: -spacing))
                return Badge(center: center, target: target, compactness: compactness)
            }
            return nil
        }
    }

    private static func clamp(_ value: CGFloat, _ minValue: CGFloat, _ maxValue: CGFloat) -> CGFloat {
        min(maxValue, max(minValue, value))
    }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }
}
