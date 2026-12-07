import Foundation

enum RepeatMode: String, CaseIterable, Identifiable {
    case off = "Off"
    case once = "Repeat Once"
    case song = "Repeat Song"
    case playlist = "Repeat Playlist"

    var id: Self { self }

    var symbol: String {
        self == .once || self == .song ? "repeat.1" : "repeat"
    }
}

enum QueuePlacement: String, CaseIterable, Identifiable {
    case next = "Play Next"
    case front = "Add to Front"
    case end = "Add to End"

    var id: Self { self }

    var symbol: String {
        switch self {
        case .next: "text.line.first.and.arrowtriangle.forward"
        case .front: "arrow.up.to.line"
        case .end: "arrow.down.to.line"
        }
    }
}

struct PlaybackQueue {
    struct Entry: Identifiable {
        var id = UUID()
        var song: LocalSong
        var placement: QueuePlacement? = nil
    }

    private(set) var entries: [Entry] = []
    private(set) var index: Int? = nil

    var current: Entry? { index.map { entries[$0] } }
    var upcoming: ArraySlice<Entry> { entries.dropFirst(index.map { $0 + 1 } ?? 0) }

    mutating func setContext(_ context: [Entry], at start: Int) {
        let added = upcoming.filter { $0.placement != nil }
        entries = context
        index = entries.indices.contains(start) ? start : nil
        let priority = added.filter { $0.placement != .end }
        entries.insert(contentsOf: priority, at: index.map { $0 + 1 } ?? 0)
        entries.append(contentsOf: added.filter { $0.placement == .end })
    }

    mutating func add(_ song: LocalSong, at placement: QueuePlacement) {
        insert(Entry(song: song, placement: placement), at: placement)
    }

    mutating func move(_ id: Entry.ID, to placement: QueuePlacement) {
        guard let position = upcoming.firstIndex(where: { $0.id == id }) else { return }
        var entry = entries.remove(at: position)
        entry.placement = placement
        insert(entry, at: placement)
    }

    private mutating func insert(_ entry: Entry, at placement: QueuePlacement) {
        switch placement {
        case .next:
            entries.insert(entry, at: index.map { $0 + 1 } ?? 0)
        case .front:
            let start = index.map { $0 + 1 } ?? 0
            let priorityCount = upcoming.prefix { $0.placement == .next }.count
            entries.insert(entry, at: start + priorityCount)
        case .end:
            entries.append(entry)
        }
    }

    mutating func select(_ position: Int) {
        if entries.indices.contains(position) { index = position }
    }

    mutating func remove(_ id: Entry.ID) {
        if let position = upcoming.firstIndex(where: { $0.id == id }) {
            entries.remove(at: position)
        }
    }

    mutating func updateSong(_ song: LocalSong) {
        for position in entries.indices where entries[position].song.libraryKey == song.libraryKey {
            entries[position].song = song
        }
    }

    mutating func removeSong(_ key: String) {
        if let position = index {
            let removedBefore = entries[..<position].filter { $0.song.libraryKey == key }.count
            let currentRemoved = entries[position].song.libraryKey == key
            let newPosition = position - removedBefore - (currentRemoved ? 1 : 0)
            index = newPosition >= 0 ? newPosition : nil
        }
        entries.removeAll { $0.song.libraryKey == key }
    }

    func position(after offset: Int, from position: Int? = nil, wraps: Bool) -> Int? {
        guard !entries.isEmpty else { return nil }
        let target = (position ?? index ?? -1) + offset
        if entries.indices.contains(target) { return target }
        return wraps ? (target % entries.count + entries.count) % entries.count : nil
    }
}
