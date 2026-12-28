import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// What people get in one place right now.
public struct OutletReading: Codable, Hashable, Sendable {
    /// The version found there. nil when the place does not say.
    public var version: Version?
    public var note: String
    /// Why it could not be asked, in words.
    public var problem: String?
    public var checkedAt: Date
    public init(version: Version? = nil, note: String = "", problem: String? = nil, checkedAt: Date) { self.version = version; self.note = note; self.problem = problem; self.checkedAt = checkedAt }
}

/// A version that went out, and how large its files are.
public struct KnownVersion: Hashable, Sendable {
    public var version: Version
    public var tag: String
    public var sizes: Set<Int>
    public init(_ version: Version, tag: String, sizes: Set<Int> = []) { self.version = version; self.tag = tag; self.sizes = sizes }
}

/// Asks the places where people get a version, without any sign-in, the way a visitor would.
public struct OutletReader: Sendable {
    private let transport: Transport
    public init(transport: Transport = URLSessionTransport()) { self.transport = transport }

    /// `known` starts with the version that should be there, followed by older ones.
    public func read(_ outlet: Outlet, known: [KnownVersion], now: Date = Date()) async -> OutletReading {
        do {
            switch outlet.kind {
            case .website: return try await website(outlet.address, known, now)
            case .feed:
                let text = try await text(outlet.address), all = Self.feedVersions(text)
                guard let top = all.max() else { return OutletReading(problem: "The feed names no version", checkedAt: now) }
                return OutletReading(version: top, note: "Older copies are offered \(top)", checkedAt: now)
            case .homebrew: return try await homebrew(outlet.address, now)
            case .npm: return try await json("https://registry.npmjs.org/\(outlet.address.replacingOccurrences(of: "/", with: "%2F"))/latest", ["version"], "What npm install gives", now)
            case .pypi: return try await json("https://pypi.org/pypi/\(outlet.address)/json", ["info", "version"], "What pip install gives", now)
            case .crates: return try await json("https://crates.io/api/v1/crates/\(outlet.address)", ["crate", "max_stable_version"], "What cargo add gives", now)
            case .docker: return try await docker(outlet.address, now)
            case .github: return OutletReading(problem: "Ask GitHub instead", checkedAt: now)
            }
        } catch let problem as Problem { return OutletReading(problem: problem.words, checkedAt: now) }
        catch is CancellationError { return OutletReading(problem: "Stopped", checkedAt: now) }
        catch { return OutletReading(problem: "Can’t reach it right now", checkedAt: now) }
    }

    private struct Problem: Error { var words: String }

    private func ask(_ method: String, _ address: String, part: Bool = false) async throws -> (Data, HTTPURLResponse) {
        guard let url = URL(string: address), url.scheme == "https" else { throw Problem(words: "The address does not work") }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpMethod = method
        request.setValue("Shipdeck (https://mohitkap12-a11y.github.io/shipdeck/)", forHTTPHeaderField: "User-Agent")
        if part { request.setValue("bytes=0-0", forHTTPHeaderField: "Range") }
        return try await transport.send(request)
    }

    private func text(_ address: String) async throws -> String {
        let (data, response) = try await ask("GET", address)
        guard response.statusCode != 404 else { throw Problem(words: "Nothing is there yet") }
        guard (200..<300).contains(response.statusCode) else { throw Problem(words: "It answered with an error (\(response.statusCode))") }
        return String(decoding: data, as: UTF8.self)
    }

    /// How large the file at this address is. nil when there is none.
    private func size(_ address: String) async throws -> Int? {
        var (_, response) = try await ask("HEAD", address)
        if response.statusCode == 405 || response.statusCode == 403 || response.statusCode == 501 { (_, response) = try await ask("GET", address, part: true) }
        guard response.statusCode != 404, response.statusCode != 410 else { return nil }
        guard (200..<300).contains(response.statusCode) else { throw Problem(words: "It answered with an error (\(response.statusCode))") }
        if let whole = response.value(forHTTPHeaderField: "Content-Range")?.split(separator: "/").last.flatMap({ Int($0) }) { return whole }
        return response.value(forHTTPHeaderField: "Content-Length").flatMap(Int.init) ?? 0
    }

