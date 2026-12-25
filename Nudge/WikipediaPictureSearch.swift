//
//  WikipediaPictureSearch.swift
//  Nudge
//
//  Finds the lead picture of the Wikipedia article that matches a few words.
//  Only those words leave the Mac, and nothing is written to disk.
//

import Foundation

nonisolated struct WikipediaPicture {
    /// The article the picture leads, shown so the user knows what they see.
    let title: String
    let pageURL: URL
    let imageData: Data
}

nonisolated enum WikipediaPictureSearch {
    struct Match: Equatable {
        let title: String
        let pageURL: URL
        let pictureURL: URL
    }

    enum SearchError: Error {
        /// Wikipedia allows only so many requests a minute.
        case tooManyRequests
        case unexpectedResponse
    }

    /// Wikipedia asks every program to say what it is. It holds nothing about the user.
    private static let userAgent = "Nudge/1.0 (macOS companion app)"
    private static let pictureWidthInPixels = 500
    private static let largestPictureByteCount = 8_000_000

    /// Keeps what it has fetched in memory only.
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 12
        configuration.httpAdditionalHeaders = ["User-Agent": userAgent]
        return URLSession(configuration: configuration)
    }()

    /// Nil when Wikipedia has no picture that fits the words.
    static func find(_ searchWords: String) async throws -> WikipediaPicture? {
        let searchResponse = try await data(from: searchURL(for: searchWords))
        guard let match = bestMatch(inSearchResponse: searchResponse, for: searchWords) else { return nil }
        let imageData = try await data(from: match.pictureURL)
        return WikipediaPicture(title: match.title, pageURL: match.pageURL, imageData: imageData)
    }

    static func searchURL(for searchWords: String) -> URL {
        var components = URLComponents(string: "https://en.wikipedia.org/w/api.php")!
        components.queryItems = [
            URLQueryItem(name: "action", value: "query"),
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "formatversion", value: "2"),
            URLQueryItem(name: "generator", value: "search"),
            URLQueryItem(name: "gsrsearch", value: searchWords),
            URLQueryItem(name: "gsrlimit", value: "3"),
            URLQueryItem(name: "prop", value: "pageimages|info"),
            URLQueryItem(name: "inprop", value: "url"),
            URLQueryItem(name: "piprop", value: "thumbnail"),
            URLQueryItem(name: "pithumbsize", value: String(pictureWidthInPixels))
        ]
        return components.url!
    }

    /// The highest ranked article that has a picture and is named like the words.
    /// Without the second test, words Wikipedia can't place bring back an
    /// article about something else entirely.
    static func bestMatch(inSearchResponse responseData: Data, for searchWords: String) -> Match? {
        struct Response: Decodable {
            struct Query: Decodable { let pages: [Page] }
            struct Page: Decodable {
                struct Thumbnail: Decodable { let source: String }
                let title: String
                let index: Int
                let fullurl: String?
                let thumbnail: Thumbnail?
            }
            let query: Query?
        }

        guard let response = try? JSONDecoder().decode(Response.self, from: responseData) else { return nil }
        let rankedPages = (response.query?.pages ?? []).sorted { $0.index < $1.index }

        for page in rankedPages where isNamed(page.title, like: searchWords) {
            guard let pictureAddress = page.thumbnail?.source,
                  let pictureURL = URL(string: pictureAddress),
                  pictureURL.scheme == "https", pictureURL.host()?.hasSuffix(".wikimedia.org") == true,
                  let pageAddress = page.fullurl,
                  let pageURL = URL(string: pageAddress),
                  pageURL.scheme == "https", pageURL.host() == "en.wikipedia.org" else { continue }
            return Match(title: page.title, pageURL: pageURL, pictureURL: pictureURL)
        }
        return nil
    }

    /// True when the title and the words share a word, allowing for endings
    /// such as "volcanoes" and "Volcano".
    static func isNamed(_ title: String, like searchWords: String) -> Bool {
        let fillerWords: Set<String> = ["the", "of", "and", "in", "on", "at", "for", "to", "an"]
        func words(in text: String) -> [String] {
            text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US"))
                .split { !$0.isLetter && !$0.isNumber }
                .map(String.init)
                .filter { !fillerWords.contains($0) }
        }

        let titleWords = words(in: title)
        return words(in: searchWords).contains { searchWord in
            titleWords.contains { titleWord in
                if searchWord == titleWord { return true }
                let shorterLength = min(searchWord.count, titleWord.count)
                return shorterLength >= 3 && (searchWord.hasPrefix(titleWord) || titleWord.hasPrefix(searchWord))
            }
        }
    }

    private static func data(from url: URL) async throws -> Data {
        let (data, response) = try await session.data(from: url)
        guard let statusCode = (response as? HTTPURLResponse)?.statusCode else { throw SearchError.unexpectedResponse }
        if statusCode == 429 { throw SearchError.tooManyRequests }
        guard statusCode == 200, data.count <= largestPictureByteCount else { throw SearchError.unexpectedResponse }
        return data
    }
}
