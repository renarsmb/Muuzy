import Foundation
import Security
import SwiftUI

struct SpotDLSong: Codable, Identifiable {
    let name: String
    let artist: String
    let albumName: String?
    let coverURL: URL?
    let url: URL

    var id: String {
        (url.scheme == "muuzy-file" ? "me-manager:" : "spotdl:") + url.lastPathComponent
    }

    private enum CodingKeys: String, CodingKey {
        case name, artist, url
        case albumName = "album_name"
        case coverURL = "cover_url"
    }
}

struct SpotDLJob: Codable {
    let server: SpotDLConnection
    let clientID: String
    let song: SpotDLSong
    let deliveryID: String?

    init(server: SpotDLConnection, clientID: String, song: SpotDLSong, deliveryID: String? = nil) {
        self.server = server
        self.clientID = clientID
        self.song = song
        self.deliveryID = deliveryID
    }

    var transferID: String { deliveryID ?? "\(clientID)_\(song.url.lastPathComponent)" }
}

struct ManagerDelivery: Decodable {
    let id: String
    let song: SpotDLSong
    let format: String
}

struct ManagerInbox {
    let deliveries: [ManagerDelivery]
    let remaining: Int?
}

enum ManagerConnectionStatus: Equatable {
    case checking, connected, pairAgain, unreachable, updateManager, invalidInbox

    var message: String {
        switch self {
        case .checking: "Checking the connection to ME manager…"
        case .connected: "Connected. Songs queued on Windows arrive in Library → Downloads."
        case .pairAgain: "Pair again using a new code from ME manager."
        case .unreachable: "Can’t reach ME manager. Check that its server is running, both devices use the same Wi-Fi, and Muuzy has Local Network access."
        case .updateManager: "Update ME manager on Windows to receive songs queued there."
        case .invalidInbox: "ME manager sent an unreadable song queue. Restart it and try again."
        }
    }
}

struct SpotDLConnection: Codable {
    let base: URL

    init?(_ text: String) {
        let address = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let input = address.contains("://") ? address : "http://" + address
        guard let components = URLComponents(string: input),
              let host = components.host?.lowercased(), !host.isEmpty,
              components.user == nil, components.password == nil, components.query == nil,
              components.fragment == nil, components.path.isEmpty || components.path == "/",
              components.scheme == "https" || (components.scheme == "http" && Self.isLocal(host)),
              let url = components.url else { return nil }
        base = url
    }

    private static func isLocal(_ host: String) -> Bool {
        if host.hasSuffix(".local") || host == "localhost" { return true }
        let octets = host.split(separator: ".").compactMap { UInt8($0) }
        guard octets.count == 4 else { return false }
        return octets[0] == 10 || octets[0] == 127
            || (octets[0] == 192 && octets[1] == 168)
            || (octets[0] == 172 && (16...31).contains(octets[1]))
            || (octets[0] == 169 && octets[1] == 254)
    }

    static func spotifyURL(_ input: String, kinds: Set<String>) -> URL? {
        guard let url = URL(string: input), url.scheme == "https", url.host == "open.spotify.com",
              url.user == nil, url.password == nil, url.port == nil else { return nil }
        var pieces = url.path.split(separator: "/")
        if pieces.first?.hasPrefix("intl-") == true { pieces.removeFirst() }
        guard pieces.count == 2, kinds.contains(String(pieces[0])),
              pieces[1].wholeMatch(of: #/[a-zA-Z0-9]{22}/#) != nil else { return nil }
        return URL(string: "https://open.spotify.com/\(pieces[0])/\(pieces[1])")
    }

    var paired: Bool { readToken() != nil }

    func pair(code: String) async throws {
        struct PairResponse: Decodable { let token: String }
        var request = try request("pair", method: "POST", authenticated: false)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["code": code])
        let data = try await perform(request)
        let result = try JSONDecoder().decode(PairResponse.self, from: data)
        try saveToken(result.token)
    }

