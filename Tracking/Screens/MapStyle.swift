import MapKit
import SwiftUI
import UIKit

extension MapLook {
    enum Style: String, CaseIterable, Codable, Identifiable {
        case standard, satellite, automatic

        var id: Self { self }

        var title: LocalizedStringKey {
            switch self {
            case .standard: "Standard"
            case .satellite: "Satellite"
            case .automatic: "Automatic"
            }
        }

        var line: LocalizedStringKey {
            switch self {
            case .standard: "Streets and buildings"
            case .satellite: "Photos from above, not live"
            case .automatic: "Satellite when you zoom in close"
            }
        }

        /// Automatic shows photos from up close. Between the two distances it stays with what it shows,
        /// so a map that rests right at the border doesn't flicker.
        func showsPhotos(from meters: Double, now: Bool) -> Bool {
            switch self {
            case .standard: false
            case .satellite: true
            case .automatic: meters < Self.close || (now && meters <= Self.far)
            }
        }

        static let close = 400.0
        static let far = 600.0
    }
}

/// How you like your map. Remembered on this iPhone.
struct MapLook: Equatable, Codable {
    var style = Style.standard
    var traffic = false
    var places = true

    private static let key = "mapLook"

    static func saved(in defaults: UserDefaults = .standard) -> MapLook {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(MapLook.self, from: $0) } ?? MapLook()
    }

    func save(in defaults: UserDefaults = .standard) { defaults.set(try? JSONEncoder().encode(self), forKey: Self.key) }
}

/// What the map itself tells the rest of the screen.
@Observable @MainActor
final class MapScene {
    /// Small pictures of where the map is, one for each style.
    struct Pictures: Equatable {
        let standard: UIImage
        let satellite: UIImage
        let near: UIImage

        /// One place in London, until there are pictures of yours.
        static let bundled = Pictures(standard: UIImage(named: "style.standard") ?? UIImage(), satellite: UIImage(named: "style.satellite") ?? UIImage(),
                                      near: UIImage(named: "style.near") ?? UIImage())
    }

    static let picture = CGSize(width: 110, height: 92)
    private static let round = CGSize(width: 48, height: 48)

    /// Photos are on screen, so what floats over them is dark.
    fileprivate(set) var isDark: Bool
    private(set) var pictures = Pictures.bundled
    /// The middle of what the controls and the panel leave free.
    @ObservationIgnored var spot = CGPoint.zero

    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var taken: (place: MKMapPoint, unit: Double)?

    init(_ look: MapLook) { isDark = look.style == .satellite }

    func turn(dark: Bool) {
        guard dark != isDark else { return }
        withAnimation(.easeInOut(duration: 0.25)) { isDark = dark }
    }

    /// The map has come to rest. Its pictures are made a little later, if it still rests then, so they are there before anyone asks.
    func rest(_ map: MKMapView) {
        let side = CGPoint(x: spot.x + 100, y: spot.y)
        let place = MKMapPoint(map.convert(spot, toCoordinateFrom: map))
        /// Meters in one point of the screen.
        let unit = place.distance(to: MKMapPoint(map.convert(side, toCoordinateFrom: map))) / 100
        guard unit.isFinite, unit > 0 else { return }
        if let taken, taken.place.distance(to: place) < unit * 30, abs(taken.unit / unit - 1) < 0.2 { return }
        work?.cancel()
        work = Task {
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            async let standard = Self.picture(of: place, unit: unit, size: Self.picture, photos: false)
            async let satellite = Self.picture(of: place, unit: unit, size: Self.picture, photos: true)
            async let near = Self.picture(of: place, unit: min(0.8, unit / 2), size: Self.round, photos: true)
            guard let standard = await standard, let satellite = await satellite, let near = await near, !Task.isCancelled else { return }
            taken = (place, unit)
            withAnimation(.easeInOut(duration: 0.2)) { pictures = Pictures(standard: standard, satellite: satellite, near: near) }
        }
    }

    /// Without a connection there is none, and the last ones stay.
    static func picture(of place: MKMapPoint, unit: Double, size: CGSize, photos: Bool) async -> UIImage? {
        let wide = unit * MKMapPointsPerMeterAtLatitude(place.coordinate.latitude)
        let options = MKMapSnapshotter.Options()
        options.size = size
        options.mapRect = MKMapRect(x: place.x - wide * size.width / 2, y: place.y - wide * size.height / 2, width: wide * size.width, height: wide * size.height)
        options.traitCollection = UITraitCollection(traitsFrom: [UITraitCollection(userInterfaceStyle: .light), UITraitCollection(displayScale: 3)])
        options.preferredConfiguration = MapLook(style: photos ? .satellite : .standard, places: false).configuration(photos: photos)
        let maker = MKMapSnapshotter(options: options)
        return await withCheckedContinuation { answer in
            maker.start(with: .main) { shot, _ in
                let image = shot?.image
                answer.resume(returning: image)
            }
        }
    }
}

extension MapLook {
    @MainActor func configuration(photos: Bool) -> MKMapConfiguration {
        let filter: MKPointOfInterestFilter = places ? .includingAll : .excludingAll
        if photos {
            let map = MKHybridMapConfiguration(elevationStyle: .flat)
            map.pointOfInterestFilter = filter
            map.showsTraffic = traffic
            return map
        }
        let map = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        map.pointOfInterestFilter = filter
        map.showsTraffic = traffic
        return map
    }
}
