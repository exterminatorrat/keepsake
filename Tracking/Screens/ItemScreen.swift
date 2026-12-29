import MapKit
import SwiftUI
import UIKit

/// One journey or one stop, with its map above.
struct ItemScreen: View {
    let item: ActivityItem
    let roads: RoadNames
    @Environment(\.dismiss) private var dismiss
    @State private var showsMap = false

    private var zone: TimeZone { item.person.timeZone }

    var body: some View {
        GeometryReader { proxy in
            let stage = MapHome.stage(proxy)
            let height = stage.size.height
            let sheetTop = showsMap ? height - 34 - 46 : height - 445
            ZStack(alignment: .topLeading) {
                // The map keeps the place it first gets, so it waits for a real size.
                if proxy.size.width > 0, proxy.size.height > 0 {
                    map(stage).safeAreaPadding(EdgeInsets(top: 76 + stage.top, leading: 6, bottom: height - sheetTop + 6, trailing: 6))
                        .animation(.smooth(duration: 0.35), value: showsMap)
                }
                HStack {
                    RoundButton(icon: "back.day", label: "Back", color: Color(hex: 0x19242D)) { dismiss() }
                    Spacer()
                    Menu {
                        Button("Open in Apple Maps") { openInMaps() }
                    } label: {
                        Icon("more", 20, Color(hex: 0x19242D)).frame(width: 48, height: 48).background(Color.surface, in: .circle)
                            .shade(0x1A1D2F, 0.09, y: 3, blur: 11)
                    }
                    .accessibilityLabel("More")
                }
                .padding(.horizontal, 16)
                .offset(y: 28 + stage.top)
                sheet.frame(height: 445 + 40, alignment: .top)
                    .frame(maxWidth: .infinity)
                    .background(Color(hex: 0xF7F8FA), in: UnevenRoundedRectangle(topLeadingRadius: 30, topTrailingRadius: 30, style: .circular))
                    .offset(y: sheetTop)
                    .animation(.smooth(duration: 0.35), value: showsMap)
            }
            .ignoresSafeArea()
        }
        .page(Color(hex: 0xF7F8FA))
    }

    // MARK: Map

    private var points: [DayJournal.Point] {
        switch item.kind {
        case .journey(let journey): journey.lines.flatMap { $0 }
        case .stop(let point): [point]
        case .arrived(let place), .left(let place, _): [place.point]
        case .gap: []
        }
    }

    /// The route or the place where the design has it: a little above the middle, with room for the labels beside the ends.
    private func region(_ stage: Stage) -> (position: MapCameraPosition, unit: Double) {
        guard let first = points.first else { return (.automatic, 1) }
        // The part of the map that nothing covers.
        let width = stage.size.width - 12, height = stage.size.height - 445 - 6 - 76 - stage.top
        let meter = MKMapPointsPerMeterAtLatitude(first.coordinate.latitude)
        let route = points.map { MKMapPoint($0.coordinate) }
            .reduce(MKMapRect(origin: MKMapPoint(first.coordinate), size: MKMapSize())) { $0.union(MKMapRect(origin: $1, size: MKMapSize())) }
        // Points of the map per point of the screen. A short walk still shows the streets around it.
        let unit = points.count > 1 ? max(route.width / (width * 0.52), route.height / (height * 0.5), meter * 0.9) : meter * 1.92
        // The finish has its label outside, so the route leaves room on that side.
        let x = points.count > 1 ? (first.longitude <= points[points.count - 1].longitude ? 0.375 : 0.625) : 0.5
        return (.rect(MKMapRect(x: route.midX - unit * width * x, y: route.midY - unit * height * (points.count > 1 ? 0.35 : 0.33),
                                width: unit * width, height: unit * height)), unit)
    }

    /// Whether the way out of the start runs where its label would be.
    private func routeLeavesUpward(_ unit: Double) -> Bool {
        let ends = points.map { MKMapPoint($0.coordinate) }
        guard let start = ends.first else { return false }
        return ends.contains { abs($0.x - start.x) < 44 * unit && (14 * unit...74 * unit).contains(start.y - $0.y) }
    }