    struct PhonePairing: Decodable {
        let requestID: String
        let code: String

        private enum CodingKeys: String, CodingKey {
            case requestID = "request_id"
            case code
        }
    }

    func requestPhoneCode() async throws -> PhonePairing {
        let data = try await perform(request("pair/request", method: "POST", authenticated: false))
        return try JSONDecoder().decode(PhonePairing.self, from: data)
    }

    func completePhonePairing(_ pairing: PhonePairing) async throws {
        struct Status: Decodable { let token: String? }
        let status = try request("pair/status", items: [.init(name: "request_id", value: pairing.requestID)],
                                 authenticated: false)
        for _ in 0..<90 {
            try Task.checkCancellation()
            let data = try await perform(status)
            if let token = try JSONDecoder().decode(Status.self, from: data).token {
                try saveToken(token)
                return
            }
            try await Task.sleep(for: .seconds(2))
        }
        throw Failure("Pairing code expired. Request a new code.")
    }

    private func saveToken(_ token: String) throws {
        let query = keychainQuery
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecValueData as String] = Data(token.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else {
            throw Failure("Couldn’t save the pairing on this iPhone.")
        }
    }

    func unpair() { SecItemDelete(keychainQuery as CFDictionary) }

    func search(_ input: String) async throws -> [SpotDLSong] {
        let request: URLRequest
        if let url = Self.spotifyURL(input, kinds: ["track", "album", "playlist"]) {
            request = try self.request("api/url", items: [.init(name: "url", value: url.absoluteString)])
        } else {
            guard !input.contains("://") else { throw Failure("Use a Spotify song, album, or playlist link.") }
            request = try self.request("api/songs/search", items: [.init(name: "query", value: input)])
        }
        let data = try await perform(request)
        let matches = try JSONDecoder().decode([SpotDLSong].self, from: data)
        var seen = Set<String>()
        return matches.filter {
            Self.spotifyURL($0.url.absoluteString, kinds: ["track"]) != nil && seen.insert($0.id).inserted
        }
    }

    func connect(clientID: String) async throws {
        _ = try await perform(request("api/connect", items: [.init(name: "client_id", value: clientID)]))
    }

    func register(_ jobs: [SpotDLJob], clientID: String) async throws {
        struct Row: Encodable {
            let id: String
            let title: String
            let artist: String
            let cover: URL?
        }
        var request = try request("transfers", method: "POST", items: [.init(name: "client_id", value: clientID)])
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(jobs.map {
            Row(id: $0.transferID, title: $0.song.name, artist: $0.song.artist, cover: $0.song.coverURL)
        })
        _ = try await perform(request)
    }

    func receipt(for job: SpotDLJob, installed: Bool) throws -> URLRequest {
        if let identifier = job.deliveryID {
            return try request("inbox/receipt", method: "POST", items: [
                .init(name: "transfer_id", value: identifier), .init(name: "result", value: installed ? "installed" : "failed")
            ])
        }
        return try request("transfers/receipt", method: "POST", items: [
            .init(name: "client_id", value: job.clientID), .init(name: "transfer_id", value: job.transferID),
            .init(name: "result", value: installed ? "installed" : "failed")
        ])
    }

    func inbox() async throws -> ManagerInbox {
        var request = try request("inbox")
        request.timeoutInterval = 8
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        switch http.statusCode {
        case 200:
            do {
                let deliveries = try JSONDecoder().decode([ManagerDelivery].self, from: data)
                let count = http.value(forHTTPHeaderField: "X-Muuzy-Queue-Count").flatMap(Int.init)
                let remaining = count.map { max($0, deliveries.count) } ?? (deliveries.count < 50 ? deliveries.count : nil)
                return ManagerInbox(deliveries: deliveries, remaining: remaining)
            }
            catch { throw InboxFailure.invalidResponse }
        case 401, 403: throw InboxFailure.expiredPairing
        case 404: throw InboxFailure.unsupported
        default: throw URLError(.badServerResponse)
        }
    }

