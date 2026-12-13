import SwiftUI

enum Era: Int, CaseIterable, Identifiable {
    case seventies = 1970, eighties = 1980, nineties = 1990
    case aughts = 2000, tens = 2010, twenties = 2020

    var id: Int { rawValue }
    var decade: String { "\(rawValue)s" }

    var name: String {
        switch self {
        case .seventies: "Turntable"
        case .eighties: "Pocket Cassette"
        case .nineties: "Disc Player"
        case .aughts: "Pocket MP3"
        case .tens: "Studio Glass"
        case .twenties: "Pulse"
        }
    }

    var symbol: String {
        switch self {
        case .seventies: "record.circle"
        case .eighties: "play.rectangle"
        case .nineties: "opticaldisc"
        case .aughts: "ipod"
        case .tens: "waveform"
        case .twenties: "circle.hexagongrid.fill"
        }
    }

    var accent: Color {
        switch self {
        case .seventies: Color(red: 1, green: 0.67, blue: 0.34)
        case .eighties: Color(red: 0.83, green: 1, blue: 0.40)
        case .nineties: Color(red: 0.46, green: 0.87, blue: 1)
        case .aughts: Color(red: 1, green: 0.54, blue: 0.70)
        case .tens: Color(red: 0.73, green: 0.64, blue: 1)
        case .twenties: Color(red: 0.43, green: 1, blue: 0.75)
        }
    }

}
