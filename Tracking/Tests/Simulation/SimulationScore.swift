import Foundation
@testable import KeepsakeTracking

/// What one run, or many added up, says about the tracker.
struct SimulationScore {
    var runs = 0, days = 0.0, saved = 0, wakes = 0, launches = 0, ends = 0
    var owedMoving = 0, covered = 0, fresh = 0, worstCovered = 1.0, worstSeed: UInt64 = 0
    var movingClosed = 0, moving = 0, movingSeen = 0
    var longestGap = 0
    var recoveries: [Double] = [], launchToPoint: [Double] = [], afterClosing: [Double] = []
    var unrecovered = 0
    var falseTrips = 0, falseMetres = 0.0, timelineDays = 0
    var minutes = 0, right = 0, wheelMinutes = 0, wheelRight = 0
    var confused: [String: Int] = [:]
    var distanceErrors: [Double] = [], restingErrors: [Double] = [], preciseErrors: [Double] = []
    var lost = 0, repeated = 0, outOfOrder = 0, afterStop = 0, invented = 0
    var usesMotion = true
    /// Where the misses are, for looking into one run.
    var notes: [String] = []

    static func clock(_ second: Int) -> String {
        "\(second / 86_400)d \(second / 3600 % 24)h\(second / 60 % 60)m\(second % 60)s"
    }

