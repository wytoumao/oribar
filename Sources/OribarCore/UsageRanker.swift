import Foundation

public enum UsageFeature: String, Codable, Hashable, Sendable, CaseIterable {
    case launcher
    case clipboard
    case translate
    case screenshotTranslate
    case ocr
    case screenshot
    case notes
    case vault
    case aiChat
    case windowManagement
}

public struct UsageRecord: Codable, Hashable, Sendable {
    public let itemID: String
    public var launchCount: Int
    public var lastUsedAt: Date
    public var customAlias: String?

    public init(
        itemID: String,
        launchCount: Int = 0,
        lastUsedAt: Date = Date(),
        customAlias: String? = nil
    ) {
        self.itemID = itemID
        self.launchCount = launchCount
        self.lastUsedAt = lastUsedAt
        self.customAlias = customAlias
    }
}

public struct DailyUsageStat: Codable, Hashable, Sendable {
    public let date: String // yyyy-MM-dd
    public var counts: [UsageFeature: Int]

    public init(date: String, counts: [UsageFeature: Int] = [:]) {
        self.date = date
        self.counts = counts
    }

    public var total: Int {
        counts.values.reduce(0, +)
    }
}

/// Frecency ranking engine combining recency exponential decay, log frequency,
/// custom aliases (pinned to rank 1), per-item shortcuts, and daily heatmap tracking.
public final class UsageRanker: @unchecked Sendable {
    private static let dailyStatsKey = "oribar.daily_usage_stats.v1"

    private let store: SQLiteStore
    private let lock = NSLock()
    private let halfLifeHours: Double
    private var cachedRecords: [String: UsageRecord]?
    private var cachedDailyStats: [DailyUsageStat]?

    private static let dayFormatter: DateFormatter = {
        let df = DateFormatter()
        df.calendar = Calendar(identifier: .gregorian)
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        return df
    }()

    public init(store: SQLiteStore, halfLifeHours: Double = 72.0) throws {
        self.store = store
        self.halfLifeHours = halfLifeHours
        try store.execute("""
            CREATE TABLE IF NOT EXISTS usage_stats (
                item_id TEXT NOT NULL PRIMARY KEY,
                launch_count INTEGER NOT NULL DEFAULT 0,
                last_used_at REAL NOT NULL DEFAULT 0,
                custom_alias TEXT
            );
            """)
    }

    public func recordLaunch(itemID: String, at date: Date = Date()) throws {
        let ts = date.timeIntervalSince1970
        lock.lock()
        defer { lock.unlock() }
        try store.execute("""
            INSERT INTO usage_stats (item_id, launch_count, last_used_at, custom_alias)
            VALUES (?, 1, ?, NULL)
            ON CONFLICT(item_id) DO UPDATE SET
                launch_count = usage_stats.launch_count + 1,
                last_used_at = MAX(usage_stats.last_used_at, excluded.last_used_at);
            """, parameters: [.text(itemID), .double(ts)])

        if var map = cachedRecords {
            if var existing = map[itemID] {
                existing.launchCount += 1
                if date > existing.lastUsedAt {
                    existing.lastUsedAt = date
                }
                map[itemID] = existing
            } else {
                map[itemID] = UsageRecord(itemID: itemID, launchCount: 1, lastUsedAt: date, customAlias: nil)
            }
            cachedRecords = map
        }
    }

    public func setAlias(_ alias: String?, forItemID itemID: String) throws {
        let normalized = alias?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedAlias = (normalized?.isEmpty == false) ? normalized : nil
        let sqlVal: SQLiteValue = resolvedAlias.map { .text($0) } ?? .null
        lock.lock()
        defer { lock.unlock() }
        try store.execute("""
            INSERT INTO usage_stats (item_id, launch_count, last_used_at, custom_alias)
            VALUES (?, 0, 0, ?)
            ON CONFLICT(item_id) DO UPDATE SET
                custom_alias = excluded.custom_alias;
            """, parameters: [.text(itemID), sqlVal])

        if var map = cachedRecords {
            if var existing = map[itemID] {
                existing.customAlias = resolvedAlias
                map[itemID] = existing
            } else {
                map[itemID] = UsageRecord(
                    itemID: itemID,
                    launchCount: 0,
                    lastUsedAt: Date(timeIntervalSince1970: 0),
                    customAlias: resolvedAlias
                )
            }
            cachedRecords = map
        }
    }

    public func record(forItemID itemID: String) throws -> UsageRecord? {
        lock.lock()
        if let cached = cachedRecords {
            let hit = cached[itemID]
            lock.unlock()
            return hit
        }
        lock.unlock()

        let rows = try store.query(
            "SELECT item_id, launch_count, last_used_at, custom_alias FROM usage_stats WHERE item_id = ? LIMIT 1;",
            parameters: [.text(itemID)]
        )
        guard let row = rows.first else { return nil }
        return UsageRecord(
            itemID: row.text("item_id") ?? itemID,
            launchCount: Int(row.int("launch_count") ?? 0),
            lastUsedAt: Date(timeIntervalSince1970: row.double("last_used_at") ?? 0),
            customAlias: row.text("custom_alias")
        )
    }

