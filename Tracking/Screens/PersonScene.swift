import SwiftUI

/// What a person's panel says about them. Every line is known to fit before any of it is drawn.
struct PersonWords: Equatable {
    var battery: Int?
    /// The place, or what stands in for it.
    let title: String
    var second: String?
    var state = ""
    /// The state as someone would say it.
    var spoken = ""
    /// Nobody can say that this is how things are now.
    var isOld = false
    var isLive = false

    var batteryText: String? { battery.map { isOld ? "\($0)% then" : "\($0)%" } }
    var batteryIsLow: Bool { isOld || (battery ?? 100) < 10 }

    @MainActor
    init(_ person: Person, journal: DayJournal?, places: [SavedPlace], roads: RoadNames, you: DayJournal.Point?, now: Date) {
        let zone = person.timeZone
        guard person.sharing != .paused else {
            title = person.pausedAt.map { "Paused since \(Words.recent($0, now: now, zone))" } ?? "Sharing paused"
            second = person.isYou ? "Nobody can see where you are." : "Only \(person.name) can turn it back on."
            return
        }
        guard let position = person.position else {
            title = "No location yet"
            second = "It appears once \(person.isYou ? "your" : "their") phone shares it."
            return
        }
        battery = person.batteryPercent
        // Someone passing through a saved place is on its road, as the list says too.
        let saved = person.movement.now != nil && person.isLive(now: now) ? nil : places.first { $0.contains(position.point) }?.name
        let away = person.isYou ? nil : you.map { position.point.meters(to: $0) }
        func place(_ words: String, _ spoken: String) {
            state = [words, away.map(Self.away)].compactMap { $0 }.joined(separator: ", ")
            self.spoken = [spoken, away.map(Words.spokenAway)].compactMap { $0 }.joined(separator: ", ")
        }
        guard person.isLive(now: now) else {
            title = saved ?? roads.near(position.point)
            isOld = true
            let isToday = person.calendar.isDate(position.seenAt, inSameDayAs: now)
            let words = "Last seen \(isToday ? "at \(Words.recent(position.seenAt, now: now, zone))" : Words.day(position.seenAt, zone))"
            place(words, words.lowercased())
            return
        }
        isLive = true
        let address = roads.address(of: person, at: position.point, you: you)
        // A single line is a street at best, as in a list of a day.
        title = saved ?? address.map { $0.second == nil ? "Near \($0.title)" : $0.title } ?? roads.near(position.point)
        second = saved == nil ? address?.second : address?.title
        let last = journal?.entries.last
        if let word = person.movement.now {
            if case .journey(let journey)? = last?.kind, journey.movement == person.movement, let start = last?.start {
                let time = now.timeIntervalSince(start)
                place("\(word) for \(Words.duration(time))", "\(word.lowercased()) for \(Words.spoken(time))")
            } else {
                place(word, word.lowercased())
            }
        } else if let last, case .stop = last.kind {
            let isKnown = last.start.timeIntervalSince(person.calendar.startOfDay(for: now)) > 60
            let words = isKnown ? "Still since \(Words.recent(last.start, now: now, zone))" : "Here all day"
            place(words, words.lowercased())
        } else {
            place(person.movement == .stationary ? "Still" : "Sharing now", person.movement == .stationary ? "still" : "sharing now")
        }
    }

    private static func away(_ meters: Double) -> String { meters < 50 ? "nearby" : "\(Words.away(meters)) away" }
}

/// Where everything in the scene stands, for one person, one width and one size of text.
struct ScenePlan: Equatable {
    let scale: CGFloat
    let width: CGFloat
    let placeLines: CGFloat
    /// The height of the whole scene.
    let height: CGFloat
    let ground: DayGround.Frame

    static let margin: CGFloat = 16

    var name: CGFloat { 34 * scale }
    var place: CGFloat { 22 * scale }
    var line: CGFloat { 20 * scale }

    static func rise(isYou: Bool) -> CGFloat { isYou ? 24 : 40 }

    /// `stands` is how far the figure is above the place where the day began.
    @MainActor
    init(_ words: PersonWords, isYou: Bool, figure: Figure, stands: CGFloat, width: CGFloat, scale: CGFloat) {
        self.scale = scale
        self.width = width
        func size(_ text: String, _ points: CGFloat, _ weight: CGFloat, within: CGFloat = .infinity) -> CGSize {
            (text as NSString).boundingRect(with: CGSize(width: within, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin],
                                            attributes: [.font: Inter.font(points * scale, weight)], context: nil).size
        }
        let room = width - 2 * Self.margin
        let one = size(words.title, 17, 600)
        placeLines = one.width > room ? 2 : 1

        // Everything that could run into the figure, from the top down.
        var lines: [(right: CGFloat, bottom: CGFloat)] = []
        var y = Self.margin + 34 * scale + 4
        for index in 0..<Int(placeLines) {
            y += 22 * scale
            let right = placeLines == 1 ? one.width : index == 0 ? room : min(room, one.width - room)
            lines.append((Self.margin + right, y))
        }
        if let second = words.second { y += 20 * scale; lines.append((Self.margin + min(room, size(second, 15, 400).width), y)) }
        if !words.state.isEmpty { y += 2 + 20 * scale; lines.append((Self.margin + 15 * scale + min(room, size(words.state, 15, 400).width), y)) }

        let rise = Self.rise(isYou: isYou)
        // Yours is lower, so that the switch for sharing has room under it.
        var base = isYou ? 168 * scale : 222
        // The words stay above the figure or beside it, and above the highest ground.
        let head = base - stands - figure.size.height - figure.lift, side = width - figure.inset - 12
        // A line has four points of air under its letters. Eight is enough for a line not to rest on a head.
        let missing = max(lines.filter { $0.right > side }.map { $0.bottom + 4 - head }.max() ?? 0, y + 8 - (base - rise))
        if missing > 0 { base += (missing / 4).rounded(.up) * 4 }
        ground = DayGround.Frame(width: width, base: base.rounded(), rise: rise)
        height = base.rounded() + (5 + 50 * scale).rounded()
    }
}

