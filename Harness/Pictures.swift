import MapKit
import UIKit

/// Check branch only. Asks Apple for the still pictures of London that the app carries with it.
@MainActor
enum Pictures {
    static func make() async {
        func save(_ image: UIImage?, _ name: String) { try? image?.pngData()?.write(to: URL.documentsDirectory.appending(path: "\(name).png")) }
        let place = MKMapPoint(CLLocationCoordinate2D(latitude: 51.4872, longitude: -0.1743))
        save(await MapScene.picture(of: place, unit: 2.2, size: CGSize(width: 116, height: 97), photos: false), "style.standard")
        save(await MapScene.picture(of: place, unit: 2.2, size: CGSize(width: 116, height: 97), photos: true), "style.satellite")
        save(await MapScene.picture(of: MKMapPoint(CLLocationCoordinate2D(latitude: 51.4870, longitude: -0.1745)), unit: 1.2, size: CGSize(width: 48, height: 48), photos: true), "style.near")
        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: .init(latitude: 51.4846, longitude: -0.1772)))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: .init(latitude: 51.4907, longitude: -0.1623)))
        request.transportType = .walking
        guard let line = try? await MKDirections(request: request).calculate().routes.first?.polyline else { return save(UIImage(), "no-route") }
        let box = line.boundingMapRect, size = CGSize(width: 370, height: 220)
        let wide = max(box.width / 317, box.height / 160)
        let options = MKMapSnapshotter.Options()
        options.size = size
        options.mapRect = MKMapRect(x: box.midX - wide * 185, y: box.midY - wide * 110, width: wide * 370, height: wide * 220)
        options.traitCollection = UITraitCollection(traitsFrom: [UITraitCollection(userInterfaceStyle: .light), UITraitCollection(displayScale: 3)])
        options.preferredConfiguration = MapLook(style: .standard, places: false).configuration(photos: false)
        guard let shot = try? await MKMapSnapshotter(options: options).start() else { return save(UIImage(), "no-shot") }
        var points = [CLLocationCoordinate2D](repeating: .init(), count: line.pointCount)
        line.getCoordinates(&points, range: NSRange(location: 0, length: points.count))
        let all = points.map { shot.point(for: $0) }
        let lengths = zip(all, all.dropFirst()).map { hypot($1.x - $0.x, $1.y - $0.y) }, total = lengths.reduce(0, +)
        func at(_ part: CGFloat) -> CGPoint {
            var left = total * part
            for (index, length) in lengths.enumerated() {
                if left <= length, length > 0 {
                    let share = left / length
                    return CGPoint(x: all[index].x + (all[index + 1].x - all[index].x) * share, y: all[index].y + (all[index + 1].y - all[index].y) * share)
                }
                left -= length
            }
            return all.last!
        }
        let ink = UIColor(red: 0x1F / 255, green: 0x5F / 255, blue: 0x6E / 255, alpha: 1), amber = UIColor(red: 0x9A / 255, green: 0x56 / 255, blue: 0x09 / 255, alpha: 1)
        let track = (0...1000).map { at(0.1 + CGFloat($0) / 1111.2) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        format.opaque = true
        save(shot.image, "access.plain")
        save(UIGraphicsImageRenderer(size: size, format: format).image { _ in
            shot.image.draw(at: .zero)
            for part in [track[0...430], track[600...1000]] {
                let path = UIBezierPath()
                path.move(to: part.first!)
                for point in part.dropFirst() { path.addLine(to: point) }
                path.lineCapStyle = .round
                path.lineJoinStyle = .round
                for (width, color) in [(CGFloat(9), UIColor.white), (5, ink)] { path.lineWidth = width; color.setStroke(); path.stroke() }
            }
            func dot(_ part: Int, _ color: UIColor, filled: Bool) {
                let center = track[part]
                func circle(_ radius: CGFloat, _ fill: UIColor) {
                    fill.setFill()
                    UIBezierPath(ovalIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)).fill()
                }
                circle(9.5, .white); circle(7.5, color)
                if !filled { circle(4.5, .white) }
            }
            dot(0, ink, filled: false); dot(430, amber, filled: false); dot(600, amber, filled: false); dot(1000, ink, filled: true)
        }, "access.gap")
    }
}
