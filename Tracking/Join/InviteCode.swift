import Foundation

/// Eight letters and digits that let someone into a group, as they are being typed or pasted.
/// The server makes them from an alphabet without I, L, O and U, so those can only be something else that was misread.
struct InviteCode: Equatable, Sendable {
    static let length = 8
    static let alphabet = Set("0123456789ABCDEFGHJKMNPQRSTVWXYZ")

    /// What counts so far, at most eight, in capitals.
    private(set) var letters = ""

    init() {}

    /// What a field holds after every change, typed or pasted. Spaces, dashes and everything no code can have are left out.
    init(field text: String) {
        let some = text.compactMap(Self.letter)
        // Nobody types much more than a code, so this came from somewhere else. The first letters of a sentence are no code.
        if some.count > Self.length, let found = InviteCode(pasted: text) { self = found }
        else if some.count <= 2 * Self.length { letters = String(some.prefix(Self.length)) }
    }

    /// The code in whatever was copied: a code alone, or a whole message with one in it. Nil when there is none.
    init?(pasted text: String) {
        let text = Self.plain(text), isMixed = text.contains(where: \.isLowercase)
        // Every word with where it begins. A dash inside one is only there to make a code easier to read.
        let words = text.split { !($0.isASCII && ($0.isLetter || $0.isNumber)) && !Self.dashes.contains($0) }
            .map { (start: $0.startIndex, letters: $0.filter { !Self.dashes.contains($0) }) }.filter { !$0.letters.isEmpty }
        // Alone, whatever could be a code is one.
        if let alone = Self.code(words.map { $0.letters }.joined()) { letters = alone; return }

        var best: (code: String, trust: Int)?
        for (index, word) in words.enumerated() {
            var written = word.letters, isOne = true
            if written.count == 4, index + 1 < words.count, words[index + 1].letters.count == 4 {
                written += words[index + 1].letters
                isOne = false
            }
            guard let code = Self.code(written) else { continue }
            // In a message most words of eight letters are words, eight digits are a phone number, and "Call 0171" is the start of one.
            let hasDigit = written.contains(where: \.isNumber), isLoud = isMixed && !written.contains(where: \.isLowercase)
            let isNamed = Self.isNamed(text[..<word.start])
            guard written.contains(where: \.isLetter), isLoud || hasDigit && (isOne || isNamed) || isNamed && !isMixed else { continue }
            let trust = (isNamed ? 4 : 0) + (hasDigit ? 2 : 0) + (isLoud ? 1 : 0)
            // The last of the best ones, because a message names the group first and the code after it.
            if trust >= best?.trust ?? 0 { best = (code, trust) }
        }
        guard let best else { return nil }
        letters = best.code
    }

    /// Puts one letter at a place, over the one that stands there. False for what no code can have.
    mutating func put(_ typed: Character, at place: Int) -> Bool {
        guard place < Self.length, let letter = Self.letter(typed) else { return false }
        var all = Array(letters)
        if place < all.count { all[place] = letter } else { all.append(letter) }
        letters = String(all)
        return true
    }

    /// Takes away the letter before a place. Those after it move up.
    mutating func remove(before place: Int) {
        var all = Array(letters)
        guard all.indices.contains(place - 1) else { return }
        all.remove(at: place - 1)
        letters = String(all)
    }

    var isComplete: Bool { letters.count == Self.length }
    /// What goes to the server.
    var code: String? { isComplete ? letters : nil }
    /// "ABCD 2345"
    var spaced: String { letters.count > 4 ? "\(letters.prefix(4)) \(letters.dropFirst(4))" : letters }
    /// One for each of the eight places on the line. Nil where nothing stands yet.
    var places: [Character?] { letters.map { Optional($0) } + [Character?](repeating: nil, count: Self.length - letters.count) }
    /// For a screen reader: "K, E, E, P, 2. 5 of 8 filled"
    var spoken: String {
        guard !letters.isEmpty else { return "Empty, \(Self.length) letters and numbers" }
        let read = Self.spelled(letters)
        return isComplete ? read : "\(read). \(letters.count) of \(Self.length) filled"
    }

    /// One letter after the other: "K, E, E, P, 2, 4, 6, 8"
    static func spelled(_ code: String) -> String { code.map(String.init).joined(separator: ", ") }

    /// Under the field after a tap on Paste.
    static let nothingPasted = "There is no code in what you copied."

    // MARK: Reading

    private static let dashes: Set<Character> = ["-", "\u{2010}", "\u{2011}", "\u{2012}", "\u{2013}", "\u{2014}", "\u{2212}", "_"]

    /// Whether the words before something say that it is a code: "the code is", "code:"
    private static func isNamed(_ before: Substring) -> Bool {
        let end = before.lowercased().trimmingCharacters(in: CharacterSet.alphanumerics.union([":"]).inverted)
        return [":", "code", "code is"].contains { end.hasSuffix($0) }
    }

    /// An Asian keyboard can write wide letters that look the same.
    private static func plain(_ text: String) -> String { text.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? text }

    /// The letter a code would have here. Nil for everything that can't be part of one.
    private static func letter(_ typed: Character) -> Character? {
        guard let capital = plain(String(typed)).uppercased().first else { return nil }
        let read: Character = switch capital {
        case "O": "0"
        case "I", "L": "1"
        default: capital
        }
        return alphabet.contains(read) ? read : nil
    }

    /// Nil unless there are eight letters and a code can have each of them.
    private static func code(_ written: String) -> String? {
        let letters = written.compactMap { letter($0) }
        return written.count == length && letters.count == length ? String(letters) : nil
    }
}

extension GroupInvite {
    /// "Works until Sun 3 Jan, 9:41", from the time the server gave with the code.
    /// Only the server knows whether a code works. By this iPhone's clock it can only say that its time is over.
    func until(now: Date, zone: TimeZone = .current) -> String {
        // The only comma stands before the time.
        let end = "\(Words.shortDay(expiresAt, zone).replacing(",", with: "")), \(Words.time(expiresAt, zone))"
        return expiresAt > now ? "Works until \(end)" : "Worked until \(end)"
    }

    /// Whether it is still worth showing someone.
    func isOver(now: Date) -> Bool { expiresAt <= now }
}
