import SwiftUI

/// The small person who stands, walks or rides at the end of the day's ground.
/// Their feet, or the wheels, are at the bottom of the drawing.
enum Figure: CaseIterable, Sendable {
    case walking, running, standing, cycling, car

    init(_ way: DayLine.Way) {
        self = switch way {
        case .walking: .walking
        case .running: .running
        case .cycling: .cycling
        case .driving: .car
        case .still, .unknown: .standing
        }
    }

    var size: CGSize {
        switch self {
        case .walking: CGSize(width: 39.9, height: 74)
        case .running: CGSize(width: 46.3, height: 74)
        case .standing: CGSize(width: 28.8, height: 74)
        case .cycling: CGSize(width: 67.3, height: 74)
        case .car: CGSize(width: 94.4, height: 50)
        }
    }

    /// How far the figure begins from the right edge of the screen.
    /// Those on foot stand over the word Now, those on wheels end at the text margin.
    var inset: CGFloat {
        switch self {
        case .walking: 66
        case .running: 69.1
        case .standing: 60.4
        case .cycling: 83.3
        case .car: 110.1
        }
    }

    /// Someone who stands has the day's line under their feet.
    var lift: CGFloat { self == .standing ? 1.2 : 0 }

    fileprivate var outlines: (person: Path, ink: Path) {
        switch self {
        case .walking: Self.walkingPaths
        case .running: Self.runningPaths
        case .standing: Self.standingPaths
        case .cycling: Self.cyclingPaths
        case .car: Self.carPaths
        }
    }

    // Each outline is read once, the first time it is needed.
    private static let walkingPaths = (Path(outline: FigureOutlines.walkingPerson), Path(outline: FigureOutlines.walkingInk))
    private static let runningPaths = (Path(outline: FigureOutlines.runningPerson), Path(outline: FigureOutlines.runningInk))
    private static let standingPaths = (Path(outline: FigureOutlines.standingPerson), Path(outline: FigureOutlines.standingInk))
    private static let cyclingPaths = (Path(outline: FigureOutlines.cyclingPerson), Path(outline: FigureOutlines.cyclingInk))
    private static let carPaths = (Path(outline: FigureOutlines.carPerson), Path(outline: FigureOutlines.carInk))

    /// Reads every outline ahead of time, so that opening a person never has to.
    static func prepare() { for figure in allCases { _ = figure.outlines } }
}

struct FigureView: View {
    let figure: Figure
    let person: Color
    let ink: Color

    var body: some View {
        let outlines = figure.outlines
        ZStack {
            Outline(path: outlines.person).fill(person, style: FillStyle(eoFill: true))
            Outline(path: outlines.ink).fill(ink, style: FillStyle(eoFill: true))
        }
        .frame(width: figure.size.width, height: figure.size.height)
        .accessibilityHidden(true)
    }

    private struct Outline: Shape {
        let path: Path
        func path(in rect: CGRect) -> Path { path }
    }
}

extension Path {
    /// Reads the letters and numbers of a drawing's outline. It knows moves, lines, curves and closing, all from the top left.
    init(outline: String) {
        self.init()
        var numbers: [CGFloat] = [], command: Character = "M", word = ""
        var here = CGPoint.zero

        func number() {
            if let value = Double(word) { numbers.append(CGFloat(value)) }
            word = ""
        }
        func draw(into path: inout Path) {
            var index = 0
            func take() -> CGFloat { defer { index += 1 }; return numbers[index] }
            func point() -> CGPoint { let x = take(); return CGPoint(x: x, y: take()) }
            let length = switch command { case "C": 6; case "H", "V": 1; case "Z": 0; default: 2 }
            guard length > 0 else { path.closeSubpath(); return }
            while index + length <= numbers.count {
                switch command {
                case "M" where index == 0: here = point(); path.move(to: here)
                case "H": here.x = take(); path.addLine(to: here)
                case "V": here.y = take(); path.addLine(to: here)
                case "C":
                    let first = point(), second = point()
                    here = point()
                    path.addCurve(to: here, control1: first, control2: second)
                default: here = point(); path.addLine(to: here)
                }
            }
        }

        var hasBegun = false
        for letter in outline {
            if letter.isLetter {
                number()
                if hasBegun { draw(into: &self) }
                (command, hasBegun) = (letter, true)
                numbers.removeAll(keepingCapacity: true)
            } else if letter == "-", !word.isEmpty {
                number()
                word = "-"
            } else if letter == " " || letter == "," {
                number()
            } else {
                word.append(letter)
            }
        }
        number()
        if hasBegun { draw(into: &self) }
    }
}
