import Foundation

/// Not a real SHA-256. The simulation only needs different commands to get different fingerprints.
public enum SHA256 {
    public static func hash(data: Data) -> [UInt8] {
        var a: UInt64 = 0xcbf2_9ce4_8422_2325, b: UInt64 = 0x9E37_79B9_7F4A_7C15
        for byte in data {
            a = (a ^ UInt64(byte)) &* 0x100_0000_01b3
            b = (b &+ UInt64(byte)) &* 0xBF58_476D_1CE4_E5B9
        }
        return [a, b, a ^ b, a &+ b].flatMap { value in (0..<8).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } }
    }
}