    private func map(_ stage: Stage) -> some View {
        let region = region(stage)
        return Map(initialPosition: region.position) {
            if case .journey(let journey) = item.kind {
                ForEach(Array(journey.lines.enumerated()), id: \.offset) { _, line in
                    MapPolyline(coordinates: line.map(\.coordinate)).stroke(.white, style: StrokeStyle(lineWidth: 8, lineCap: .round, lineJoin: .round)).mapOverlayLevel(level: .aboveLabels)
                    MapPolyline(coordinates: line.map(\.coordinate)).stroke(Color.teal, style: StrokeStyle(lineWidth: 4.2, lineCap: .round, lineJoin: .round)).mapOverlayLevel(level: .aboveLabels)
                }
                if let start = points.first, let end = points.last {
                    // Each label sits on the side away from the route.
                    let startsLeft = start.longitude <= end.longitude
                    Annotation("Start", coordinate: start.coordinate) { endMark(isFinish: false, "Start", item.start, alignment: .center, x: 0, y: routeLeavesUpward(region.unit) ? 52 : -52) }
                        .annotationTitles(.hidden)
                    Annotation("Finish", coordinate: end.coordinate) {
                        endMark(isFinish: true, "Finish", item.end, alignment: .center, x: startsLeft ? 55 : -55, y: -12)
                    }
                    .annotationTitles(.hidden)
                }
            } else if let point = points.first {
                Annotation(title, coordinate: point.coordinate) {
                    Icon(item.icon, 20, .teal).frame(width: 44, height: 44).background(.white, in: .circle)
                        .overlay(Circle().strokeBorder(Color.teal, lineWidth: 2))
                        .shade(0x19242D, 0.125, y: 3, blur: 12)
                        .background {
                            Circle().fill(Color.teal.opacity(0.094)).strokeBorder(Color.teal.opacity(0.25), lineWidth: 1).frame(width: 122, height: 122)
                        }
                        .overlay(alignment: .top) { label(title, "Area shown", width: 110).fixedSize().offset(y: 55) }
                }
                .annotationTitles(.hidden)
            }
        }
        .mapStyle(.quiet)
        .mapControlVisibility(.hidden)
    }

    private func endMark(isFinish: Bool, _ name: String, _ date: Date, alignment: Alignment, x: CGFloat, y: CGFloat) -> some View {
        RouteEnd(isFinish: isFinish).overlay(alignment: alignment) { label(name, Words.time(date, zone), width: 80).fixedSize().offset(x: x, y: y) }
    }

    private func label(_ title: String, _ detail: String, width: CGFloat) -> some View {
        VStack(spacing: 1) {
            Text(title).inter(13, 675, Color(hex: 0x19242D), line: 17)
            Text(detail).inter(11, 525, Color(hex: 0x526162), line: 14)
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 4)
        .frame(minWidth: width)
        .background(Color.white.opacity(0.96), in: .rect(cornerRadius: 12, style: .circular))
        .shade(0x19242D, 0.094, y: 2, blur: 9)
    }

    private func openInMaps() {
        guard let point = points.last else { return }
        let place = MKMapItem(placemark: MKPlacemark(coordinate: point.coordinate))
        place.name = title
        place.openInMaps()
    }

    // MARK: Words

    private var title: String {
        switch item.kind {
        case .arrived(let place): return "Arrived at \(place.name)"
        case .left(let place, _): return "Left \(place.name)"
        case .stop(let point): return roads.near(point)
        case .gap(let reason): return reason.title
        case .journey(let journey):
            let name = journey.movement.journeyTitle, title = roads.title(journey)
            return title == name ? name : title.hasPrefix("Along ") ? "\(name) along \(title.dropFirst(6))" : title
        }
    }

