import MapKit
import SwiftUI
import UIKit

/// One journey or one stop, with its map above.
struct ItemScreen: View {
    let item: ActivityItem
    let roads: RoadNames
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showsMap = false

    private var zone: TimeZone { item.person.timeZone }

    var body: some View {
        GeometryReader { proxy in
            let stage = MapHome.stage(proxy)
            let height = stage.size.height
            let sheetTop = showsMap ? height - stage.bottom - Design.Size.button
                : textSize >= .xxxLarge ? stage.chromeTop + Design.Size.tap + Design.Space.md : height - 445
            ZStack(alignment: .topLeading) {
                // The map keeps the place it first gets, so it waits for a real size.
                if proxy.size.width > 0, proxy.size.height > 0 {
                    map(stage).safeAreaPadding(EdgeInsets(top: 76 + stage.top, leading: 6, bottom: height - sheetTop + 6, trailing: 6))
                        .animation(reduceMotion ? nil : Design.Motion.settle(0.35), value: showsMap)
                }
                HStack {
                    RoundButton(icon: "back.day", label: "Back", color: Design.Palette.ink) { dismiss() }
                    Spacer()
                    Menu {
                        Button("Open in Apple Maps") { openInMaps() }
                    } label: {
                        Icon("more", 20, Design.Palette.ink).frame(width: 48, height: 48).background(Color.surface, in: .circle)
                            .raised(.float)
                    }
                    .accessibilityLabel("More")
                }
                .padding(.horizontal, 16)
                .offset(y: stage.chromeTop)
                sheet.frame(height: height - sheetTop, alignment: .top)
                    .frame(maxWidth: .infinity)
                    .background {
                        UnevenRoundedRectangle(topLeadingRadius: Design.Radius.sheet, topTrailingRadius: Design.Radius.sheet)
                            .fill(Design.Palette.canvas).raised(.sheet)
                    }
                    .offset(y: sheetTop)
                    .animation(reduceMotion ? nil : Design.Motion.settle(0.35), value: showsMap)
            }
            .ignoresSafeArea()
        }
        .page(Design.Palette.canvas)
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
                    Icon(item.icon, 20, .teal).frame(width: 44, height: 44).background(Color.surface, in: .circle)
                        .overlay(Circle().strokeBorder(Color.teal, lineWidth: 2))
                        .raised(.float)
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
            Text(title).type(.meta, Design.Palette.ink)
            Text(detail).type(.tab, Design.Palette.secondary)
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 4)
        .frame(minWidth: width)
        .background(Color.surface.opacity(0.96), in: .rect(cornerRadius: 12, style: .circular))
        .raised(.float)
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
        VStack(spacing: 0) {
            Button { showsMap.toggle() } label: {
                Capsule().fill(Design.Palette.grabber).frame(width: Design.Size.grip.width, height: Design.Size.grip.height)
                    .frame(maxWidth: .infinity, minHeight: Design.Size.tap).contentShape(.rect)
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel(showsMap ? "Show details" : "Show the map")
            if !showsMap {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(title).type(.heading).accessibilityAddTraits(.isHeader)
                        Text(subtitle).type(.caption, .quiet).padding(.top, Design.Space.xs)
                        if case .journey(let journey) = item.kind { journeyBody(journey) } else { visitBody }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Design.Space.xl)
                }
                .scrollBounceBehavior(.basedOnSize)
                if !points.isEmpty {
                    WideButton(title: "View on map", icon: "map", look: .plain) { showsMap.toggle() }
                        .padding(.horizontal, Design.Space.xl)
                }
                Spacer(minLength: Design.Space.xs)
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
            let facts = textSize >= .xxxLarge ? AnyLayout(VStackLayout(spacing: Design.Space.md)) : AnyLayout(HStackLayout(spacing: 0))
            facts {
                fact("row.clock", Words.duration(item.duration))
                if textSize < .xxxLarge { rule }
                fact(item.rowIcon, journey.movement.journeyTitle)
                if textSize < .xxxLarge { rule }
                fact("row.place", roads.road(journey) ?? Words.distance(journey.meters))
            }
            .padding(Design.Space.sm)
            .frame(minHeight: 94)
            .card(fill: Design.Palette.tint)
            .padding(.top, 23)
            VStack(spacing: 0) {
                endpoint(item.start, journey.movement.began, points.first, isStart: true)
                endpoint(item.end, journey.movement.finished, points.last, isStart: false)
            }
            .overlay(alignment: .top) { Design.Palette.divider.frame(height: 1).offset(y: -1.5) }
            .padding(.top, 16.5)
        }
    }

    private var rule: some View { Design.Palette.divider.frame(width: 1, height: 54) }

    private func fact(_ icon: String, _ value: String, _ name: String? = nil) -> some View {
        VStack(spacing: 4) {
            Icon(icon, 20, .teal)
            Text(value).type(.row, Design.Palette.ink).minimumScaleFactor(0.7)
            if let name { Text(name).type(.meta) }
        }
        .frame(maxWidth: .infinity)
    }

    private func endpoint(_ date: Date, _ title: String, _ point: DayJournal.Point?, isStart: Bool) -> some View {
        HStack(spacing: 12) {
            Text(Words.time(date, zone)).type(.meta, Design.Palette.secondary).frame(width: 70, alignment: .leading)
            Circle().fill(isStart ? Color.teal : .white).strokeBorder(Color.teal, lineWidth: 2).frame(width: 12, height: 12)
                .overlay(alignment: .top) { if isStart { Design.Palette.divider.frame(width: 1, height: 50).offset(y: 12) } }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).type(.row, Design.Palette.ink)
                Text(point.map(roads.near) ?? "").type(.meta, Design.Palette.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, Design.Space.xs)
        .frame(minHeight: 63)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var visitBody: some View {
        let facts = textSize >= .xxxLarge ? AnyLayout(VStackLayout(spacing: Design.Space.md)) : AnyLayout(HStackLayout(spacing: 0))
        facts {
            switch item.kind {
            case .left:
                fact("row.clock", Words.time(item.start, zone), "Departure")
            case .gap:
                fact("row.clock", Words.duration(item.duration), "Missing")
                if textSize < .xxxLarge { rule }
                fact("row.place", Words.time(item.start, zone), "From")
                if textSize < .xxxLarge { rule }
                fact("row.place", Words.time(item.end, zone), "Until")
            default:
                fact("row.clock", Words.duration(item.duration), "Duration")
                if textSize < .xxxLarge { rule }
                fact("row.place", Words.time(item.start, zone), "Arrival")
                if textSize < .xxxLarge { rule }
                fact("row.place", item.isOngoing ? "Still here" : Words.time(item.end, zone), "Departure")
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, Design.Space.xs)
        .frame(minHeight: 88)
        .overlay(alignment: .bottom) { Design.Palette.divider.frame(height: 1) }
        .padding(.top, 18)
    }
}
