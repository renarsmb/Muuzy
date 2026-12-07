import Foundation

struct CatalogRelease: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let artist: String
    let licenseURL: URL

    var artworkURL: URL {
        OpenMusicCatalog.base.appending(path: "services/img").appending(component: id)
    }

    var licenseLabel: String {
        OpenMusicCatalog.licenseName(licenseURL)
    }
}

struct CatalogTrack: Codable, Identifiable, Equatable, Sendable {
    let releaseID: String
    let filename: String
    let title: String
    let artist: String
    let album: String
    let licenseURL: URL

    var id: String { "\(releaseID)/\(filename)" }
    var mediaURL: URL {
        filename.split(separator: "/").reduce(
            OpenMusicCatalog.base.appending(path: "download").appending(component: releaseID)
        ) { $0.appending(component: String($1)) }
    }

    var licenseLabel: String { OpenMusicCatalog.licenseName(licenseURL) }
    var artworkURL: URL { OpenMusicCatalog.base.appending(path: "services/img").appending(component: releaseID) }
}

struct OpenMusicCatalog {
    private struct SearchResult: Decodable {
        struct Response: Decodable { let docs: [Document] }
        let response: Response
    }

    private struct Document: Decodable {
        let identifier: String
        let title: String
        let creator: String
        let license: String?

        enum CodingKeys: String, CodingKey { case identifier, title, creator, license = "licenseurl" }

        init(from decoder: Decoder) throws {
            let item = try decoder.container(keyedBy: CodingKeys.self)
            identifier = (try? item.decode(String.self, forKey: .identifier)) ?? ""
            title = Self.text(item, .title) ?? identifier
            creator = Self.text(item, .creator) ?? "Various artists"
            license = Self.text(item, .license)
        }

        private static func text(_ item: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) -> String? {
            (try? item.decode(String.self, forKey: key))
                ?? (try? item.decode([String].self, forKey: key))?.first
        }

        var release: CatalogRelease? {
            guard OpenMusicCatalog.validIdentifier(identifier),
                  let license, let url = OpenMusicCatalog.licenseURL(license) else { return nil }
            return CatalogRelease(id: identifier, title: title, artist: creator, licenseURL: url)
        }
    }

    private struct Metadata: Decodable {
        let metadata: Document
        let files: [MediaFile]
    }

    private struct MediaFile: Decodable {
        let name: String
        let title: String?
        let artist: String?
        let privateFile: Bool

        enum CodingKeys: String, CodingKey { case name, title, artist, creator, privateFile = "private" }

        init(from decoder: Decoder) throws {
            let file = try decoder.container(keyedBy: CodingKeys.self)
            name = try file.decode(String.self, forKey: .name)
            title = try? file.decode(String.self, forKey: .title)
            artist = (try? file.decode(String.self, forKey: .artist))
                ?? (try? file.decode(String.self, forKey: .creator))
            privateFile = (try? file.decode(Bool.self, forKey: .privateFile))
                ?? ((try? file.decode(String.self, forKey: .privateFile)) == "true")
        }
    }

    static let base = URL(string: "https://archive.org")!
    private let session: URLSession

    init(session: URLSession = .shared) { self.session = session }

    func releases(matching query: String) async throws -> [CatalogRelease] {
        let filter = "mediatype:audio AND (collection:freemusicarchive OR collection:netlabels) AND licenseurl:*"
        let term = Self.searchTerm(query)
        let q = term.isEmpty ? filter : "\(filter) AND (title:\"\(term)\" OR creator:\"\(term)\" OR subject:\"\(term)\")"
        var url = URLComponents(url: Self.base.appending(path: "advancedsearch.php"), resolvingAgainstBaseURL: false)!
        url.queryItems = [URLQueryItem(name: "q", value: q), .init(name: "rows", value: "25"),
                          .init(name: "output", value: "json"), .init(name: "sort[]", value: "downloads desc")]
            + ["identifier", "title", "creator", "licenseurl"].map { .init(name: "fl[]", value: $0) }
        let response: SearchResult = try await request(url.url!)
        var seen = Set<String>()
        return response.response.docs.compactMap(\.release).filter { seen.insert($0.id).inserted }
    }

    func tracks(in release: CatalogRelease) async throws -> [CatalogTrack] {
        let path = Self.base.appending(path: "metadata").appending(component: release.id)
        let detail: Metadata = try await request(path)
        guard let license = detail.metadata.license.flatMap(Self.licenseURL) else { return [] }
        var seen = Set<String>()
        return detail.files.compactMap { file in
            let parts = file.name.split(separator: "/", omittingEmptySubsequences: false)
            let ext = (file.name as NSString).pathExtension.lowercased()
            guard !file.privateFile, ["mp3", "m4a", "aac"].contains(ext), !file.name.hasPrefix("."),
                  parts.allSatisfy({ !$0.isEmpty && $0 != ".." && $0 != "." }),
                  seen.insert(file.name).inserted else { return nil }
            let fallback = (file.name as NSString).lastPathComponent
            let filenameTitle = (fallback as NSString).deletingPathExtension.replacingOccurrences(of: "_", with: " ")
            return CatalogTrack(releaseID: release.id, filename: file.name,
                                title: file.title.flatMap { $0.isEmpty ? nil : $0 } ?? filenameTitle,
                                artist: file.artist.flatMap { $0.isEmpty ? nil : $0 } ?? release.artist,
                                album: release.title, licenseURL: license)
        }
    }

    func matchingTracks(in releases: [CatalogRelease], query: String) async -> [CatalogTrack] {
        let terms = query.split(whereSeparator: \.isWhitespace)
        let tracksByRelease = await withTaskGroup(of: (Int, [CatalogTrack]).self) { group in
            for (index, release) in releases.prefix(6).enumerated() {
                group.addTask {
                    let tracks = (try? await self.tracks(in: release)) ?? []
                    let matching = tracks.filter { track in
                        track.title.localizedStandardContains(query)
                            || (!terms.isEmpty && terms.allSatisfy {
                                "\(track.title) \(track.artist)".localizedStandardContains(String($0))
                            })
                    }
                    return (index, matching)
                }
            }
            var matches: [(Int, [CatalogTrack])] = []
            for await match in group { matches.append(match) }
            return matches
        }
        return Array(tracksByRelease.sorted { $0.0 < $1.0 }.flatMap { $0.1 }.prefix(12))
    }

    private func request<Value: Decodable>(_ url: URL) async throws -> Value {
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode(Value.self, from: data)
    }

    private static func searchTerm(_ query: String) -> String {
        String(query.prefix(120)).replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func validIdentifier(_ value: String) -> Bool {
        !value.isEmpty && value.count <= 160 && value != "." && value != ".." &&
            value.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || "-_.".unicodeScalars.contains($0) }
    }

    private static func licenseURL(_ string: String) -> URL? {
        guard var url = URLComponents(string: string),
              ["creativecommons.org", "www.creativecommons.org"].contains(url.host?.lowercased() ?? ""),
              url.path.hasPrefix("/licenses/") || url.path.hasPrefix("/publicdomain/") else { return nil }
        url.scheme = "https"
        url.host = "creativecommons.org"
        return url.url
    }

    static func licenseName(_ url: URL) -> String {
        let components = url.path.split(separator: "/")
        if components.first == "publicdomain" {
            return components.dropFirst().first == "zero" ? "CC0" : "Public domain"
        }
        let code = components.dropFirst().first?.uppercased() ?? ""
        let version = components.dropFirst(2).first.map { " " + $0 } ?? ""
        return "CC \(code)\(version)"
    }
}
