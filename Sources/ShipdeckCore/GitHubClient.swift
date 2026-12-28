import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Errors in words a person can act on.
public enum GitHubError: Error, Equatable, LocalizedError, Sendable {
    case offline
    case signedOut
    case rateLimited(until: Date?)
    case forbidden(String)
    case notFound
    case rejected(String)
    case unexpected(Int)
    case unreadable

    public var errorDescription: String? {
        switch self {
        case .offline: "Can’t reach GitHub. Check your network; Shipdeck keeps trying."
        case .signedOut: "GitHub no longer accepts this sign-in. Sign in again to go on."
        case .rateLimited(let until):
            if let until { "GitHub’s request limit is used up until \(until.formatted(date: .omitted, time: .shortened))." }
            else { "GitHub asked Shipdeck to slow down. It retries in a minute." }
        case .forbidden(let why): why.isEmpty ? "Your account is not allowed to do this." : why
        case .notFound: "GitHub can’t find this, or your account can’t see it."
        case .rejected(let why): why
        case .unexpected(let code): "GitHub answered with an error (\(code)). Try again in a moment."
        case .unreadable: "GitHub sent an answer Shipdeck could not read."
        }
    }
}

public struct RateLimit: Equatable, Sendable {
    public var remaining: Int
    public var limit: Int
    public var reset: Date
}

/// The answer to a GET. `changed` is false when GitHub said nothing is new.
public struct Fetched<T: Sendable>: Sendable {
    public var value: T
    public var changed: Bool
}

/// Sends one request. Tests replace this with canned answers.
public protocol Transport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// One signed-in account's connection to GitHub.
///
/// Every GET remembers its ETag and sends it back next time. GitHub then answers
/// 304 when nothing changed, which does not count against the hourly limit. That is
/// what makes polling every few seconds affordable.
public actor GitHubClient {
    public nonisolated let host: String
    private let token: String
    private let transport: Transport
    private var cache: [String: (etag: String, data: Data)] = [:]
    private var pausedUntil: Date?
    public private(set) var rate: RateLimit?

    public init(host: String = "github.com", token: String, transport: Transport = URLSessionTransport()) {
        self.host = host
        self.token = token
        self.transport = transport
    }

    nonisolated var apiBase: String { host == "github.com" ? "https://api.github.com" : "https://\(host)/api/v3" }
    nonisolated var graphQLURL: String { host == "github.com" ? "https://api.github.com/graphql" : "https://\(host)/api/graphql" }

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        d.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            if let date = GitHubDate.parse(text) { return date }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not a date: \(text)"))
        }
        return d
    }()

    /// GraphQL answers use the names as asked, without underscores.
    static let plainDecoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = decoder.dateDecodingStrategy
        return d
    }()

    // MARK: Reading

    public func get<T: Decodable & Sendable>(_ path: String, query: [String: String] = [:], accept: String? = nil, as type: T.Type = T.self) async throws -> Fetched<T> {
        let (data, changed) = try await getData(path, query: query, accept: accept)
        do {
            return Fetched(value: try Self.decoder.decode(T.self, from: data), changed: changed)
        } catch {
            throw GitHubError.unreadable
        }
    }

    func getData(_ path: String, query: [String: String] = [:], accept: String? = nil) async throws -> (Data, Bool) {
        var request = try makeRequest("GET", path, query: query)
        if let accept { request.setValue(accept, forHTTPHeaderField: "Accept") }
        // The same address has several forms, such as raw and rendered.
        let key = request.url!.absoluteString + (accept ?? "")
        if let hit = cache[key] { request.setValue(hit.etag, forHTTPHeaderField: "If-None-Match") }

        let (data, response) = try await perform(request)
        if response.statusCode == 304, let hit = cache[key] { return (hit.data, false) }
        try await check(response, data)
        if let etag = response.value(forHTTPHeaderField: "ETag") {
            if cache.count > 800 { cache.removeAll() }
            if data.count < 2_000_000 { cache[key] = (etag, data) }
        }
        return (data, true)
    }

    /// True for 204, false for 404. GitHub answers some yes/no questions this way.
    public func exists(_ path: String) async throws -> Bool {
        let (data, response) = try await perform(try makeRequest("GET", path))
        if response.statusCode == 404 { return false }
        try await check(response, data)
        return true
    }

    public func text(_ path: String) async throws -> String {
        let (data, response) = try await perform(try makeRequest("GET", path))
        try await check(response, data)
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: Writing

    @discardableResult
    public func send(_ method: String, _ path: String, body: JSON? = nil) async throws -> Data {
        var request = try makeRequest(method, path)
        if let body {
            request.httpBody = try JSONEncoder().encode(body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await perform(request)
        try await check(response, data)
        return data
    }

    @discardableResult
    public func graphQL(_ query: String, variables: [String: JSON], allowsGaps: Bool = false) async throws -> Data {
        var request = URLRequest(url: URL(string: graphQLURL)!)
        request.httpMethod = "POST"
        request.httpBody = try JSONEncoder().encode(JSON.object(["query": .string(query), "variables": .object(variables)]))
        decorate(&request)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let (data, response) = try await perform(request)
        try await check(response, data)

        // GraphQL reports failures with status 200 and an `errors` list.
        struct Reply: Decodable { struct Failure: Decodable { var message: String }; struct Something: Decodable {}; var errors: [Failure]?; var data: Something? }
        // An organization with single sign-on hides its part and still answers the rest. That is good enough for a list.
        if let reply = try? JSONDecoder().decode(Reply.self, from: data), let failure = reply.errors?.first, !(allowsGaps && reply.data != nil) {
            throw GitHubError.rejected(failure.message)
        }
        return data
    }

    /// Reads with GraphQL, for the few things REST does not tell.
    func ask<T: Decodable & Sendable>(_ query: String, variables: [String: JSON], allowsGaps: Bool = false, as type: T.Type = T.self) async throws -> T {
        do { return try Self.plainDecoder.decode(DataBox<T>.self, from: try await graphQL(query, variables: variables, allowsGaps: allowsGaps)).data } catch let error as GitHubError { throw error } catch { throw GitHubError.unreadable }
    }

    // MARK: Plumbing

    private func makeRequest(_ method: String, _ path: String, query: [String: String] = [:]) throws -> URLRequest {
        guard var parts = URLComponents(string: apiBase + path) else { throw GitHubError.unreadable }
        if !query.isEmpty {
            parts.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        guard let url = parts.url else { throw GitHubError.unreadable }
        var request = URLRequest(url: url)
        request.httpMethod = method
        decorate(&request)
        return request
    }

    private func decorate(_ request: inout URLRequest) {
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("Shipdeck", forHTTPHeaderField: "User-Agent")
    }

    private func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        if let pausedUntil, pausedUntil > Date() { throw GitHubError.rateLimited(until: pausedUntil) }
        do {
            let (data, response) = try await transport.send(request)
            note(response)
            return (data, response)
        } catch let error as GitHubError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw GitHubError.offline
        }
    }

    private func note(_ response: HTTPURLResponse) {
        // GraphQL and REST have separate budgets; only the REST one paces polling.
        guard response.value(forHTTPHeaderField: "x-ratelimit-resource") ?? "core" == "core",
              let remaining = response.value(forHTTPHeaderField: "x-ratelimit-remaining").flatMap(Int.init),
              let limit = response.value(forHTTPHeaderField: "x-ratelimit-limit").flatMap(Int.init),
              let reset = response.value(forHTTPHeaderField: "x-ratelimit-reset").flatMap(Double.init)
        else { return }
        rate = RateLimit(remaining: remaining, limit: limit, reset: Date(timeIntervalSince1970: reset))
    }

    private func check(_ response: HTTPURLResponse, _ data: Data) async throws {
        let code = response.statusCode
        if (200..<300).contains(code) { return }
        let message = Self.message(in: data)

        switch code {
        case 401:
            // One refused request is not the end of a sign-in. Ask who we are before saying so.
            if let me = try? await perform(makeRequest("GET", "/user")), me.1.statusCode == 200 {
                throw GitHubError.rejected("GitHub refused this request, but your sign-in still works. Try again in a moment.")
            }
            throw GitHubError.signedOut
        case 403, 429:
            if let wait = response.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init) {
                pausedUntil = Date().addingTimeInterval(wait)
                throw GitHubError.rateLimited(until: pausedUntil)
            }
            if response.value(forHTTPHeaderField: "x-ratelimit-remaining") == "0" {
                pausedUntil = rate?.reset
                throw GitHubError.rateLimited(until: pausedUntil)
            }
            if message.localizedCaseInsensitiveContains("secondary rate limit") {
                pausedUntil = Date().addingTimeInterval(60)
                throw GitHubError.rateLimited(until: pausedUntil)
            }
            throw GitHubError.forbidden(message)
        case 404: throw GitHubError.notFound
        case 405, 409, 422: throw GitHubError.rejected(message.isEmpty ? "GitHub refused this change." : message)
        default: throw GitHubError.unexpected(code)
        }
    }

    static func message(in data: Data) -> String {
        struct Problem: Decodable {
            struct Item: Decodable {
                var message: String?
                init(from decoder: Decoder) throws {
                    if let text = try? decoder.singleValueContainer().decode(String.self) { message = text; return }
                    struct Body: Decodable { var message: String? }
                    message = try? Body(from: decoder).message
                }
            }
            var message: String?
            var errors: [Item]?
        }
        guard let problem = try? JSONDecoder().decode(Problem.self, from: data) else { return "" }
        let extra = (problem.errors ?? []).compactMap(\.message)
        return ([problem.message].compactMap { $0 } + extra).joined(separator: ". ")
    }
}

