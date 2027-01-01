import CoreLocation

/// Where someone is, in the one or two lines a letter would have. Never the country: everyone here knows it.
struct Address: Hashable, Sendable {
    /// The place's own name, or the street and the number.
    let title: String
    /// The postcode and the town, or the street when the place has a name of its own.
    var second: String?
    /// The part of town, short enough to write under a stop.
    var area: String?
    var town: String?

    init(title: String, second: String? = nil, area: String? = nil, town: String? = nil) {
        self.title = title
        self.second = second
        self.area = area
        self.town = town
    }

    init?(_ place: CLPlacemark) {
        let street = place.thoroughfare.map { Self.join($0, place.subThoroughfare, in: place.isoCountryCode) }
        // Apple repeats the street and the number as the name of most houses.
        let own = place.areasOfInterest?.first
        guard let title = own ?? street ?? place.subLocality ?? place.locality else { return nil }
        let town = [place.postalCode, place.locality].compactMap { $0 }.joined(separator: " ")
        self.init(title: title, second: own == nil ? (town.isEmpty ? nil : town) : street, area: place.subLocality ?? place.locality, town: place.locality)
    }

    /// The number stays on the line of the street's last word.
    static func join(_ street: String, _ number: String?, in country: String?) -> String {
        guard let number, !number.isEmpty else { return street }
        switch country {
        case "CN", "TW", "HK", "MO", "JP": return street + number
        case "GB", "IE", "US", "CA", "AU", "NZ", "FR", "LU", "ZA", "IN", "SG": return "\(number)\u{A0}\(street)"
        default: return "\(street)\u{A0}\(number)"
        }
    }
}

extension RoadNames {
    /// What a panel writes about someone. On the way there is no house to name, and the town only when it isn't yours.
    func address(of person: Person, at point: DayJournal.Point, you: DayJournal.Point?) -> Address? {
        guard var address = address(near: point) else { return nil }
        guard person.movement.now != nil, isLookedUp(point) else { return address }
        let town = address.town, yours = you.flatMap { self.address(near: $0)?.town }
        address = Address(title: name(near: point) ?? address.title, second: town == yours ? nil : town, area: address.area, town: town)
        return address
    }
}
