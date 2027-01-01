import SwiftUI
import UIKit

/// The day that is open over the map: whose, which one, and which leg of it is chosen.
/// A finger on the ground changes only `leg`, which the few things that show it read themselves.
@Observable @MainActor
final class OpenDay {
    let person: Person.ID
    /// The day that is marked in the week.
    private(set) var date: Date
    /// The day that is drawn. It follows once the new one is here, or after a moment of waiting.
    private(set) var shown: Date
    /// Counts up with every other day, so that a new one always lies over the last.
    private(set) var turns = 0
    private(set) var leg: Int?
    /// No leg is chosen. Unlike `leg` this stays the same while a finger goes from one to the next.
    private(set) var isWhole = true
    /// The leg the map shows. It waits for a finger that is still on its way.
    private(set) var aimed: Int?
    /// The calendar stands in for the day.
    private(set) var isOlder = false
    /// The month of the calendar, counted back from this one.
    private(set) var month = 0
    /// How far away the map stood before.
    @ObservationIgnored var spread: CGFloat?
    /// The last day that was there. While another one is read, everything stays as large as it was.
    @ObservationIgnored var last: DayDetail?

    @ObservationIgnored private var row: DayList.Row.ID?
    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored private var resting: Task<Void, Never>?
    @ObservationIgnored private let tick = UISelectionFeedbackGenerator()

    init(_ person: Person.ID, on date: Date, leg: Int? = nil, isOlder: Bool = false) {
        self.person = person
        self.date = date
        shown = date
        self.leg = leg
        aimed = leg
        isWhole = leg == nil
        self.isOlder = isOlder
    }

    // MARK: Days

    /// To another day. Until it is read the old one stays, but not for longer than anybody would wait without a sign.
    func turn(to date: Date, calendar: Calendar, load: @escaping () async -> Void) {
        let isSame = calendar.isDate(date, inSameDayAs: self.date)
        withAnimation(Self.change) { isOlder = false }
        guard !isSame else { return }
        tick.selectionChanged()
        withAnimation(Self.change) { self.date = date }
        reading?.cancel()
        reading = Task {
            let read = Task {
                await load()
                if self.date == date { show(date) }
            }
            try? await Task.sleep(for: .milliseconds(300))
            if !Task.isCancelled, self.date == date { show(date) }
            await read.value
        }
    }

    private func show(_ date: Date) {
        guard shown != date else { return }
        resting?.cancel()
        row = nil
        withAnimation(Self.change) {
            shown = date
            turns += 1
            (leg, aimed, isWhole) = (nil, nil, true)
        }
    }

    func toggleOlder() {
        month = 0
        withAnimation(Self.change) { isOlder.toggle() }
    }

    func turnMonth(by step: Int, of count: Int) {
        let next = min(max(0, count - 1), max(0, month - step))
        guard next != month else { return }
        tick.selectionChanged()
        withAnimation(Self.change) { month = next }
    }

    // MARK: Legs

    /// The same leg again, or nil, is the whole day.
    func choose(_ leg: Int?, in list: DayList, isFelt: Bool = true) {
        resting?.cancel()
        set(leg == self.leg ? nil : leg, in: list, isFelt: isFelt)
        aim()
    }

    func chooseWhole() {
        resting?.cancel()
        set(nil, in: nil, isFelt: false)
        aim()
    }

    /// A finger on its way along the ground.
    func pass(_ leg: Int?, in list: DayList) {
        if let leg, leg != self.leg { set(leg, in: list, isFelt: true) }
        resting?.cancel()
        // Following every leg, the map would swim.
        resting = Task {
            try? await Task.sleep(for: .milliseconds(150))
            if !Task.isCancelled { aim() }
        }
    }

    /// The finger has left. What it chose last stays.
    func rest() {
        resting?.cancel()
        aim()
    }

    private func set(_ leg: Int?, in list: DayList?, isFelt: Bool) {
        guard leg != self.leg else { return }
        row = leg.flatMap { list?.row(leg: $0)?.id }
        withAnimation(Self.change) {
            self.leg = leg
            if isWhole != (leg == nil) { isWhole = leg == nil }
        }
        if isFelt {
            tick.selectionChanged()
            tick.prepare()
        }
    }

    private func aim() { if aimed != leg { aimed = leg } }

    /// More of the day has come in. The chosen leg is still the same one, whatever its number is now.
    func keep(_ list: DayList) {
        guard let leg, let row else { return }
        let now = list.row(row)?.leg
        if now != leg { set(now, in: list, isFelt: false); aim() }
    }

    private static var change: Animation { .easeOut(duration: UIAccessibility.isReduceMotionEnabled ? 0.2 : 0.25) }
}