    static func part(_ values: [Double], _ share: Double) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        return sorted[min(sorted.count - 1, Int(Double(sorted.count) * share))]
    }

    private static func ratio(_ a: Int, _ b: Int) -> Double { b > 0 ? Double(a) / Double(b) : 1 }
    var coveredShare: Double { Self.ratio(covered, owedMoving) }
    var freshShare: Double { Self.ratio(fresh, owedMoving) }
    var rightShare: Double { Self.ratio(right, minutes) }
    var wheelShare: Double { Self.ratio(wheelRight, wheelMinutes) }
    var farOffShare: Double { preciseErrors.isEmpty ? 0 : Double(preciseErrors.filter { $0 > 200 }.count) / Double(preciseErrors.count) }
    var seenShare: Double { Self.ratio(movingSeen, moving) }

    mutating func add(_ other: SimulationScore) {
        runs += other.runs; days += other.days; saved += other.saved; wakes += other.wakes
        launches += other.launches; ends += other.ends
        owedMoving += other.owedMoving; covered += other.covered; fresh += other.fresh
        if other.worstCovered < worstCovered { (worstCovered, worstSeed) = (other.worstCovered, other.worstSeed) }
        movingClosed += other.movingClosed; moving += other.moving; movingSeen += other.movingSeen
        longestGap = max(longestGap, other.longestGap)
        recoveries += other.recoveries; launchToPoint += other.launchToPoint; afterClosing += other.afterClosing
        unrecovered += other.unrecovered
        falseTrips += other.falseTrips; falseMetres += other.falseMetres; timelineDays += other.timelineDays
        minutes += other.minutes; right += other.right; wheelMinutes += other.wheelMinutes; wheelRight += other.wheelRight
        confused.merge(other.confused, uniquingKeysWith: +)
        distanceErrors += other.distanceErrors; restingErrors += other.restingErrors
        preciseErrors += other.preciseErrors
        notes += other.notes
        lost += other.lost; repeated += other.repeated; outOfOrder += other.outOfOrder
        afterStop += other.afterStop; invented += other.invented
        usesMotion = usesMotion && other.usesMotion
    }

    /// Every mark that this score misses, in words.
    var misses: [String] {
        var list: [String] = []
        func need(_ ok: Bool, _ text: String) { if !ok { list.append(text) } }
        func percent(_ value: Double) -> String { String(format: "%.2f%%", value * 100) }
        need(coveredShare >= PassMarks.coveredOverall, "moving time covered \(percent(coveredShare))")
        need(worstCovered >= PassMarks.coveredWorstRun, "worst run covered \(percent(worstCovered)), seed \(worstSeed)")
        need(freshShare >= PassMarks.freshWhileMoving, "fresh while moving \(percent(freshShare))")
        need(Self.part(recoveries, 0.95) <= PassMarks.recovery95, "recovery \(Self.part(recoveries, 0.95)) s")
        need((recoveries.max() ?? 0) <= PassMarks.recoveryWorst, "slowest recovery \(recoveries.max() ?? 0) s")
        need(unrecovered == 0, "\(unrecovered) times it never recovered")
        need(Self.part(launchToPoint, 0.95) <= PassMarks.launchToPoint95, "launch to point \(Self.part(launchToPoint, 0.95)) s")
        need(Self.part(afterClosing, 0.5) <= PassMarks.closedMedian, "after closing, median \(Self.part(afterClosing, 0.5)) s")
        need(Self.part(afterClosing, 0.95) <= PassMarks.closed95, "after closing, 95% \(Self.part(afterClosing, 0.95)) s")
        let perDay = Double(max(1, timelineDays))
        need(Double(falseTrips) / perDay <= PassMarks.falseTripsPerDay, "false trips a day \(Double(falseTrips) / perDay)")
        need(falseMetres / perDay <= PassMarks.falseMetresPerDay, "made-up metres a day \(falseMetres / perDay)")
        need(rightShare >= (usesMotion ? PassMarks.rightLabel : PassMarks.rightLabelWithoutMotion), "right label \(percent(rightShare))")
        need(wheelShare >= (usesMotion ? PassMarks.wheelsOrFeet : PassMarks.wheelsOrFeetWithoutMotion), "wheels or feet \(percent(wheelShare))")
        need(Self.part(distanceErrors, 0.5) <= PassMarks.distanceErrorMedian, "distance error \(percent(Self.part(distanceErrors, 0.5)))")
        need(Self.part(distanceErrors, 0.95) <= PassMarks.distanceError95, "distance error, 95% \(percent(Self.part(distanceErrors, 0.95)))")
        need(Self.part(restingErrors, 0.95) <= PassMarks.restingError95, "resting place off by \(Int(Self.part(restingErrors, 0.95))) m")
        need(Self.part(preciseErrors, 0.95) <= PassMarks.preciseError95, "precise points off by \(Int(Self.part(preciseErrors, 0.95))) m")
        need(farOffShare <= PassMarks.preciseFarOff, "precise points over 200 m off \(percent(farOffShare))")
        need(lost <= PassMarks.lostPoints, "\(lost) saved points lost")
        need(repeated <= PassMarks.repeatedPoints, "\(repeated) points saved twice")
        need(outOfOrder <= PassMarks.pointsOutOfOrder, "\(outOfOrder) points out of order")
        need(afterStop <= PassMarks.pointsAfterStop, "\(afterStop) points after Stop")
        need(invented <= PassMarks.inventedTrips, "\(invented) trips invented for time the app was closed")
        return list
    }

    var summary: String {
        func percent(_ value: Double) -> String { String(format: "%.1f%%", value * 100) }
        func whole(_ values: [Double], _ share: Double) -> Int { Int(Self.part(values, share).rounded()) }
        let perDay = Double(max(1, timelineDays))
        return """
            \(Int(days)) days, \(saved) points (\(Int(Double(saved) / max(1, days))) a day), closed \(ends) times, \(wakes) wakes
            covered \(percent(coveredShare)) of owed moving time, worst run \(percent(worstCovered)) (seed \(worstSeed)), \
        fresh \(percent(freshShare)), longest gap while owed \(longestGap) s
            of all moving time, closed app or not: \(percent(seenShare)) seen
            recovery median \(whole(recoveries, 0.5)) s, 95% \(whole(recoveries, 0.95)) s, worst \(Int(recoveries.max() ?? 0)) s of \(recoveries.count), never \(unrecovered); \
        launch to point 95% \(whole(launchToPoint, 0.95)) s of \(launchToPoint.count); after closing median \(whole(afterClosing, 0.5)) s, 95% \(whole(afterClosing, 0.95)) s of \(afterClosing.count)
            label right \(percent(rightShare)), wheels or feet \(percent(wheelShare)), false trips \(String(format: "%.3f", Double(falseTrips) / perDay)) a day, \(Int(falseMetres / perDay)) m a day
            distance off by median \(percent(Self.part(distanceErrors, 0.5))), 95% \(percent(Self.part(distanceErrors, 0.95))) over \(distanceErrors.count) days; resting place within \(whole(restingErrors, 0.95)) m in 95%
            precise points off by median \(whole(preciseErrors, 0.5)) m, 95% \(whole(preciseErrors, 0.95)) m, over 200 m off \(percent(farOffShare))
        """
    }
}

