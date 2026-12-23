import Foundation

enum CatalogError: LocalizedError {
    case missingKey(MetadataSource)
    case credentials(MetadataSource)
    case network, rateLimit, badResponse, unavailable
    case episodeNotFound(EpisodeNumber)
    case ambiguous, noMatch, invalidNumber

    var errorDescription: String? {
        switch self {
        case let .missingKey(source): return "Connect \(source.rawValue) in Settings to search."
        case let .credentials(source): return "Check your \(source.rawValue) credentials in Settings."
        case .network: return "Couldn’t reach the metadata service. Check your connection."
        case .rateLimit: return "Too many requests. Try again in a moment."
        case .badResponse: return "The metadata service returned an unexpected response."
        case .unavailable: return "Metadata is currently unavailable. Try again later."
        case let .episodeNotFound(number): return "Episode \(number.label) was not found. Check the season and episode."
        case .ambiguous: return "Match is uncertain. Choose a title with the magnifier."
        case .noMatch: return "No exact match. Use the magnifier to search manually."
        case .invalidNumber: return "Enter both a valid season and episode, or clear both fields."
        }
    }
}

struct CatalogHTTP {
    typealias Send = @Sendable (URLRequest) async throws -> (Data, Int)
    private let send: Send

    init(send: @escaping Send) { self.send = send }