/// Someone in their own color, standing at the end of the ground they covered today.
struct PersonScene: View, Equatable {
    let name: String
    let look: Int
    let words: PersonWords
    let plan: ScenePlan
    let picture: GroundPicture
    /// Nil where nobody stands, as with someone who paused.
    let figure: Figure?
    /// False for a moment while the scene opens, when the figure is still small.
    var isUp = true

    /// How high the ground is when the scene begins to open. The figure's feet are on it all the way up.
    private static let low: CGFloat = 0.5

    var body: some View {
        let color = PersonColor.all[look % PersonColor.all.count]
        ZStack(alignment: .topLeading) {
            color.sky
            GroundView(picture: picture, color: color)
                .scaleEffect(x: 1, y: isUp ? 1 : Self.low, anchor: .bottom)
            GroundWords(picture: picture).opacity(isUp ? 1 : 0)
            stander(color).offset(y: isUp ? 0 : (1 - Self.low) * (plan.height - picture.ground.level))
            SceneWords(name: name, words: words, plan: plan)
        }
        .frame(width: plan.width, height: plan.height, alignment: .topLeading)
        .clipped()
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isHeader)
        .accessibilityLabel(spoken)
    }

    @ViewBuilder private func stander(_ color: PersonColor) -> some View {
        if case .paused = picture.ground.end {
            PauseSign(color: color).position(x: picture.ground.frame.now, y: picture.ground.level - 21)
        } else if let figure, let stand = picture.stand(figure, on: nil) {
            // Where someone was last is a pale shape, because they may be anywhere by now.
            let isPale = words.isOld
            FigureView(figure: stand.figure, person: isPale ? color.mid : color.ink, ink: isPale ? color.mid : .ink)
                .scaleEffect(isUp ? 1 : 0.6, anchor: .bottom)
                .offset(x: stand.left, y: stand.feet - stand.figure.size.height - stand.figure.lift)
        }
    }

    private var spoken: String {
        let place = words.isLive || words.isOld ? [words.spoken, words.title, words.second] : [words.title, words.second]
        return ([name] + place + [words.battery.map { "battery \($0) percent\(words.isOld ? " then" : "")" }])
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// Stands at Now in place of someone who doesn't share where they are.
struct PauseSign: View {
    let color: PersonColor

    var body: some View {
        HStack(spacing: 7) {
            ForEach(0..<2, id: \.self) { _ in RoundedRectangle(cornerRadius: 3.5).fill(color.ink).frame(width: 7, height: 24) }
        }
    }
}

/// The name, the battery, the place and what someone is doing there.
private struct SceneWords: View {
    let name: String
    let words: PersonWords
    let plan: ScenePlan

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text(name).inter(28, 700, line: 34, tracking: -0.56).truncationMode(.tail)
                if let text = words.batteryText, let battery = words.battery {
                    HStack(spacing: 6) {
                        BatterySymbol(percent: battery, color: words.batteryIsLow ? .warning : .second, scale: plan.scale)
                        Text(text).inter(15, 400, words.batteryIsLow ? .warning : .second, line: 20).fixedSize()
                    }
                    .offset(y: 3)
                }
            }
            // The close button is above the end of the line.
            .frame(maxWidth: plan.width - 64 - ScenePlan.margin, alignment: .leading)
            Text(words.title).inter(17, 600, line: 22, wraps: true).lineLimit(2).padding(.top, 4)
            if let second = words.second { Text(second).inter(15, 400, .second, line: 20).padding(.top, words.state.isEmpty ? 2 : 0) }
            if !words.state.isEmpty {
                HStack(spacing: 7) {
                    if words.isLive { Circle().fill(Color(hex: 0x31AD69)).frame(width: 8 * min(1.25, plan.scale), height: 8 * min(1.25, plan.scale)) }
                    Text(words.state).inter(15, 400, words.isOld ? .warning : .second, line: 20)
                }
                .padding(.top, 2)
            }
        }
        .padding(.top, ScenePlan.margin)
        .padding(.horizontal, ScenePlan.margin)
    }
}

struct BatterySymbol: View {
    let percent: Int
    let color: Color
    var scale: CGFloat = 1

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 3.2).strokeBorder(color, lineWidth: 1.3).frame(width: 22, height: 12)
            RoundedRectangle(cornerRadius: 1).fill(color).frame(width: max(2.2, 16.4 * CGFloat(percent) / 100), height: 6.4).offset(x: 2.8, y: 2.8)
            UnevenRoundedRectangle(bottomTrailingRadius: 1.2, topTrailingRadius: 1.2).fill(color).frame(width: 1.5, height: 4).offset(x: 23.2, y: 4)
        }
        .frame(width: 25, height: 12, alignment: .topLeading)
        .scaleEffect(scale, anchor: .topLeading)
        .frame(width: 25 * scale, height: 12 * scale, alignment: .topLeading)
    }
}
