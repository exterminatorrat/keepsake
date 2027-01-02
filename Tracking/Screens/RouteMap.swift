import MapKit
import SwiftUI

/// A still map with a route over it. Pictures are kept, so a long list scrolls without drawing maps again.
struct RouteMap: View {
    let lines: [[DayJournal.Point]]
    @Environment(\.displayScale) private var scale
    @Environment(\.colorScheme) private var colorScheme
    @State private var picture: Picture?

    /// The map and where the route falls on it.
    private final class Picture {
        let image: UIImage
        let lines: [[CGPoint]]

        init(image: UIImage, lines: [[CGPoint]]) {
            self.image = image
            self.lines = lines
        }
    }

    private struct Key: Hashable {
        let lines: [[DayJournal.Point]]
        let size: CGSize
        let dark: Bool
        let scale: CGFloat
    }

    private final class Box: NSObject {
        let key: Key
        init(_ key: Key) { self.key = key }
        override var hash: Int { key.hashValue }
        override func isEqual(_ object: Any?) -> Bool { (object as? Box)?.key == key }
    }

    @MainActor private static let pictures: NSCache<Box, Picture> = {
        let cache = NSCache<Box, Picture>()
        cache.countLimit = 40
        return cache
    }()

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Design.Palette.canvas
                if let picture {
                    Image(uiImage: picture.image).resizable()
                    RouteShape(lines: picture.lines)
                }
            }
            .task(id: Key(lines: lines, size: proxy.size, dark: colorScheme == .dark, scale: scale)) {
                await draw(proxy.size)
            }
        }
        .accessibilityHidden(true)
    }

    private func draw(_ size: CGSize) async {
        let key = Box(Key(lines: lines, size: size, dark: colorScheme == .dark, scale: scale))
        if let ready = Self.pictures.object(forKey: key) { picture = ready; return }
        picture = nil
        guard size.width > 0, size.height > 0, let area = MKMapRect.around(lines, in: size) else { return }
        let options = MKMapSnapshotter.Options()
        options.mapRect = area
        options.size = size
        options.traitCollection = UITraitCollection {
            $0.userInterfaceStyle = key.key.dark ? .dark : .light
            $0.displayScale = key.key.scale
        }
        let style = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        style.pointOfInterestFilter = .excludingAll
        options.preferredConfiguration = style
        // Offline there is no map to draw. The words in the card still stand.
        guard let snapshot = try? await MKMapSnapshotter(options: options).start(), !Task.isCancelled else { return }
        let ready = Picture(image: snapshot.image, lines: lines.map { $0.map { snapshot.point(for: $0.coordinate) } })
        Self.pictures.setObject(ready, forKey: key)
        picture = ready
    }
}

extension MapStyle {
    /// Streets only, so people and routes stand out like they do in the design.
    static var quiet: MapStyle { MapStyle.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll) }
}

extension MKMapRect {
    /// Room around a route like the design's: it fills up to 62% of the width and sits a little below the middle.
    static func around(_ lines: [[DayJournal.Point]], in size: CGSize) -> MKMapRect? {
        let points = lines.flatMap { $0 }.map { MKMapPoint($0.coordinate) }
        guard let first = points.first else { return nil }
        let route = points.reduce(MKMapRect(origin: first, size: MKMapSize())) { $0.union(MKMapRect(origin: $1, size: MKMapSize())) }
        // Points of the map per point of the screen. A short walk still shows the streets around it.
        let unit = max(route.width / (size.width * 0.62), route.height / (size.height * 0.52),
                       MKMapPointsPerMeterAtLatitude(first.coordinate.latitude) * 0.9)
        return MKMapRect(x: route.midX - unit * size.width / 2, y: route.midY - unit * (size.height / 2 + 14),
                         width: unit * size.width, height: unit * size.height)
    }
}

private struct RouteShape: View {
    let lines: [[CGPoint]]

    var body: some View {
        Canvas { context, _ in
            var path = Path()
            for line in lines { path.addLines(line) }
            context.stroke(path, with: .color(.white), style: StrokeStyle(lineWidth: 8, lineCap: .round, lineJoin: .round))
            context.stroke(path, with: .color(.teal), style: StrokeStyle(lineWidth: 4.2, lineCap: .round, lineJoin: .round))
            if let start = lines.first?.first, let end = lines.last?.last {
                context.translateBy(x: start.x - 11, y: start.y - 11)
                RouteEnd.drawStart(&context)
                context.translateBy(x: end.x - start.x, y: end.y - start.y)
                RouteEnd.drawFinish(&context)
            }
        }
    }
}

/// The two ends of a route, 22 points across.
struct RouteEnd: View {
    let isFinish: Bool

    var body: some View {
        Canvas { context, _ in
            if isFinish { Self.drawFinish(&context) } else { Self.drawStart(&context) }
        }
        .frame(width: 22, height: 22)
        .accessibilityHidden(true)
    }

    static func drawStart(_ context: inout GraphicsContext) {
        let circle = Path(ellipseIn: CGRect(x: 6, y: 6, width: 10, height: 10))
        context.fill(circle, with: .color(.white))
        context.stroke(circle, with: .color(.teal), lineWidth: 2.2)
    }

    static func drawFinish(_ context: inout GraphicsContext) {
        let circle = Path(ellipseIn: CGRect(x: 1, y: 1, width: 20, height: 20))
        context.fill(circle, with: .color(.teal))
        context.stroke(circle, with: .color(.white), lineWidth: 1.7)
        for square in [CGRect(x: 6, y: 5, width: 1.6, height: 12), CGRect(x: 7.6, y: 5, width: 3, height: 3),
                       CGRect(x: 10.6, y: 8, width: 3, height: 3), CGRect(x: 13.6, y: 5, width: 3, height: 3)] {
            context.fill(Path(square), with: .color(.white))
        }
    }
}
