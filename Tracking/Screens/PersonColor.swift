import SwiftUI

/// One person's color in the four strengths it is used in, the same wherever they appear.
struct PersonColor: Equatable {
    /// Behind a whole panel about them.
    let sky: Color
    /// The ground they stand on.
    let mid: Color
    /// Words, lines and badges. Dark enough to read on white.
    let ink: Color
    /// Behind their initial.
    let avatar: Color
    /// The ground under a chosen part of a day.
    let lit: Color
    /// The line of everything that isn't chosen.
    let faint: Color

    /// What the server gives people. The last color is only ever yours.
    static let all = [
        PersonColor(0xEAF4EE, 0xA9D0BA, 0x23614A, 0xCFE6D8), PersonColor(0xEAF0FA, 0xAEC3EA, 0x2F4F8C, 0xCFDBF1),
        PersonColor(0xFBEDE6, 0xEFB9A2, 0x9A4223, 0xF6D6C6), PersonColor(0xFAF4DD, 0xE6D28A, 0x71590F, 0xF0E3B8),
        PersonColor(0xF3EEFA, 0xC6B5E6, 0x5B4391, 0xDDD3F0), PersonColor(0xE8F4F6, 0xA6D0D9, 0x1F5F6E, 0xCBE5EA),
    ]
    static let yours = all.count - 1
    static let your = all[yours]
    /// Everyone but you.
    static let others = 0..<yours

    private init(_ sky: UInt32, _ mid: UInt32, _ ink: UInt32, _ avatar: UInt32) {
        self.sky = Color(hex: sky)
        self.mid = Color(hex: mid)
        self.ink = Color(hex: ink)
        self.avatar = Color(hex: avatar)
        lit = self.mid.mix(with: self.ink, by: 0.3, in: .device)
        faint = self.mid.mix(with: self.ink, by: 0.34, in: .device)
    }
}

/// How someone is drawn until they have a photo.
struct Likeness: Hashable, Sendable {
    let initial: String
    let look: Int

    init(_ name: String, look: Int) {
        initial = name.trimmingCharacters(in: .whitespaces).first.map { String($0).uppercased() } ?? "?"
        self.look = look
    }

    var color: PersonColor { PersonColor.all[look % PersonColor.all.count] }
}

extension Person {
    /// You are called You, but your face has your own initial.
    var likeness: Likeness { Likeness(ownName ?? name, look: look) }
    var color: PersonColor { likeness.color }
}

extension PeopleSource {
    var yourLikeness: Likeness { Likeness(account?.name ?? "You", look: PersonColor.yours) }
}