extension SimulationScore {
    @MainActor
    init(_ phone: SimulatedPhone, rows: [CaptureSampleEnvelope], seed: UInt64) {
        let log = phone.log, moments = phone.days.moments, count = moments.count
        runs = 1
        days = Double(count) / 86_400
        saved = rows.count
        wakes = log.wakes
        launches = log.launches.count
        ends = log.ends.count
        usesMotion = phone.startedWithMotion

        // When each point was saved and when its fix was taken, on the true clock.
        var savedAt: [Int] = [], takenAt: [Int] = [], shift = 0
        for row in rows {
            let received = row.sample.tracking?.receivedAt ?? row.sample.observedAt
            let base = received.timeIntervalSince(phone.time.start)
            while shift + 1 < log.shifts.count {
                let second = base - log.shifts[shift].total
                guard second < Double(savedAt.last ?? 0) - 1 || second >= Double(log.shifts[shift + 1].second) else { break }
                shift += 1
            }
            let second = max(savedAt.last ?? 0, min(count - 1, max(0, Int(base - log.shifts[shift].total))))
            savedAt.append(second)
            takenAt.append(min(count - 1, max(0, second - Int(max(0, received.timeIntervalSince(row.sample.observedAt))))))
        }

        // How far off the points are that the app calls precise
        for (index, row) in rows.enumerated() where row.sample.tracking?.quality == .precise {
            let moment = moments[takenAt[index]]
            let truth = phone.days.coordinate(Double(moment.x), Double(moment.y))
            let error = truth.distance(to: TrackCoordinate(latitude: row.sample.latitude, longitude: row.sample.longitude))
            preciseErrors.append(error)
            if error > 200 { notes.append("seed \(seed) \(Self.clock(takenAt[index])): precise point \(Int(error)) m off, \(moment.place)") }
        }

        // Order, repeats and losses
        var ids = Set<UUID>(), prints = Set<RouteSampleFingerprint>()
        for (index, row) in rows.enumerated() {
            if !ids.insert(row.sample.id).inserted || !prints.insert(row.sample.fingerprint).inserted { repeated += 1 }
            if index > 0, row.sample.observedAt <= rows[index - 1].sample.observedAt { outOfOrder += 1 }
        }
        lost = max(0, log.claimed - rows.count)
        if let stop = log.stopSecond { afterStop = savedAt.filter { $0 > stop + 5 }.count }

        // Coverage and age
        var near = [Bool](repeating: false, count: count)
        for second in takenAt { for index in max(0, second - 60)...min(count - 1, second + 60) { near[index] = true } }
        var next = 0, last = -1_000_000, gap = 0
        for second in 0..<count {
            while next < savedAt.count, savedAt[next] <= second {
                last = max(last, takenAt[next])
                next += 1
            }
            guard moments[second].isTravelling else { gap = 0; continue }
            moving += 1
            if near[second] { movingSeen += 1 }
            if !log.alive[second] { movingClosed += 1 }
            guard log.owed[second] else { gap = 0; continue }
            owedMoving += 1
            if near[second] { covered += 1 }
            if second - last <= 60 { fresh += 1; gap = 0 } else { gap += 1; longestGap = max(longestGap, gap + 60) }
        }
        var hole = 0
        for second in 0...count {
            if second < count, moments[second].isTravelling, log.owed[second], !near[second] { hole += 1; continue }
            if hole >= 30 {
                let before = moments[second - 1]
                notes.append("seed \(seed) \(Self.clock(second - hole)): \(hole) s of \(before.movement) missed, \(before.place)")
            }
            hole = 0
        }
        worstCovered = coveredShare
        worstSeed = seed

        func nextSave(from second: Int) -> Int? {
            var low = 0, high = savedAt.count
            while low < high {
                let middle = (low + high) / 2
                if savedAt[middle] < second { low = middle + 1 } else { high = middle }
            }
            return low < savedAt.count ? savedAt[low] : nil
        }

        // Coming back
        for chance in log.chances {
            let isWake = chance.what.hasPrefix("wake"), second = chance.second
            guard second < count, !isWake || moments[second].isTravelling else { continue }
            let until = nextSave(from: second) ?? count
            // Only time on the move counts here. At rest the last saved place is still right, and `restingErrors` checks it.
            var owedSeconds = 0, owedAtAll = 0, isCut = false
            for index in second..<until where log.owed[index] || !log.alive[index] {
                if log.owed[index] { owedAtAll += 1 }
                if log.owed[index], moments[index].isTravelling { owedSeconds += 1 }
                if !log.alive[index], index > second { isCut = true; break }
            }
            guard until > second || !savedAt.isEmpty else { continue }
            if until == count || isCut {
                if owedSeconds > Int(PassMarks.recoveryWorst) { unrecovered += 1 }
                continue
            }
            recoveries.append(Double(owedSeconds))
            if ["launch: leftArea", "launch: significantChange", "launch: visit"].contains(chance.what), log.owed[second] {
                launchToPoint.append(Double(owedAtAll))
            }
        }
        for end in log.ends {
            let from = moments[min(end, count - 1)]
            guard let away = (end..<count).first(where: { second in
                let here = moments[second]
                return hypot(here.x - from.x, here.y - from.y) >= 500 && SimulatedReceiver.hasSignal(here.place)
            }), log.wakeable[end...away].allSatisfy({ $0 }) else { continue }
            guard let save = nextSave(from: end + 1) else {
                if count - away > 1800 { unrecovered += 1 }
                continue
            }
            afterClosing.append(Double(max(0, save - away)))
        }

        // While resting
        var still = 0, latest = -1
        next = 0
        for second in 0..<count {
            while next < savedAt.count, savedAt[next] <= second { latest = next; next += 1 }
            still = moments[second].isTravelling ? 0 : still + 1
            guard still >= 900, second % 600 == 0, log.owed[second], latest >= 0 else { continue }
            let sample = rows[latest].sample
            let truth = phone.days.coordinate(Double(moments[second].x), Double(moments[second].y))
            restingErrors.append(truth.distance(to: TrackCoordinate(latitude: sample.latitude, longitude: sample.longitude)))
        }

        guard log.shifts.count == 1 else { return }
        for day in 0..<(count / 86_400) { judge(day, phone, rows, log) }
    }

