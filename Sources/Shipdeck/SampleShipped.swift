import Foundation
import ShipdeckCore

extension SampleData {
    /// Sixty invented days of merges and releases.
    static func shipped(_ names: [(repo: Repo, weight: Double)], now: Date) -> ShippedData {
        var seed: UInt64 = 11
        func roll() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double((seed >> 33) % 10_000) / 10_000 }
        let titles = [
            "Show battery and heat in the device list", "Pair a new device with a QR code", "Shorten the writing checklist", "Keep colors when output goes to a file", "Search notes by place", "Ask before overwriting a profile",
            "Sort drafts by last edit", "Fix the crash on machines without a GPU", "Load map tiles in the background", "Remember the window size", "Explain pairing in the read-me", "Speed up the first launch",
            "Add a dark icon", "Test on Windows on Arm", "Say why a device went offline", "Drop the old settings format", "Retry uploads after a lost connection", "Copy a link to a layer",
        ]
        let branches = ["claude/", "claude/", "claude/", "codex/", "codex/", "cursor/", ""]
        let calendar = Calendar.current, midnight = calendar.startOfDay(for: now)
        var pulls: [MergedPull] = [], at = 0
        for back in 0..<61 {
            let day = calendar.date(byAdding: .day, value: -back, to: midnight)!, isWeekend = calendar.isDateInWeekend(day)
            for (repo, weight) in names {
                for _ in 0..<Int(roll() * 3.2 * weight * (isWeekend ? 0.5 : 1) + 0.2) {
                    let end = back == 0 ? now.timeIntervalSince(midnight) : 86_400, merged = day.addingTimeInterval(min(end * (0.35 + roll() * 0.6), 80_000)), branch = branches[Int(roll() * 6.99)]
                    at += 1
                    pulls.append(MergedPull(
                        repo: repo.fullName, number: 300 - at, title: titles[at % titles.count], author: "avery-lane", branch: branch + "x", additions: 20 + Int(roll() * 280), deletions: Int(roll() * 110),
                        createdAt: merged.addingTimeInterval(-1200 - roll() * roll() * 60_000), mergedAt: merged, isGreen: roll() > 0.05
                    ))
                }
            }
        }
        func release(_ i: Int, _ tag: String, _ name: String, _ hours: Double) -> ShippedRelease { ShippedRelease(repo: names[i].repo.fullName, releaseID: i, name: name, tag: tag, date: now.addingTimeInterval(-hours * 3600)) }
        let releases = [release(5, "v1.4", "Lamplight 1.4", 0.4), release(1, "v0.9.2", "kiln 0.9.2", 50), release(0, "v1.3.0", "Tidewater 1.3", 98), release(1, "v0.9.1", "kiln 0.9.1", 330), release(4, "v3.0", "Press Kit 3", 500), release(5, "v1.3", "Lamplight 1.3", 560)]
        var commits: [String: [Int]] = [:]
        for (i, item) in names.enumerated() {
            commits[item.repo.fullName] = Period.allCases.map { p in pulls.filter { $0.repo == item.repo.fullName && $0.mergedAt >= p.start(now, calendar) }.count * 3 + i }
        }
        return ShippedData(pulls: pulls, releases: releases, commits: commits, readAt: now)
    }
}