    enum InboxFailure: Error {
        case expiredPairing, unsupported, invalidResponse
    }

    func deliveredFile(_ identifier: String) throws -> URLRequest {
        try request("inbox/file", items: [.init(name: "transfer_id", value: identifier)])
    }

    func confirmExisting(_ job: SpotDLJob) async throws {
        var request = try receipt(for: job, installed: true)
        request.timeoutInterval = 8
        _ = try await perform(request)
    }

    func prepare(_ job: SpotDLJob) throws -> URLRequest {
        guard let url = Self.spotifyURL(job.song.url.absoluteString, kinds: ["track"]) else {
            throw Failure("Invalid Spotify track link.")
        }
        return try request("api/download/url", method: "POST", items: [
            .init(name: "client_id", value: job.clientID), .init(name: "url", value: url.absoluteString),
            .init(name: "transfer_id", value: job.transferID)
        ])
    }

    func file(_ path: String, clientID: String) throws -> URLRequest {
        try request("api/download/file", items: [
            .init(name: "client_id", value: clientID), .init(name: "file", value: path)
        ])
    }

    private func request(_ path: String, method: String = "GET", items: [URLQueryItem] = [],
                         authenticated: Bool = true) throws -> URLRequest {
        var url = URLComponents(url: base.appending(path: path), resolvingAgainstBaseURL: false)!
        url.queryItems = items.isEmpty ? nil : items
        url.percentEncodedQuery = url.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let endpoint = url.url else { throw URLError(.badURL) }
        var request = URLRequest(url: endpoint, timeoutInterval: 300)
        request.httpMethod = method
        if authenticated {
            guard let token = readToken() else { throw Failure("Pair with the Windows companion first.") }
            request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        }
        return request
    }

    private func perform(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw URLError(.badServerResponse) }
        switch status {
        case 200..<300: return data
        case 401, 403: throw Failure("Pairing was rejected or expired. Get a new code from the companion.")
        case 429: throw Failure("Too many pairing attempts. Wait a minute and try again.")
        case 503: throw Failure("The companion is waiting for spotDL to start.")
        default: throw Failure("The companion couldn’t complete the request (HTTP \(status)).")
        }
    }

    private var keychainQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.renarsmb.Muuzy.spotdl",
         kSecAttrAccount as String: base.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))]
    }

    private func readToken() -> String? {
        var query = keychainQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }
}

