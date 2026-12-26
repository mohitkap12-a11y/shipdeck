import Foundation

/// A pull request that was merged, with what the dashboard counts.
public struct MergedPull: Codable, Hashable, Identifiable, Sendable {
    public var repo: String
    public var number: Int
    public var title: String
    public var author: String
    public var branch: String
    public var additions: Int
    public var deletions: Int
    public var createdAt: Date
    public var mergedAt: Date
    /// Whether the checks of its last commit passed. nil when it had none.
    public var isGreen: Bool?
    public var isPrivate: Bool
    public var id: String { "\(repo)#\(number)" }

    public init(repo: String, number: Int, title: String, author: String, branch: String, additions: Int, deletions: Int, createdAt: Date, mergedAt: Date, isGreen: Bool? = true, isPrivate: Bool = false) {
        self.repo = repo
        self.number = number
        self.title = title
        self.author = author
        self.branch = branch
        self.additions = additions
        self.deletions = deletions
        self.createdAt = createdAt
        self.mergedAt = mergedAt
        self.isGreen = isGreen
        self.isPrivate = isPrivate
    }
}

public struct ShippedRelease: Codable, Hashable, Identifiable, Sendable {
    public var repo: String
    public var releaseID: Int
    public var name: String
    public var tag: String
    public var date: Date
    public var isPrivate: Bool
    public var id: String { "\(repo)@\(tag)" }
    public init(repo: String, releaseID: Int, name: String, tag: String, date: Date, isPrivate: Bool = false) { self.repo = repo; self.releaseID = releaseID; self.name = name; self.tag = tag; self.date = date; self.isPrivate = isPrivate }
}

public enum Period: String, CaseIterable, Codable, Sendable {
    case today, week, month
    public var title: String { self == .today ? "Today" : self == .week ? "Week" : "Month" }
    public var days: Int { self == .today ? 1 : self == .week ? 7 : 30 }
    public var words: String { self == .today ? "today" : self == .week ? "in the last 7 days" : "in the last 30 days" }
    public var before: String { self == .today ? "yesterday" : self == .week ? "the 7 days before" : "the 30 days before" }

    public func start(_ now: Date, _ calendar: Calendar) -> Date { calendar.date(byAdding: .day, value: 1 - days, to: calendar.startOfDay(for: now))! }
}

/// What GitHub said about the last 60 days of one account.
public struct ShippedData: Codable, Hashable, Sendable {
    public var pulls: [MergedPull]
    public var releases: [ShippedRelease]
    /// Commits on the default branch by repository: today, in 7 days and in 30 days.
    public var commits: [String: [Int]]
    public var privateRepos: Set<String>
    public var readAt: Date
    public init(pulls: [MergedPull] = [], releases: [ShippedRelease] = [], commits: [String: [Int]] = [:], privateRepos: Set<String> = [], readAt: Date) { self.privateRepos = privateRepos; self.pulls = pulls; self.releases = releases; self.commits = commits; self.readAt = readAt }
}

/// The dashboard's numbers. Everything on it comes from the same lists, so they always add up.
public struct ShippedReport: Equatable, Sendable {
    public struct Author: Equatable, Identifiable, Sendable { public var name: String; public var merged: Int; public var median: TimeInterval?; public var id: String { name } }
    public struct Row: Equatable, Identifiable, Sendable {
        public var repo: String
        public var merged = 0, commits = 0, releases = 0, additions = 0, deletions = 0
        /// Merges for each day, oldest first. At least 14 days, so a line has something to show.
        public var trend: [Int] = []
        public var id: String { repo }
        public var name: String { String(repo.split(separator: "/").last ?? "") }
    }
    /// One bar: an hour of today, or a day. The parts follow `authors`.
    public struct Slot: Equatable, Identifiable, Sendable { public var start: Date; public var parts: [Int]; public var id: Date { start }; public var total: Int { parts.reduce(0, +) } }

