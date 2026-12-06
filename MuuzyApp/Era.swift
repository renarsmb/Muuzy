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

    var years: ClosedRange<Int> {
        rawValue...min(rawValue + 9, Calendar.current.component(.year, from: .now))
    }
}

struct EraTrack: Identifiable {
    let title: String
    let artist: String
    let year: Int
    var id: String { "\(year)-\(title)" }

    var spotifyURL: URL? {
        Self.spotifySearchURL(for: "\(title) \(artist)")
    }

    static func spotifySearchURL(for query: String) -> URL? {
        guard let encoded = query.addingPercentEncoding(
            withAllowedCharacters: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        ) else { return nil }

        return URL(string: "https://open.spotify.com/search/\(encoded)")
    }

    // Curated examples by original release year.
    static let picks: [Self] = [
        .init(title: "Bohemian Rhapsody", artist: "Queen", year: 1975),
        .init(title: "Dreams", artist: "Fleetwood Mac", year: 1977),
        .init(title: "I Will Survive", artist: "Gloria Gaynor", year: 1978),
        .init(title: "Billie Jean", artist: "Michael Jackson", year: 1982),
        .init(title: "Girls Just Want to Have Fun", artist: "Cyndi Lauper", year: 1983),
        .init(title: "Take On Me", artist: "a-ha", year: 1985),
        .init(title: "Running Up That Hill", artist: "Kate Bush", year: 1985),
        .init(title: "Sweet Child O’ Mine", artist: "Guns N’ Roses", year: 1987),
        .init(title: "Smells Like Teen Spirit", artist: "Nirvana", year: 1991),
        .init(title: "Waterfalls", artist: "TLC", year: 1995),
        .init(title: "No Scrubs", artist: "TLC", year: 1999),
        .init(title: "Hey Ya!", artist: "Outkast", year: 2003),
        .init(title: "Since U Been Gone", artist: "Kelly Clarkson", year: 2004),
        .init(title: "Paper Planes", artist: "M.I.A.", year: 2007),
        .init(title: "Rolling in the Deep", artist: "Adele", year: 2010),
        .init(title: "Headlines", artist: "Drake", year: 2011),
        .init(title: "Get Lucky", artist: "Daft Punk", year: 2013),
        .init(title: "bad guy", artist: "Billie Eilish", year: 2019),
        .init(title: "good 4 u", artist: "Olivia Rodrigo", year: 2021),
        .init(title: "As It Was", artist: "Harry Styles", year: 2022),
        .init(title: "Espresso", artist: "Sabrina Carpenter", year: 2024)
    ]
}