    public func allRecords() throws -> [String: UsageRecord] {
        lock.lock()
        if let cached = cachedRecords {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let rows = try store.query("SELECT item_id, launch_count, last_used_at, custom_alias FROM usage_stats;")
        var dict: [String: UsageRecord] = [:]
        dict.reserveCapacity(rows.count)
        for row in rows {
            guard let id = row.text("item_id") else { continue }
            dict[id] = UsageRecord(
                itemID: id,
                launchCount: Int(row.int("launch_count") ?? 0),
                lastUsedAt: Date(timeIntervalSince1970: row.double("last_used_at") ?? 0),
                customAlias: row.text("custom_alias")
            )
        }
        lock.lock()
        if cachedRecords == nil {
            cachedRecords = dict
        }
        let resolved = cachedRecords ?? dict
        lock.unlock()
        return resolved
    }

    /// Computes frecency score: `log2(1 + launchCount) * 120 * exp(-ageHours / halfLifeHours)`.
    public func frecencyScore(for record: UsageRecord, now: Date = Date()) -> Double {
        guard record.launchCount > 0 else { return 0 }
        let ageHours = max(0, now.timeIntervalSince(record.lastUsedAt) / 3600.0)
        let decay = exp(-ageHours / halfLifeHours)
        let freqBoost = log2(1.0 + Double(record.launchCount)) * 120.0
        return freqBoost * decay
    }

    /// Ranks `items` using match score + frecency + custom alias priority (exact alias match pins to #1).
    public func rank(
        items: [SearchItem],
        query: String,
        configuredAliases: [CustomAliasConfig] = [],
        now: Date = Date()
    ) -> [SearchItem] {
        let records = (try? allRecords()) ?? [:]
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        // Map itemID -> aliases (both stored in SQLite and configured in Settings)
        var aliasMap: [String: [String]] = [:]
        for (id, rec) in records {
            if let alias = rec.customAlias?.lowercased(), !alias.isEmpty {
                aliasMap[id, default: []].append(alias)
            }
        }
        for cfg in configuredAliases where !cfg.alias.isEmpty {
            aliasMap[cfg.targetItemID, default: []].append(cfg.alias.lowercased())
        }

        let scored: [SearchItem] = items.map { item in
            var copy = item
            var totalScore = item.score

            if let rec = records[item.id] {
                totalScore += frecencyScore(for: rec, now: now)
            }

            let itemAliases = (aliasMap[item.id] ?? []) + (item.alias.map { [$0.lowercased()] } ?? [])
            if !trimmedQuery.isEmpty {
                if itemAliases.contains(trimmedQuery) {
                    totalScore += 5000.0 // Pin exact alias match to rank #1
                } else if itemAliases.contains(where: { $0.hasPrefix(trimmedQuery) }) {
                    totalScore += 1500.0
                }
            }

            copy.score = totalScore
            return copy
        }

        return scored.sorted { lhs, rhs in
            if lhs.score != rhs.score {
                return lhs.score > rhs.score
            }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
    }

    // MARK: - Daily Heatmap & Medal Level

    public func recordFeatureUsage(_ feature: UsageFeature, at date: Date = Date()) throws {
        lock.lock()
        defer { lock.unlock() }
        let dayKey = Self.dayFormatter.string(from: date)
        var stats = cachedDailyStats ?? (try? store.codable([DailyUsageStat].self, forKey: Self.dailyStatsKey)) ?? []
        if let idx = stats.firstIndex(where: { $0.date == dayKey }) {
            stats[idx].counts[feature, default: 0] += 1
        } else {
            stats.append(DailyUsageStat(date: dayKey, counts: [feature: 1]))
        }
        try store.setCodable(stats, forKey: Self.dailyStatsKey)
        cachedDailyStats = stats
    }

    public func dailyUsageStats() -> [DailyUsageStat] {
        lock.lock()
        if let cached = cachedDailyStats {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let loaded = (try? store.codable([DailyUsageStat].self, forKey: Self.dailyStatsKey)) ?? []
        lock.lock()
        if cachedDailyStats == nil {
            cachedDailyStats = loaded
        }
        let resolved = cachedDailyStats ?? loaded
        lock.unlock()
        return resolved
    }

    public func totalUsageCount() -> Int {
        dailyUsageStats().reduce(0) { $0 + $1.total }
    }

    /// Returns the displayed milestone badge number (`0`, `10`, `50`, `100`, `300`, `500`, `1000`, ...).
    public func usageMedalMilestone() -> Int {
        let total = totalUsageCount()
        let milestones = [1000, 500, 300, 100, 50, 10]
        for m in milestones where total >= m {
            return m
        }
        return total
    }
}