    public var period: Period
    public var from: Date
    public var to: Date
    public var pulls: [MergedPull]
    public var releases: [ShippedRelease]
    public var mergedBefore: Int
    public var commits: Int
    public var additions: Int
    public var deletions: Int
    public var medianToMerge: TimeInterval?
    /// Share of merged pull requests whose checks had passed, of those that had any.
    public var greenShare: Double?
    public var authors: [Author]
    public var slots: [Slot]
    public var rows: [Row]
    public var repoCount: Int { rows.filter { $0.merged > 0 || $0.releases > 0 }.count }

    public static func make(_ all: [ShippedData], period: Period, now: Date, me: Set<String>, hidesPrivate: Bool = false, calendar: Calendar = .current) -> ShippedReport {
        let from = period.start(now, calendar), before = calendar.date(byAdding: .day, value: -period.days, to: from)!
        func once<T: Identifiable>(_ list: [T]) -> [T] { var seen = Set<T.ID>(); return list.filter { seen.insert($0.id).inserted } }
        let known = once(all.flatMap(\.pulls)).filter { !hidesPrivate || !$0.isPrivate }
        let pulls = known.filter { $0.mergedAt >= from && $0.mergedAt <= now }.sorted { $0.mergedAt > $1.mergedAt }
        let releases = once(all.flatMap(\.releases)).filter { $0.date >= from && $0.date <= now && (!hidesPrivate || !$0.isPrivate) }.sorted { $0.date > $1.date }

        func who(_ p: MergedPull) -> String { Agent.detect(login: p.author, branch: p.branch)?.name ?? (me.contains(p.author.lowercased()) ? "You" : p.author) }
        func median(_ list: [MergedPull]) -> TimeInterval? {
            let t = list.map { $0.mergedAt.timeIntervalSince($0.createdAt) }.sorted()
            return t.isEmpty ? nil : t.count % 2 == 1 ? t[t.count / 2] : (t[t.count / 2 - 1] + t[t.count / 2]) / 2
        }
        let groups = Dictionary(grouping: pulls, by: who).sorted { ($0.value.count, $1.key) > ($1.value.count, $0.key) }
        // Five colors can be told apart. More authors share the last one.
        let named = groups.count > 5 ? Array(groups.prefix(4)) : groups, others = groups.dropFirst(named.count).flatMap(\.value)
        var authors = named.map { Author(name: $0.key, merged: $0.value.count, median: median($0.value)) }
        if !others.isEmpty { authors.append(Author(name: "Others", merged: others.count, median: median(others))) }
        let place = Dictionary(uniqueKeysWithValues: named.enumerated().map { ($1.key, $0) })

        // Today by the hour, from 8 or the first merge to now. Else one bar a day.
        let unit: Calendar.Component = period == .today ? .hour : .day
        var at = from
        if period == .today {
            let eight = calendar.date(bySettingHour: 8, minute: 0, second: 0, of: now)!, first = pulls.last.map { calendar.dateInterval(of: .hour, for: $0.mergedAt)!.start } ?? now
            at = min(eight, first, calendar.dateInterval(of: .hour, for: now)!.start)
        }
        var slots: [Slot] = []
        while at <= now { slots.append(Slot(start: at, parts: Array(repeating: 0, count: authors.count))); at = calendar.date(byAdding: unit, value: 1, to: at)! }
        for p in pulls { if let i = slots.lastIndex(where: { $0.start <= p.mergedAt }) { slots[i].parts[place[who(p)] ?? authors.count - 1] += 1 } }

        let trendDays = max(period.days, 14), trendFrom = calendar.date(byAdding: .day, value: 1 - trendDays, to: calendar.startOfDay(for: now))!
        var rows: [String: Row] = [:]
        func row(_ repo: String, _ change: (inout Row) -> Void) { var r = rows[repo] ?? Row(repo: repo, trend: Array(repeating: 0, count: trendDays)); change(&r); rows[repo] = r }
        for p in pulls { row(p.repo) { $0.merged += 1; $0.additions += p.additions; $0.deletions += p.deletions } }
        for r in releases { row(r.repo) { $0.releases += 1 } }
        let column = Period.allCases.firstIndex(of: period)!, secret = hidesPrivate ? all.reduce(into: Set<String>()) { $0.formUnion($1.privateRepos) } : []
        for (repo, counts) in all.reduce(into: [String: [Int]](), { $0.merge($1.commits) { a, _ in a } }) where counts.count == 3 && counts[column] > 0 && !secret.contains(repo) { row(repo) { $0.commits = counts[column] } }
        for p in known where p.mergedAt >= trendFrom && p.mergedAt <= now && rows[p.repo] != nil {
            let day = calendar.dateComponents([.day], from: trendFrom, to: calendar.startOfDay(for: p.mergedAt)).day ?? 0
            row(p.repo) { if $0.trend.indices.contains(day) { $0.trend[day] += 1 } }
        }
        let list = rows.values.sorted { ($0.merged, $0.releases, $0.commits, $1.repo) > ($1.merged, $1.releases, $1.commits, $0.repo) }
        let checked = pulls.compactMap(\.isGreen)

        return ShippedReport(
            period: period, from: from, to: now, pulls: pulls, releases: releases, mergedBefore: known.filter { $0.mergedAt >= before && $0.mergedAt < from }.count,
            commits: list.reduce(0) { $0 + $1.commits }, additions: list.reduce(0) { $0 + $1.additions }, deletions: list.reduce(0) { $0 + $1.deletions }, medianToMerge: median(pulls),
            greenShare: checked.isEmpty ? nil : Double(checked.filter { $0 }.count) / Double(checked.count), authors: authors, slots: slots, rows: list
        )
    }