private struct DataBox<T: Decodable>: Decodable { var data: T }

// MARK: - Transport

public final class URLSessionTransport: NSObject, Transport, URLSessionTaskDelegate, @unchecked Sendable {
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpMaximumConnectionsPerHost = 4
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    public override init() { super.init() }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw GitHubError.unreadable }
        return (data, http)
    }

    /// Job logs redirect to a storage host. The token must not travel there.
    public func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        var next = request
        if next.url?.host != task.originalRequest?.url?.host {
            next.setValue(nil, forHTTPHeaderField: "Authorization")
        }
        completionHandler(next)
    }
}

// MARK: - Small helpers

public enum GitHubDate {
    public static func text(_ date: Date) -> String { date.formatted(.iso8601) }

    public static func parse(_ text: String) -> Date? {
        if let date = try? Date(text, strategy: .iso8601) { return date }
        return try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    }
}

/// A JSON value for request bodies.
public enum JSON: Codable, Equatable, Sendable {
    case string(String), int(Int), double(Double), bool(Bool), array([JSON]), object([String: JSON]), null

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Int.self) { self = .int(v) }
        else if let v = try? c.decode(Double.self) { self = .double(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([JSON].self) { self = .array(v) }
        else { self = .object(try c.decode([String: JSON].self)) }
    }

    subscript(key: String) -> JSON? { if case .object(let fields) = self { fields[key] } else { nil } }
    var list: [JSON] { if case .array(let items) = self { items } else { [] } }
    var text: String? { if case .string(let v) = self { v } else { nil } }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let v): try c.encode(v)
        case .int(let v): try c.encode(v)
        case .double(let v): try c.encode(v)
        case .bool(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        case .null: try c.encodeNil()
        }
    }
}
