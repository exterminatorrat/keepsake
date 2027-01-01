import MapKit
import SwiftUI

/// Someone's day under their scene: how far they went, where, and every part of it, the newest first.
struct PersonToday: View {
    let detail: PersonDetail
    /// Waits until the panel has stopped moving, because nobody sees it before that.
    let isReady: Bool
    let reload: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Today").inter(22, 700, line: 28, tracking: -0.22).accessibilityAddTraits(.isHeader)
                Spacer()
                if case .ready(let journal) = detail.day, journal.meters > 0 { Text(Words.trip(journal.meters)).inter(15, 400, .second, line: 20) }
            }
            .padding(.horizontal, ScenePlan.margin)
            if isReady { day }
        }
    }

    @ViewBuilder private var day: some View {
        let name = detail.person.name, isYou = detail.person.isYou
        switch detail.day {
        case .loading: TodaySkeleton(color: detail.person.color.sky).padding(.top, isYou ? 8 : 12)
        case .failed: LoadBlock(what: "this day") { reload() }.padding(.top, 24)
        case .notShared: note(isYou ? "Your day isn’t kept right now." : "\(name) hasn’t shared past places with this group.")
        case .ready(let journal):
            if detail.list.isEmpty {
                note(isYou ? "Nothing yet. Your day begins with the first place your phone saves."
                    : detail.person.sharing == .paused ? "\(name) shared nothing today." : "Nothing yet. \(name)’s day begins with the first place their phone shares.")
            } else {
                if !journal.journeys.isEmpty {
                    DayPicture(route: DayRoute(journal, person: detail.person))
                        .frame(height: 160)
                        .clipShape(.rect(cornerRadius: 20, style: .continuous))
                        .padding(.horizontal, ScenePlan.margin)
                        .padding(.top, isYou ? 8 : 12)
                }
                DayRows(list: detail.list, color: detail.person.color, scale: detail.plan.scale)
                .padding(.top, isYou ? 8 : 10)
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).inter(15, 400, .second, line: 20, wraps: true).padding(.horizontal, ScenePlan.margin).padding(.top, 8)
    }
}

/// The shape of the day while it is read.
private struct TodaySkeleton: View {
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            RoundedRectangle(cornerRadius: 20).fill(color).frame(height: 160)
            ForEach(0..<2, id: \.self) { row in
                HStack(spacing: 18) {
                    Circle().fill(color).frame(width: 14, height: 14).padding(.leading, 5)
                    RoundedRectangle(cornerRadius: 7).fill(color).frame(width: row == 0 ? 180 : 130, height: 14)
                }
                .frame(height: 62)
            }
        }
        .padding(.horizontal, ScenePlan.margin)
        .accessibilityElement()
        .accessibilityLabel("Loading today")
    }
}

extension Words {
    /// "0.8 km" beside "9.8 km", so that the journeys of a day can be compared.
    static func trip(_ meters: Double) -> String {
        guard Locale.current.measurementSystem == .metric, meters >= 100 else { return distance(meters) }
        return Measurement(value: meters / 1000, unit: UnitLength.kilometers)
            .formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(meters < 9950 ? 1 : 0))))
    }
}

/// Where the day went, for a picture of it.
struct DayRoute: Hashable {
    struct Piece: Hashable {
        let way: DayLine.Way
        let points: [DayJournal.Point]
    }

    let pieces: [Piece]
    let stops: [DayJournal.Point]
    let end: DayJournal.Point?
    let likeness: Likeness
    let isDashed: Bool

    init(_ journal: DayJournal, person: Person) {
        pieces = journal.entries.flatMap { entry -> [Piece] in
            guard case .journey(let journey) = entry.kind else { return [] }
            return journey.lines.map { Piece(way: DayLine.Way(journey.movement), points: $0) }
        }
        var places: [DayJournal.Point] = [], last: DayJournal.Point?
        for entry in journal.entries {
            switch entry.kind {
            case .stop(let stop): places.append(stop.point); last = stop.point
            case .journey(let journey): last = journey.lines.last?.last ?? last
            case .gap: break
            }
        }
        end = person.sharing == .paused ? nil : person.position?.point ?? last
        // Under the face there is no room for a ring.
        if let end { places.removeAll { $0.meters(to: end) < 30 } }
        stops = places
        likeness = person.likeness
        isDashed = person.sharing == .paused
    }
}

/// A pale still map with the day drawn on it the way it is drawn everywhere else. Pictures are kept.
struct DayPicture: View {
    let route: DayRoute
    @Environment(\.displayScale) private var scale
    @State private var picture: Picture?