    // MARK: In words

    private static func count(_ n: Int, _ one: String, _ many: String) -> String { n == 1 ? "1 \(one)" : "\(n) \(many)" }

    public var headline: String {
        if pulls.isEmpty, releases.isEmpty { return period == .today ? "Nothing merged yet today" : "Nothing merged \(period.words)" }
        if pulls.isEmpty { return "You shipped \(Self.count(releases.count, "release", "releases")) \(period.words)" }
        return "You shipped \(Self.count(pulls.count, "pull request", "pull requests")) in \(Self.count(Set(pulls.map(\.repo)).count, "repository", "repositories")) \(period.words)"
    }

    public var comparison: String {
        let diff = pulls.count - mergedBefore
        // A day that has just begun would always lose against a full one.
        var out = period == .today ? "Yesterday it was \(mergedBefore)." : diff == 0 ? "As many as in \(period.before)." : "\(abs(diff)) \(diff > 0 ? "more" : "fewer") than in \(period.before)."
        if !releases.isEmpty { out += " \(Self.count(releases.count, "release", "releases")) went out." }
        if let top = rows.first, top.merged > 1, rows.count > 1, top.merged * 3 > pulls.count { out += " Most of the work was in \(top.name)." }
        return out
    }

    /// The text to share. Markdown for GitHub, Notion or a blog, plain for a chat.
    public func recap(markdown: Bool, dates: String, limit: Int = 12) -> String {
        func clean(_ s: String) -> String { markdown ? s.replacingOccurrences(of: "([\\\\`*_\\[\\]<>])", with: "\\\\$1", options: .regularExpression) : s }
        var out = [(markdown ? "## " : "") + "Shipped, \(dates)", ""]
        out.append([Self.count(pulls.count, "pull request", "pull requests"), releases.isEmpty ? nil : Self.count(releases.count, "release", "releases")].compactMap { $0 }.joined(separator: " and ") + ", in \(Self.count(repoCount, "repository", "repositories")).")
        for row in rows where row.merged > 0 || row.releases > 0 {
            let tags = releases.filter { $0.repo == row.repo }.map(\.tag)
            out += ["", (markdown ? "### " : "") + clean(row.name) + (tags.isEmpty ? "" : ", released \(tags.map(clean).joined(separator: ", "))")]
            let mine = pulls.filter { $0.repo == row.repo }
            out += mine.prefix(limit).map { "- \(clean($0.title))" }
            if mine.count > limit { out.append("- and \(mine.count - limit) more") }
        }
        return out.joined(separator: "\n") + "\n"
    }
}

