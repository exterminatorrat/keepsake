import MapKit
import SwiftUI

/// Where someone is, or where they were last seen and how long ago.
struct PersonScreen: View {
    let people: any PeopleSource
    let group: SharingGroup.ID
    let id: Person.ID
    let you: DayJournal.Point?
    let openDay: (Person) -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            if let person = people.people(in: group, near: you, now: context.date).first(where: { $0.id == id }) {
                VStack(spacing: 0) {
                    if let position = person.position { map(person, position, now: context.date) }
                    ScrollView { details(person, now: context.date).padding(20) }
                        .frame(maxHeight: person.position == nil ? .infinity : 320)
                        .background(KeepsakeColor.surface)
                }
            } else {
                ContentUnavailableView("No longer sharing", systemImage: "person.slash")
            }
        }
        .background(KeepsakeColor.surface)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func map(_ person: Person, _ position: Person.Position, now: Date) -> some View {
        Map(initialPosition: .region(MKCoordinateRegion(
            center: position.point.coordinate, latitudinalMeters: 1_000, longitudinalMeters: 1_000
        ))) {
            MapCircle(center: position.point.coordinate, radius: position.accuracy)
                .foregroundStyle(KeepsakeColor.quietFill.opacity(0.15))
                .stroke(KeepsakeColor.quietFill, lineWidth: 1)
            Annotation(person.name, coordinate: position.point.coordinate) { PersonPin(person: person, now: now) }
                .annotationTitles(.hidden)
        }
        .mapStyle(.standard(emphasis: .muted))
    }

    private func details(_ person: Person, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if people.isSample { SampleTag() }
            Text(person.name)
                .font(.title2.bold())
                .foregroundStyle(KeepsakeColor.ink)
                .accessibilityAddTraits(.isHeader)
            Text(headline(person, now: now)).font(.headline).foregroundStyle(KeepsakeColor.ink)
            Group {
                if let reason = person.reason(now: now) { Text(reason) }
                if let position = person.position, position.accuracy > 50 {
                    Text("Within about \(Words.distance(position.accuracy))")
                }
                if people.isSample { Text("This person is made up. Real people appear once sharing is connected.") }
            }
            .font(.subheadline)
            .foregroundStyle(KeepsakeColor.secondary)
            if people.day(of: person) != nil {
                Button("See \(person.name)’s day") { openDay(person) }
                    .buttonStyle(PillButtonStyle())
                    .padding(.top, 8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func headline(_ person: Person, now: Date) -> String {
        switch person.sharing {
        case .paused: return "Paused sharing"
        case .waiting: return "Waiting for their first location"
        case .on:
            guard let position = person.position else { return "Waiting for their first location" }
            let age = RecordingStatus.age(position.seenAt, now: now)
            return person.isLive(now: now) ? "\(person.activity) · updated \(age)" : "Last seen \(age)"
        }
    }
}