    /// Compares one day of the activity history with what the person really did.
    @MainActor
    private mutating func judge(_ day: Int, _ phone: SimulatedPhone, _ rows: [CaptureSampleEnvelope], _ log: SimulatedPhone.Log) {
        let moments = phone.days.moments, from = day * 86_400, to = from + 86_400
        let interval = DateInterval(start: phone.time.start.addingTimeInterval(Double(from)), duration: 86_400)
        let first = rows.firstIndex { $0.sample.observedAt >= interval.start } ?? rows.count
        let last = rows.firstIndex { $0.sample.observedAt >= interval.end } ?? rows.count
        let samples = Array(rows[max(0, first - 1)..<min(rows.count, last + 1)])
        guard !samples.isEmpty else { return }
        let timeline = DayTimeline(samples: samples, in: interval, isOpen: false)
        timelineDays += 1
        func second(_ date: Date) -> Int { min(to - 1, max(from, Int(date.timeIntervalSince(phone.time.start)))) }

        var shown = [DayItem?](repeating: nil, count: 1440)
        for item in timeline.items {
            let start = second(item.start), end = second(item.end)
            for minute in ((start - from + 29) / 60)..<max((start - from + 29) / 60, min(1440, (end - from + 30) / 60)) { shown[minute] = item }
            guard case .trip(let trip) = item else { continue }
            if !(max(from, start - 120)...min(to - 1, end + 120)).contains(where: { moments[$0].isTravelling }) {
                falseTrips += 1
                notes.append("seed \(worstSeed) \(Self.clock(start)): made-up \(trip.mode) trip of \(Int(trip.distance)) m in \(end - start) s, \(moments[start].place)")
                falseMetres += trip.distance
            }
            // A trip may bridge a time without the app, but then it has to say so.
            let closed = (start...end).reduce(0) { $0 + (log.alive[$1] ? 0 : 1) }
            if closed > 900, trip.unrecordedTime < Double(closed) * 0.5 { invented += 1 }
        }
        var mixUp: (label: String, minute: Int, count: Int) = ("", 0, 0)
        func close() {
            guard mixUp.count >= 3 else { return }
            notes.append("seed \(worstSeed) \(Self.clock(from + mixUp.minute * 60)): \(mixUp.label) for \(mixUp.count) min")
        }
        defer { close() }
        for minute in 0..<1440 {
            let truth = moments[from + minute * 60 + 30]
            guard truth.isTravelling, log.owed[from + minute * 60 + 30] else { continue }
            let mode: TravelMode? = if case .trip(let trip)? = shown[minute] { trip.mode } else { nil }
            let wanted: TravelMode = switch truth.movement {
            case .automotive: .vehicle
            case .cycling: .cycling
            case .running: .running
            default: .walking
            }
            minutes += 1
            if mode == wanted { right += 1 } else {
                let label = mode?.rawValue ?? (shown[minute].map { if case .stay = $0 { "a stop" } else { "a gap" } } ?? "nothing")
                let text = "\(wanted.rawValue) shown as \(label)"
                confused[text, default: 0] += 1
                if mixUp.label == text, minute - mixUp.minute - mixUp.count <= 2 { mixUp.count = minute - mixUp.minute + 1 }
                else {
                    close()
                    mixUp = (text, minute, 1)
                }
            }
            if wanted != .cycling, let mode, mode != .cycling, mode != .unknown {
                wheelMinutes += 1
                if (wanted == .vehicle) == (mode == .vehicle || mode == .flight) { wheelRight += 1 }
            }
        }
        let travelled = (from..<to).reduce(0.0) { $0 + (moments[$1].isTravelling ? Double(moments[$1].speed) : 0) }
        let isWhole = (from..<to).allSatisfy { log.owed[$0] || (log.alive[$0] && !SimulatedReceiver.hasSignal(moments[$0].place)) }
        if isWhole, travelled > 1000 {
            let error = abs(timeline.totals.distance - travelled) / travelled
            distanceErrors.append(error)
            if error > 0.1 {
                notes.append("seed \(worstSeed) \(Self.clock(from)): \(Int(timeline.totals.distance)) m shown, \(Int(travelled)) m travelled")
            }
        }
    }
}