extension GitHubClient {
    /// What `login` shipped in the last 60 days. With earlier data, reads only what is new since then.
    public func shipped(_ login: String, repos: [Repo], since old: ShippedData?, now: Date = Date(), calendar: Calendar = .current) async throws -> ShippedData {
        let edge = calendar.date(byAdding: .day, value: -61, to: calendar.startOfDay(for: now))!
        // Two days of overlap: search can be late with a merge.
        let from = max(edge, old.map { $0.readAt.addingTimeInterval(-2 * 86_400) } ?? edge)
        var pulls: [String: MergedPull] = [:]
        for p in old?.pulls ?? [] where p.mergedAt >= edge { pulls[p.id] = p }

        // Search never gives more than 1,000 answers, so a long time is asked for in pieces.
        var start = from
        while start <= now {
            let end = min(start.addingTimeInterval(15 * 86_400), now.addingTimeInterval(86_400))
            let span = "is:pr is:merged merged:\(GitHubDate.text(start))..\(GitHubDate.text(end))"
            for who in ["user:\(login)", "author:\(login) -user:\(login)"] { for p in try await merged("\(span) \(who)") { pulls[p.id] = p } }
            start = end.addingTimeInterval(1)
        }

        let active = repos.filter { ($0.pushedAt ?? .distantPast) >= edge }.sorted { ($0.pushedAt ?? .distantPast) > ($1.pushedAt ?? .distantPast) }.prefix(100)
        var releases: [ShippedRelease] = [], commits: [String: [Int]] = [:]
        for i in stride(from: 0, to: active.count, by: 20) {
            let part = Array(active[active.startIndex + i..<min(active.startIndex + i + 20, active.endIndex)])
            for (repo, answer) in try await counts(part, now: now, calendar: calendar) {
                commits[repo.fullName] = answer.0
                releases += answer.1.filter { $0.date >= edge }
            }
        }
        return ShippedData(pulls: pulls.values.sorted { $0.mergedAt > $1.mergedAt }, releases: releases, commits: commits, privateRepos: Set(repos.filter(\.isPrivate).map(\.fullName)), readAt: now)
    }

    private func merged(_ words: String) async throws -> [MergedPull] {
        struct Node: Decodable, Sendable {
            struct Name: Decodable, Sendable { var nameWithOwner: String; var isPrivate: Bool }
            struct Person: Decodable, Sendable { var login: String; var __typename: String? }
            struct Commits: Decodable, Sendable { struct Item: Decodable, Sendable { struct Commit: Decodable, Sendable { struct Roll: Decodable, Sendable { var state: String }; var statusCheckRollup: Roll? }; var commit: Commit }; var nodes: [Item?]? }
            var number: Int?; var title: String?; var headRefName: String?; var additions: Int?; var deletions: Int?; var createdAt: Date?; var mergedAt: Date?
            var author: Person?; var repository: Name?; var commits: Commits?
        }
        struct Answer: Decodable, Sendable { struct Hits: Decodable, Sendable { struct Page: Decodable, Sendable { var hasNextPage: Bool; var endCursor: String? }; var nodes: [Node?]?; var pageInfo: Page }; var search: Hits }
        var out: [MergedPull] = [], cursor: JSON = .null
        for _ in 0..<10 {
            let answer: Answer = try await ask("""
            query($q: String!, $after: String) { search(type: ISSUE, first: 100, query: $q, after: $after) { pageInfo { hasNextPage endCursor } nodes { ... on PullRequest {
              number title headRefName additions deletions createdAt mergedAt author { login __typename } repository { nameWithOwner isPrivate }
              commits(last: 1) { nodes { commit { statusCheckRollup { state } } } }
            } } } }
            """, variables: ["q": .string(words), "after": cursor], allowsGaps: true)
            for case let n? in answer.search.nodes ?? [] {
                guard let repo = n.repository, let number = n.number, let created = n.createdAt, let merged = n.mergedAt else { continue }
                let state = n.commits?.nodes?.first??.commit.statusCheckRollup?.state
                out.append(MergedPull(
                    repo: repo.nameWithOwner, number: number, title: n.title ?? "", author: (n.author?.login ?? "ghost") + (n.author?.__typename == "Bot" ? "[bot]" : ""), branch: n.headRefName ?? "",
                    additions: n.additions ?? 0, deletions: n.deletions ?? 0, createdAt: created, mergedAt: merged, isGreen: state == "SUCCESS" ? true : state == "FAILURE" || state == "ERROR" ? false : nil, isPrivate: repo.isPrivate
                ))
            }
            guard answer.search.pageInfo.hasNextPage, let next = answer.search.pageInfo.endCursor else { break }
            cursor = .string(next)
        }
        return out
    }