struct SpotDLView: View {
    @ObservedObject var audio: AudioLibrary
    @Binding var managerStatus: ManagerConnectionStatus
    @Environment(\.dismiss) private var dismiss
    @AppStorage("muuzy.spotdl.address") private var address = ""
    @State private var code = ""
    @State private var phoneCode: String?
    @State private var paired = false
    @State private var query = ""
    @State private var results: [SpotDLSong] = []
    @State private var selection: Set<SpotDLSong.ID> = []
    @State private var busy = false
    @State private var message: String?
    @State private var work: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            List {
                Section("ME manager") {
                    TextField("192.168.1.25:8787", text: $address)
                        .keyboardType(.URL)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    if usablePairing {
                        Button("Forget Pairing", role: .destructive) {
                            connection?.unpair()
                            reset()
                        }
                    } else if let phoneCode {
                        Text(phoneCode).font(.system(.title, design: .monospaced, weight: .bold))
                            .accessibilityLabel("Your pairing code is \(phoneCode)")
                        Text("On the PC, choose Pair from iPhone and enter this code.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Button("Cancel Pairing", role: .cancel) { reset() }
                    } else {
                        SecureField("Pairing code from ME manager", text: $code)
                            .keyboardType(.numberPad)
                        Button("Pair", systemImage: "link") { pair() }
                            .disabled(connection == nil || code.count != 6 || busy)
                        Button("Show Code on This iPhone", systemImage: "iphone") { showPhoneCode() }
                            .disabled(connection == nil || busy)
                    }
                    if paired {
                        Text(managerStatus.message)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    if managerStatus == .connected, let progress = audio.managerProgress {
                        ManagerProgressLabel(progress: progress)
                    }
                }
                if usablePairing {
                    Section {
                        TextField("Song name or Spotify playlist link", text: $query)
                            .submitLabel(.search)
                            .onSubmit { search() }
                        Button("Search", systemImage: "magnifyingglass") { search() }
                            .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || busy)
                    }
                }
                if busy { ProgressView() }
                if let message { Text(message).foregroundStyle(.secondary) }
                if !results.isEmpty {
                    Section {
                        ForEach(results) { song in
                            Button {
                                if selection.remove(song.id) == nil { selection.insert(song.id) }
                            } label: {
                                HStack {
                                    VStack(alignment: .leading) {
                                        Text(song.name).foregroundStyle(.primary)
                                        Text(song.artist).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: selection.contains(song.id) ? "checkmark.circle.fill" : "circle")
                                }
                            }
                            .buttonStyle(.plain)
                            .disabled(audio.downloading.contains(song.id) || audio.hasSpotDLSong(song))
                            .accessibilityAddTraits(selection.contains(song.id) ? [.isSelected] : [])
                        }
                    } header: {
                        HStack {
                            Text("Songs")
                            Spacer()
                            Button("Select All") {
                                selection = Set(results.filter { !audio.hasSpotDLSong($0) && !audio.downloading.contains($0.id) }.map(\.id))
                            }
                        }
                    }
                }
            }
            .glassListBackground()
            .navigationTitle("Offline Downloader V2")
            .safeAreaInset(edge: .bottom) {
                if !selection.isEmpty {
                    Button("Download \(selection.count) Songs", systemImage: "arrow.down.circle.fill") {
                        guard let connection, usablePairing else { return }
                        audio.queueSpotDL(results.filter { selection.contains($0.id) }, server: connection)
                        dismiss()
                    }
                    .buttonStyle(PlayerGlassButtonStyle(tint: .green.opacity(0.25)))
                    .padding(.bottom, 8)
                }
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
        }
        .onAppear { reset() }
        .onChange(of: address) { _, _ in reset() }
        .onDisappear { work?.cancel() }
    }

    private var connection: SpotDLConnection? { SpotDLConnection(address) }
    private var usablePairing: Bool { paired && managerStatus != .pairAgain }

    private func reset() {
        work?.cancel()
        busy = false
        paired = connection?.paired ?? false
        message = nil
        code = ""
        phoneCode = nil
        results = []
        selection = []
    }

    private func pair() {
        guard let connection else { return }
        let pin = code
        run {
            try await connection.pair(code: pin)
            if !Task.isCancelled {
                managerStatus = .checking
                paired = true
                code = ""
            }
        }
    }

    private func showPhoneCode() {
        guard let connection else { return }
        run {
            let pairing = try await connection.requestPhoneCode()
            try Task.checkCancellation()
            phoneCode = pairing.code
            defer { if !Task.isCancelled { phoneCode = nil } }
            try await connection.completePhonePairing(pairing)
            try Task.checkCancellation()
            managerStatus = .checking
            paired = true
        }
    }

    private func search() {
        guard let connection else { return }
        let input = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return }
        run {
            let found = try await connection.search(input)
            guard !Task.isCancelled else { return }
            results = found
            selection = []
            if found.isEmpty { message = "No songs found." }
        }
    }

    private func run(_ operation: @escaping @MainActor () async throws -> Void) {
        work?.cancel()
        message = nil
        busy = true
        work = Task {
            defer { if !Task.isCancelled { busy = false } }
            do { try await operation() }
            catch {
                if !Task.isCancelled { message = error.localizedDescription }
            }
        }
    }
}