    private var sheet: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { showsMap.toggle() } label: {
                Capsule().fill(Color(hex: 0xB6C0C2)).frame(width: 40, height: 4).frame(maxWidth: .infinity).frame(height: 36).offset(y: -3)
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel(showsMap ? "Show details" : "Show the map")
            Text(title).inter(25, 720, Color(hex: 0x19242D), line: 32, tracking: -0.65).minimumScaleFactor(0.75).offset(y: -0.5).accessibilityAddTraits(.isHeader)
            Text(subtitle).inter(14, 450, Color(hex: 0x526162), line: 18, tracking: -0.11).padding(.top, 6)
            if case .journey(let journey) = item.kind { journeyBody(journey) } else { visitBody }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 24)
        .frame(height: 369, alignment: .top)
        .overlay(alignment: .bottom) {
            if !points.isEmpty {
                Button { showsMap.toggle() } label: {
                    HStack(spacing: 10) {
                        Icon("map", 20, .teal)
                        Text("View on map").inter(15, 660, .teal, line: 19)
                    }
                    .frame(maxWidth: .infinity).frame(height: 52)
                    .background(Color.mint, in: .rect(cornerRadius: 17, style: .circular))
                }
                .buttonStyle(PressStyle())
                .padding(.horizontal, 24)
                .offset(y: 52)
            }
        }
    }

    private var subtitle: String {
        let day = Words.day(item.start, zone)
        return switch item.kind {
        case .journey, .gap: "\(day) · \(item.times)"
        case .arrived, .left, .stop: "\(day) · \(item.person.isYou ? "You" : item.person.name)"
        }
    }

    private func journeyBody(_ journey: DayJournal.Journey) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                fact("row.clock", Words.duration(item.duration))
                rule
                fact(item.rowIcon, journey.movement.journeyTitle)
                rule
                fact("row.place", roads.road(journey) ?? Words.distance(journey.meters))
            }
            .padding(.horizontal, 7)
            .frame(height: 94)
            .background(Color(hex: 0xF0F3F2), in: .rect(cornerRadius: 18, style: .circular))
            .padding(.top, 23)
            VStack(spacing: 0) {
                endpoint(item.start, journey.movement.began, points.first, isStart: true)
                endpoint(item.end, journey.movement.finished, points.last, isStart: false)
            }
            .overlay(alignment: .top) { Color(hex: 0xDDE4E2).frame(height: 1).offset(y: -1.5) }
            .padding(.top, 16.5)
        }
    }

    private var rule: some View { Color(hex: 0xDDE4E2).frame(width: 1, height: 54) }

    private func fact(_ icon: String, _ value: String, _ name: String? = nil) -> some View {
        VStack(spacing: 4) {
            Icon(icon, 20, .teal)
            Text(value).inter(16, 660, Color(hex: 0x19242D), line: 20, tracking: -0.13).minimumScaleFactor(0.7)
            if let name { Text(name).inter(12, 450, Color(hex: 0x526162), line: 15) }
        }
        .frame(maxWidth: .infinity)
    }

    private func endpoint(_ date: Date, _ title: String, _ point: DayJournal.Point?, isStart: Bool) -> some View {
        HStack(spacing: 12) {
            Text(Words.time(date, zone)).inter(12, 600, Color(hex: 0x526162), line: 15).frame(width: 70, alignment: .leading)
            Circle().fill(isStart ? Color.teal : .white).strokeBorder(Color.teal, lineWidth: 2).frame(width: 12, height: 12)
                .overlay(alignment: .top) { if isStart { Color(hex: 0xB8CFCA).frame(width: 1, height: 50).offset(y: 12) } }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).inter(16, 650, Color(hex: 0x19242D), line: 20, tracking: -0.13)
                Text(point.map(roads.near) ?? "").inter(13, 450, Color(hex: 0x526162), line: 17)
            }
            Spacer(minLength: 0)
        }
        .frame(height: 63)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var visitBody: some View {
        HStack(spacing: 0) {
            switch item.kind {
            case .left:
                fact("row.clock", Words.time(item.start, zone), "Departure")
            case .gap:
                fact("row.clock", Words.duration(item.duration), "Missing")
                rule
                fact("row.place", Words.time(item.start, zone), "From")
                rule
                fact("row.place", Words.time(item.end, zone), "Until")
            default:
                fact("row.clock", Words.duration(item.duration), "Duration")
                rule
                fact("row.place", Words.time(item.start, zone), "Arrival")
                rule
                fact("row.place", item.isOngoing ? "Still here" : Words.time(item.end, zone), "Departure")
            }
        }
        .padding(.horizontal, 7)
        .frame(height: 88)
        .overlay(alignment: .bottom) { Color(hex: 0xDDE4E2).frame(height: 1) }
        .padding(.top, 18)
    }
}