    private func counts(_ repos: [Repo], now: Date, calendar: Calendar) async throws -> [(Repo, ([Int], [ShippedRelease]))] {
        struct Total: Decodable, Sendable { var totalCount: Int }
        struct Item: Decodable, Sendable {
            struct Branch: Decodable, Sendable { struct Target: Decodable, Sendable { var today: Total?; var week: Total?; var month: Total? }; var target: Target? }
            struct Releases: Decodable, Sendable { struct Node: Decodable, Sendable { var databaseId: Int?; var name: String?; var tagName: String; var publishedAt: Date?; var isDraft: Bool }; var nodes: [Node?]? }
            var defaultBranchRef: Branch?; var releases: Releases?
        }
        var variables: [String: JSON] = [:], names: [String] = [], body: [String] = []
        for p in Period.allCases { variables[p.rawValue] = .string(GitHubDate.text(p.start(now, calendar))) }
        for (i, repo) in repos.enumerated() {
            variables["o\(i)"] = .string(repo.owner)
            variables["n\(i)"] = .string(repo.name)
            names.append("$o\(i): String!, $n\(i): String!")
            body.append("r\(i): repository(owner: $o\(i), name: $n\(i)) { ...f }")
        }
        let answer: [String: Item?] = try await ask("""
        query($today: GitTimestamp!, $week: GitTimestamp!, $month: GitTimestamp!, \(names.joined(separator: ", "))) { \(body.joined(separator: " ")) }
        fragment f on Repository {
          defaultBranchRef { target { ... on Commit { today: history(since: $today) { totalCount } week: history(since: $week) { totalCount } month: history(since: $month) { totalCount } } } }
          releases(first: 40, orderBy: {field: CREATED_AT, direction: DESC}) { nodes { databaseId name tagName publishedAt isDraft } }
        }
        """, variables: variables, allowsGaps: true)
        return repos.enumerated().compactMap { i, repo in
            guard case let item?? = answer["r\(i)"] else { return nil }
            let t = item.defaultBranchRef?.target
            let releases = (item.releases?.nodes ?? []).compactMap { n -> ShippedRelease? in
                guard let n, !n.isDraft, let date = n.publishedAt else { return nil }
                return ShippedRelease(repo: repo.fullName, releaseID: n.databaseId ?? 0, name: n.name?.isEmpty == false ? n.name! : n.tagName, tag: n.tagName, date: date, isPrivate: repo.isPrivate)
            }
            return (repo, ([t?.today?.totalCount ?? 0, t?.week?.totalCount ?? 0, t?.month?.totalCount ?? 0], releases))
        }
    }
}