    private final class Picture: Sendable {
        let image: UIImage
        let end: CGPoint?

        init(image: UIImage, end: CGPoint?) { (self.image, self.end) = (image, end) }
    }

    private struct Key: Hashable { let route: DayRoute; let size: CGSize }
    private final class Box: NSObject {
        let key: Key
        init(_ key: Key) { self.key = key }
        override var hash: Int { key.hashValue }
        override func isEqual(_ object: Any?) -> Bool { (object as? Box)?.key == key }
    }

    @MainActor private static let pictures: NSCache<Box, Picture> = {
        let cache = NSCache<Box, Picture>()
        cache.countLimit = 12
        return cache
    }()

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                Color(hex: 0xF1F2F3)
                if let picture { drawn(picture).transition(.opacity) }
            }
            .animation(.easeOut(duration: 0.2), value: picture == nil)
            .task(id: Key(route: route, size: proxy.size)) { await draw(proxy.size) }
        }
        .accessibilityHidden(true)
    }

    private func drawn(_ picture: Picture) -> some View {
        ZStack(alignment: .topLeading) {
            Image(uiImage: picture.image).resizable()
            if let end = picture.end {
                Face(likeness: route.likeness, size: 28).padding(3).background(.white, in: .circle).position(end)
            }
        }
    }

    private func draw(_ size: CGSize) async {
        let key = Box(Key(route: route, size: size))
        if let ready = Self.pictures.object(forKey: key) { picture = ready; return }
        let lines = route.pieces.map(\.points)
        guard size.width > 0, size.height > 0, let area = MKMapRect.around(lines, in: size, width: 0.8, height: 0.62, sink: 0) else { return }
        // Offline there is no map to draw. The list still stands.
        guard let ready = await Self.picture(area, size, scale, route.pieces, stops: route.stops, end: route.end, color: UIColor(route.likeness.color.ink)) else { return }
        Self.pictures.setObject(ready, forKey: key)
        picture = ready
    }

    /// Everything is drawn into one picture away from the main thread, so that nothing that moves has to wait for it.
    private nonisolated static func picture(_ area: MKMapRect, _ size: CGSize, _ scale: CGFloat, _ pieces: [DayRoute.Piece], stops: [DayJournal.Point],
                                            end: DayJournal.Point?, color: UIColor) async -> Picture? {
        let options = MKMapSnapshotter.Options()
        options.mapRect = area
        options.size = size
        options.traitCollection = UITraitCollection { $0.userInterfaceStyle = .light; $0.displayScale = scale }
        let style = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        style.pointOfInterestFilter = .excludingAll
        options.preferredConfiguration = style
        guard let snapshot = try? await MKMapSnapshotter(options: options).start() else { return nil }
        let ways = pieces.map { piece in
            let points = piece.points.map { snapshot.point(for: $0.coordinate) }
            let length = zip(points, points.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
            return (path: Path { $0.addLines(points) }, style: DayPen.full(piece.way).style(over: length))
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { drawing in
            let context = drawing.cgContext, whole = CGRect(origin: .zero, size: size)
            snapshot.image.draw(in: whole)
            // Less color, and then paler.
            context.setBlendMode(.saturation)
            context.setFillColor(UIColor.gray.withAlphaComponent(0.3).cgColor)
            context.fill(whole)
            context.setBlendMode(.normal)
            context.setFillColor(UIColor.white.withAlphaComponent(0.35).cgColor)
            context.fill(whole)
            func stroke(_ path: Path, _ color: UIColor, _ style: StrokeStyle) {
                context.addPath(path.strokedPath(style).cgPath)
                context.setFillColor(color.cgColor)
                context.fillPath()
            }
            for way in ways { stroke(way.path, .white, StrokeStyle(lineWidth: 10, lineCap: .round, lineJoin: .round)) }
            for way in ways { stroke(way.path, color, way.style) }
            let isMany = stops.count > 5, radius: CGFloat = isMany ? 5 : 6
            context.setLineWidth(isMany ? 2.5 : 3)
            context.setFillColor(UIColor.white.cgColor)
            context.setStrokeColor(color.cgColor)
            for stop in stops {
                let middle = snapshot.point(for: stop.coordinate), ring = CGRect(x: middle.x - radius, y: middle.y - radius, width: radius * 2, height: radius * 2)
                context.fillEllipse(in: ring)
                context.strokeEllipse(in: ring)
            }
        }
        return Picture(image: image, end: end.map { snapshot.point(for: $0.coordinate) })
    }
}