    private func website(_ address: String, _ known: [KnownVersion], _ now: Date) async throws -> OutletReading {
        if address.contains("{version}") {
            for one in known.prefix(4) {
                guard let size = try await size(address.replacingOccurrences(of: "{version}", with: one.version.description)) else { continue }
                return OutletReading(version: one.version, note: one.sizes.contains(size) ? "The file is there, as large as in the release" : "The file is there", checkedAt: now)
            }
            throw Problem(words: "None of the last versions is there")
        }
        let last = URL(string: address)?.pathExtension.lowercased() ?? ""
        if ["dmg", "pkg", "zip", "exe", "msi", "msix", "appimage", "deb", "rpm", "gz", "tgz"].contains(last) {
            guard let size = try await size(address) else { throw Problem(words: "Nothing is there yet") }
            guard let hit = known.first(where: { $0.sizes.contains(size) }) else { throw Problem(words: "A file is there, but it matches no release") }
            return OutletReading(version: hit.version, note: "The file is as large as in the release", checkedAt: now)
        }
        let page = try await text(address)
        guard let hit = known.first(where: { page.range(of: "(?<![\\d.])\(NSRegularExpression.escapedPattern(for: $0.version.description))(?![\\d]|\\.\\d)", options: .regularExpression) != nil }) else { throw Problem(words: "The page names no version") }
        return OutletReading(version: hit.version, note: "The page names \(hit.version)", checkedAt: now)
    }

    /// Sparkle feeds, and the small files that Electron and Tauri apps read.
    static func feedVersions(_ text: String) -> [Version] {
        // An entry with a channel, such as a beta, is not offered to everyone.
        let text = text.components(separatedBy: "</item>").filter { !$0.contains("<sparkle:channel>") }.joined(separator: "</item>")
        let sparkle = text.matches(of: "shortVersionString(?:>|=\")\\s*([^<\"]+)").compactMap { Version($0[1]) }
        if !sparkle.isEmpty { return sparkle }
        return text.matches(of: "(?m)^\\s*\"?version\"?\\s*:\\s*[\"']?([0-9][0-9A-Za-z.-]*)").compactMap { Version($0[1]) }
    }

    private func json(_ address: String, _ path: [String], _ note: String, _ now: Date) async throws -> OutletReading {
        let body = Data(try await text(address).utf8)
        var value: Any? = try? JSONSerialization.jsonObject(with: body)
        for key in path { value = (value as? [String: Any])?[key] }
        guard let found = (value as? String).flatMap({ Version($0) }) else { throw Problem(words: "It names no version") }
        return OutletReading(version: found, note: note, checkedAt: now)
    }

    private func homebrew(_ address: String, _ now: Date) async throws -> OutletReading {
        let parts = address.split(separator: "/").map(String.init)
        guard parts.count == 3 else {
            if let cask = try? await json("https://formulae.brew.sh/api/cask/\(address).json", ["version"], "What brew install gives", now) { return cask }
            return try await json("https://formulae.brew.sh/api/formula/\(address).json", ["versions", "stable"], "What brew install gives", now)
        }
        let tap = parts[1].hasPrefix("homebrew-") ? parts[1] : "homebrew-" + parts[1]
        for folder in ["Casks", "Formula", "Casks/\(parts[2].prefix(1))", "Formula/\(parts[2].prefix(1))"] {
            let (data, response) = try await ask("GET", "https://raw.githubusercontent.com/\(parts[0])/\(tap)/HEAD/\(folder)/\(parts[2]).rb")
            guard response.statusCode == 200 else { continue }
            let text = String(decoding: data, as: UTF8.self)
            guard let found = Self.brewVersion(text) else { throw Problem(words: "The formula names no version") }
            return OutletReading(version: found, note: "What brew install gives", checkedAt: now)
        }
        throw Problem(words: "The tap does not have it, or is private")
    }

    static func brewVersion(_ text: String) -> Version? {
        if let hit = text.matches(of: "(?m)^\\s*version\\s+[\"']([^\"',]+)").first { return Version(hit[1]) }
        // A formula often leaves the version to the address of the file.
        return text.matches(of: "(?m)^\\s*url\\s+[\"'][^\"']*?[/_-]v?(\\d+\\.\\d+(?:\\.\\d+)?)(?:[/_.-]|\\.tar)").first.flatMap { Version($0[1]) }
    }

    private func docker(_ address: String, _ now: Date) async throws -> OutletReading {
        struct Answer: Decodable { struct Tag: Decodable { var name: String }; var results: [Tag] }
        let name = address.contains("/") ? address : "library/\(address)"
        let body = Data(try await text("https://hub.docker.com/v2/repositories/\(name)/tags?page_size=50&ordering=last_updated").utf8)
        guard let answer = try? JSONDecoder().decode(Answer.self, from: body) else { throw Problem(words: "It names no version") }
        guard let top = answer.results.compactMap({ Version($0.name) }).filter({ $0.extra == nil }).max() else { throw Problem(words: "No tag is a version") }
        return OutletReading(version: top, note: "The newest tag that is a version", checkedAt: now)
    }
}