    static let live: CatalogHTTP = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 25
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        let session = URLSession(configuration: configuration)
        return CatalogHTTP { request in
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw CatalogError.badResponse }
            return (data, http.statusCode)
        }
    }()

    func fetch<Value: Decodable>(_ type: Value.Type, source: MetadataSource, path: String,
                                 query: [String: String] = [:], token: String? = nil,
                                 body: Data? = nil) async throws -> Value {
        var parts = URLComponents()
        parts.scheme = "https"
        switch source {
        case .tmdb:
            parts.host = "api.themoviedb.org"
            parts.path = "/3/" + path
        case .tvdb:
            parts.host = "api4.thetvdb.com"
            parts.path = "/v4/" + path
        case .apple:
            guard token == nil, body == nil else { throw CatalogError.badResponse }
            parts.host = "itunes.apple.com"
            parts.path = "/" + path
        case .demo: throw CatalogError.badResponse
        }
        if !query.isEmpty {
            parts.queryItems = query.keys.sorted().map { URLQueryItem(name: $0, value: query[$0]) }
            parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        guard let url = parts.url else { throw CatalogError.badResponse }
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token {
            guard !token.isEmpty, token.rangeOfCharacter(from: .whitespacesAndNewlines) == nil
            else { throw CatalogError.credentials(source) }
            request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        try Task.checkCancellation()
        let response: (Data, Int)
        do { response = try await send(request) }
        catch {
            try Task.checkCancellation()
            throw CatalogError.network
        }
        try Task.checkCancellation()
        switch response.1 {
        case 200...299: break
        case 401, 403:
            if source == .apple { throw CatalogError.unavailable }
            throw CatalogError.credentials(source)
        case 404: throw CatalogError.noMatch
        case 429: throw CatalogError.rateLimit
        default: throw CatalogError.unavailable
        }
        do { return try JSONDecoder().decode(type, from: response.0) }
        catch { throw CatalogError.badResponse }
    }
}

struct CatalogCredentials: Codable, Equatable {
    var tmdbToken = "eyJhbGciOiJIUzI1NiJ9.eyJhdWQiOiI5YjczOTEzNDQxNDE5Y2EyMWJkMmY5YmY1NTI0ZmNkOCIsIm5iZiI6MTc5Nzg2ODEyNS4yMzYsInN1YiI6IjZiMjk0YTVkNjY3OGMyN2JmODc5MGE3YSIsInNjb3BlcyI6WyJhcGlfcmVhZCJdLCJ2ZXJzaW9uIjoxfQ.vFeIIb4XwRquEOHO9wpH8_OreuYQgdSzZtgh9Yn5agw"
    var tvdbKey = "f0726eac-5806-46bc-a48f-6c19146c21d2"
    var tvdbPIN = ""

    static let empty = CatalogCredentials(tmdbToken: "", tvdbKey: "", tvdbPIN: "")
    var isEmpty: Bool { tmdbToken.isEmpty && tvdbKey.isEmpty }
}

struct CatalogPreferences: Codable, Equatable {
    var language: CatalogLanguage = .english
    var preferTVDB = false
    var automatic = true
    var useApple = false
}

struct CatalogPage {
    var hits: [CatalogHit]
    var hasMore = false
}

struct Catalog {
    let revision = UUID()
    let preferences: CatalogPreferences
    private let apple: AppleCatalog?
    private let tmdb: TMDBClient?
    private let tvdb: TVDBClient?

    init(credentials: CatalogCredentials = .empty,
         preferences: CatalogPreferences = CatalogPreferences(), http: CatalogHTTP = .live) {
        self.preferences = preferences
        apple = credentials.isEmpty && preferences.useApple ? AppleCatalog(http: http) : nil
        tmdb = credentials.tmdbToken.isEmpty ? nil : TMDBClient(token: credentials.tmdbToken, http: http)
        tvdb = credentials.tvdbKey.isEmpty ? nil :
            TVDBClient(apiKey: credentials.tvdbKey, pin: credentials.tvdbPIN.nonempty, http: http)
    }

    var isDemo: Bool { tmdb == nil && tvdb == nil && apple == nil }

    func provider(for kind: MediaKind) -> MetadataSource {
        if isDemo { return .demo }
        if apple != nil { return .apple }
        if kind == .series && tvdb != nil && (preferences.preferTVDB || tmdb == nil) { return .tvdb }
        return .tmdb
    }

    func testConnections() async throws {
        try await apple?.test()
        try await tmdb?.authenticate()
        try await tvdb?.authenticate()
    }

    func search(_ query: CatalogQuery) async throws -> [CatalogHit] {
        let page = try await searchPage(query, number: 1)
        return page.hits
    }

    /// Pass the file's duration in seconds to rank movies by title and running time together.
    func searchPage(_ query: CatalogQuery, number: Int, duration: Double? = nil) async throws -> CatalogPage {
        guard number > 0 else { throw CatalogError.badResponse }
        var page: CatalogPage
        switch provider(for: query.kind) {
        case .apple:
            guard let apple, !query.trimmed.isEmpty else { return CatalogPage(hits: []) }
            page = try await apple.search(query)
        case .demo:
            var local = MetadataLookup(query: query.trimmed, showsOnly: query.kind == .series)
            local.language = query.language
            let hits: [CatalogHit] = local.results.enumerated().compactMap { index, match in
                let kind: MediaKind = match.source == .episode ? .series : .movie
                guard kind == query.kind else { return nil }
                return CatalogHit(source: .demo, kind: kind, key: index, title: match.title,
                                  year: match.year, sample: match)
            }
            return CatalogPage(hits: hits)
        case .tmdb:
            guard let tmdb else { throw CatalogError.missingKey(.tmdb) }
            guard !query.trimmed.isEmpty else { return CatalogPage(hits: []) }
            page = try await tmdb.search(query, page: number)
        case .tvdb:
            guard let tvdb else { throw CatalogError.missingKey(.tvdb) }
            guard !query.trimmed.isEmpty else { return CatalogPage(hits: []) }
            page = try await tvdb.search(query, page: number)
        }
        var seen = Set<String>()
        page.hits = page.hits.filter { seen.insert($0.id).inserted }
        if duration != nil, provider(for: query.kind) == .tmdb, let tmdb {
            page.hits = await tmdb.addRuntimes(to: page.hits)
            try Task.checkCancellation()
        }
        page.hits = CatalogHit.ranked(page.hits, for: query, duration: duration)
        return page
    }

    func resolve(_ hit: CatalogHit, language: CatalogLanguage, number: EpisodeNumber?,
                 previous: Metadata) async throws -> Metadata {
        var info: Metadata
        let episode = hit.kind == .series ? number : nil
        let dvd = hit.source == .tvdb && previous.useDVDOrder && episode != nil
        switch hit.source {
        case .apple:
            guard let apple else { throw CatalogError.unavailable }
            info = try await apple.details(hit, number: episode)
        case .demo:
            guard let sample = hit.sample else { throw CatalogError.badResponse }
            return sample.metadata(replacing: previous)
        case .tmdb:
            guard let tmdb else { throw CatalogError.missingKey(.tmdb) }
            info = try await tmdb.details(hit, language: language, number: episode)
        case .tvdb:
            guard let tvdb else { throw CatalogError.missingKey(.tvdb) }
            info = try await tvdb.details(hit, language: language, number: episode, dvdOrder: dvd)
        }
        try Task.checkCancellation()
        info.source = hit.source
        info.catalogID = hit.id + (dvd ? "/dvd" : "") + (episode.map { "/" + $0.label } ?? "")
        if let episode {
            if dvd {
                info.season = previous.season
                info.episode = previous.episode
            } else {
                info.season = String(episode.season)
                info.episode = String(episode.episode)
            }
        }
        if previous.catalogID == info.catalogID {
            info.artwork = previous.artwork
            if previous.artwork != .none && !info.images.contains(previous.artwork) {
                info.images.insert(previous.artwork, at: 0)
            }
            info.advanced = previous.advanced
            info.comment = previous.comment
            info.rating = previous.rating
            info.albumRating = previous.albumRating
        } else {
            info.artwork = info.images.first ?? .none
        }
        // Definition describes the user's file, not the edition listed in a catalogue.
        info.keepFileFields(from: previous)
        if let episode, dvd {
            info.sorting["DVD Season Number"] = String(episode.season)
            info.sorting["DVD Episode Number"] = String(episode.episode)
        }
        info.inferGenreID()
        return info
    }

    func identify(_ draft: VideoDraft) async throws -> Metadata {
        let parsed = MediaTitle.filename(draft.sourceName)
        guard draft.isFile, !parsed.name.isEmpty, !isDemo else { throw CatalogError.noMatch }
        let query = CatalogQuery(text: parsed.name, kind: parsed.number == nil ? .movie : .series,
                                 language: preferences.language, year: parsed.year, number: parsed.number)
        var candidate: CatalogHit?
        var possibleAlias: CatalogHit?
        var resultCount = 0
        // Bound automatic requests. Never accept a duplicate or an incomplete result set.
        for index in 1...3 {
            try Task.checkCancellation()
            let page = try await searchPage(query, number: index)
            for hit in page.hits where query.year.isEmpty || hit.year == query.year {
                resultCount += 1
                possibleAlias = hit
            }
            for hit in page.hits where hit.matches(query) {
                if let candidate, candidate.id != hit.id { throw CatalogError.ambiguous }
                candidate = hit
            }
            if !page.hasMore {
                // A transliterated filename may differ from both the localized and native title.
                // Require a single result and a verified provider alias, never just first place.
                if candidate == nil, resultCount == 1, let hit = possibleAlias,
                   hit.source == .tmdb, let tmdb {
                    let verified = try await tmdb.containsAlias(for: hit, matching: query.text)
                    if verified { candidate = hit }
                }
                guard let candidate else { throw CatalogError.noMatch }
                return try await resolve(candidate, language: query.language, number: parsed.number,
                                         previous: draft.metadata)
            }
        }
        throw CatalogError.ambiguous
    }
}

extension Metadata {
    mutating func setImages(_ urls: [URL]) {
        var seen = Set<URL>()
        images = urls.filter { seen.insert($0).inserted }.prefix(60).map(Artwork.remote)
    }
}
