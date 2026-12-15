import Foundation
import OribarCore

/// Grouped search results ready for `OribarUI` rendering (`应用结果`, `文档结果`, `默认搜索`).
public struct SearchSection: Identifiable, Hashable, Sendable {
    public var id: SearchSectionGroup { group }
    public let group: SearchSectionGroup
    public let items: [SearchItem]

    public init(group: SearchSectionGroup, items: [SearchItem]) {
        self.group = group
        self.items = items
    }
}

/// Complete aggregated output including section grouping and timing telemetry.
public struct AggregatedSearchResponse: Sendable {
    public let query: SearchQuery
    public let items: [SearchItem]
    public let sections: [SearchSection]
    public let durationMs: Double
    public let wasCacheHit: Bool

    public init(
        query: SearchQuery,
        items: [SearchItem],
        sections: [SearchSection],
        durationMs: Double,
        wasCacheHit: Bool
    ) {
        self.query = query
        self.items = items
        self.sections = sections
        self.durationMs = durationMs
        self.wasCacheHit = wasCacheHit
    }
}

/// High-speed query coordinator aggregating all `OribarSearch` and external `SearchProvider` modules,
/// applying Pinyin/boolean/prefix/mode routing, custom aliases, per-item hotkeys, and `UsageRanker` frecency.
public final class SearchAggregator: @unchecked Sendable {
    private struct CacheKey: Hashable {
        let rawText: String
        let mode: SearchMode
        let activeExtensionID: String?
        let maxResults: Int
        let fuzzyAppSearch: Bool
        let preferredLanguage: String
        let searchEpoch: UInt64
    }

    private struct CacheEntry {
        let response: AggregatedSearchResponse
        let timestamp: Date
    }

    private let lock = NSLock()
    private var providers: [SearchProvider]
    private var providerByID: [String: SearchProvider] = [:]
    private var itemProviderMap: [String: String] = [:] // itemID -> providerID
    private var cache: [CacheKey: CacheEntry] = [:]
    private var searchHistory: [String] = []
    private var searchEpoch: UInt64 = 0

    public let settingsStore: SettingsStore
    public let usageRanker: UsageRanker?
    private let cacheTTL: TimeInterval
    private let maxCacheEntries: Int

    public init(
        providers: [SearchProvider] = [],
        settingsStore: SettingsStore = .shared,
        usageRanker: UsageRanker? = nil,
        cacheTTL: TimeInterval = 2.0,
        maxCacheEntries: Int = 256
    ) {
        self.providers = providers
        self.settingsStore = settingsStore
        self.usageRanker = usageRanker
        self.cacheTTL = cacheTTL
        self.maxCacheEntries = maxCacheEntries
        for p in providers {
            providerByID[p.providerID] = p
        }
    }

    public func registerProvider(_ provider: SearchProvider) {
        lock.lock()
        if let idx = providers.firstIndex(where: { $0.providerID == provider.providerID }) {
            providers[idx] = provider
        } else {
            providers.append(provider)
        }
        providerByID[provider.providerID] = provider
        searchEpoch &+= 1
        cache.removeAll()
        lock.unlock()
    }

    public func invalidateCache() {
        lock.lock()
        searchEpoch &+= 1
        cache.removeAll()
        lock.unlock()
    }

    public func recentQueryHistory() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return searchHistory
    }

    public func recordSearchQueryInHistory(_ queryText: String) {
        let trimmed = queryText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        lock.lock()
        searchHistory.removeAll { $0 == trimmed }
        searchHistory.insert(trimmed, at: 0)
        if searchHistory.count > 100 {
            searchHistory.removeLast(searchHistory.count - 100)
        }
        lock.unlock()
    }

    public func makeSearchContext(from snapshot: SettingsSnapshot? = nil) -> SearchContext {
        let snap = snapshot ?? settingsStore.snapshot
        return SearchContext(
            maxResults: snap.maxSearchResults,
            fuzzyAppSearch: snap.fuzzyAppSearch,
            appSearchPaths: snap.appSearchPaths,
            fileSearchPaths: snap.fileSearchPaths,
            exclusionPaths: snap.exclusionPaths,
            excludedFolderNames: Set(snap.excludedFolderNames),
            excludedSuffixes: snap.excludedSuffixes,
            preferredLanguage: snap.preferredLanguage
        )
    }

    /// Executes an aggregated search across all registered providers with <15ms cache fast-path.
    public func search(
        query: SearchQuery,
        context: SearchContext? = nil,
        bypassCache: Bool = false
    ) async -> AggregatedSearchResponse {
        let startNs = DispatchTime.now().uptimeNanoseconds
        let resolvedContext = context ?? makeSearchContext()

        let prep = prepareSearch(query: query, context: resolvedContext, bypassCache: bypassCache)
        if let hit = prep.cachedHit {
            let elapsedMs = Double(DispatchTime.now().uptimeNanoseconds - startNs) / 1_000_000.0
            return AggregatedSearchResponse(
                query: query,
                items: hit.items,
                sections: hit.sections,
                durationMs: elapsedMs,
                wasCacheHit: true
            )
        }
        let activeProviders = prep.providers
        let key = prep.cacheKey

        // Fan out to providers concurrently
        let batches: [(String, [SearchItem])] = await withTaskGroup(of: (String, [SearchItem]).self) { group in
            for provider in activeProviders {
                group.addTask {
                    let items = await provider.search(query: query, context: resolvedContext)
                    return (provider.providerID, items)
                }
            }
            var collected: [(String, [SearchItem])] = []
            for await pair in group {
                collected.append(pair)
            }
            return collected
        }

        if Task.isCancelled {
            let elapsedMs = Double(DispatchTime.now().uptimeNanoseconds - startNs) / 1_000_000.0
            return AggregatedSearchResponse(query: query, items: [], sections: [], durationMs: elapsedMs, wasCacheHit: false)
        }

        var mergedByID: [String: SearchItem] = [:]
        var ownership: [String: String] = [:]
        for (pid, items) in batches {
            for item in items {
                if let existing = mergedByID[item.id] {
                    if item.score > existing.score {
                        mergedByID[item.id] = item
                        ownership[item.id] = pid
                    }
                } else {
                    mergedByID[item.id] = item
                    ownership[item.id] = pid
                }
            }
        }

        var allItems = Array(mergedByID.values)

        // Resolve matching custom aliases even if the underlying provider didn't match the alias text against title
        let configuredAliases = settingsStore.snapshot.aliases
        let cleanLower = query.cleanText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !cleanLower.isEmpty {
            let matchingAliases = configuredAliases.filter { cfg in
                let a = cfg.alias.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                return !a.isEmpty && (a == cleanLower || a.hasPrefix(cleanLower))
            }
            let missingTargets = matchingAliases.filter { mergedByID[$0.targetItemID] == nil }
            if !missingTargets.isEmpty {
                for cfg in missingTargets {
                    let probeQueryText = cfg.displayName.isEmpty ? "" : cfg.displayName
                    let probeQuery = SearchQuery(rawText: probeQueryText, mode: query.mode, activeExtensionID: query.activeExtensionID)
                    for provider in activeProviders {
                        let candidates = await provider.search(query: probeQuery, context: resolvedContext)
                        if var matched = candidates.first(where: { $0.id == cfg.targetItemID }) {
                            matched.score += 1000.0
                            mergedByID[matched.id] = matched
                            ownership[matched.id] = provider.providerID
                            break
                        }
                    }
                }
                allItems = Array(mergedByID.values)
            }

            allItems = boostConfiguredAliases(
                items: allItems,
                aliases: configuredAliases,
                queryLower: cleanLower
            )
        }

        // Rank via UsageRanker (frecency + SQLite aliases + Settings aliases)
        let rankedItems: [SearchItem]
        if let usageRanker {
            rankedItems = usageRanker.rank(
                items: allItems,
                query: query.cleanText,
                configuredAliases: configuredAliases
            )
        } else {
            rankedItems = applyStaticAliasesAndSort(
                items: allItems,
                query: query.cleanText,
                configuredAliases: configuredAliases
            )
        }

        // Group into SearchSectionBuckets ordered according to SearchMode
        let (orderedItems, sections) = organizeByMode(
            items: rankedItems,
            mode: query.mode,
            maxResults: resolvedContext.maxResults
        )

        let elapsedMs = Double(DispatchTime.now().uptimeNanoseconds - startNs) / 1_000_000.0
        let response = AggregatedSearchResponse(
            query: query,
            items: orderedItems,
            sections: sections,
            durationMs: elapsedMs,
            wasCacheHit: false
        )

        storeSearchResult(response: response, cacheKey: key, ownership: ownership)
        return response
    }

    private func prepareSearch(
        query: SearchQuery,
        context: SearchContext,
        bypassCache: Bool
    ) -> (cacheKey: CacheKey, cachedHit: AggregatedSearchResponse?, providers: [SearchProvider]) {
        lock.lock()
        defer { lock.unlock() }
        let key = CacheKey(
            rawText: query.rawText,
            mode: query.mode,
            activeExtensionID: query.activeExtensionID,
            maxResults: context.maxResults,
            fuzzyAppSearch: context.fuzzyAppSearch,
            preferredLanguage: context.preferredLanguage,
            searchEpoch: searchEpoch
        )
        if !bypassCache, let hit = cache[key], Date().timeIntervalSince(hit.timestamp) < cacheTTL {
            return (key, hit.response, [])
        }
        return (key, nil, providers)
    }

    private func storeSearchResult(
        response: AggregatedSearchResponse,
        cacheKey: CacheKey,
        ownership: [String: String]
    ) {
        lock.lock()
        defer { lock.unlock() }
        for (itemID, pid) in ownership {
            itemProviderMap[itemID] = pid
        }
        if cache.count >= maxCacheEntries {
            cache.removeAll(keepingCapacity: true)
        }
        cache[cacheKey] = CacheEntry(response: response, timestamp: Date())
    }

    public func enterExtension(
        item: SearchItem,
        subQuery: String,
        context: SearchContext? = nil
    ) async -> [SearchItem] {
        let resolvedContext = context ?? makeSearchContext()
        if let owner = provider(for: item) {
            let items = await owner.enterExtension(item: item, subQuery: subQuery, context: resolvedContext)
            recordOwnership(items: items, providerID: owner.providerID)
            return items
        }
        return []
    }

    public func execute(action: ActionItem, on item: SearchItem) async throws -> ActionExecutionResult {
        if action.kind == .open || action.kind == .execute || action.kind == .openLink || action.kind == .runShortcut {
            try? usageRanker?.recordLaunch(itemID: item.id)
            try? usageRanker?.recordFeatureUsage(.launcher)
            invalidateCache()
        }
        if let owner = provider(for: item) {
            return try await owner.execute(action: action, on: item)
        }
        return ActionExecutionResult(shouldDismissLauncher: false)
    }

    /// Resolves a configured per-item hotkey (`CustomAliasConfig.openHotkey` or `enterExtensionHotkey`).
    public func aliasConfig(matchingHotkey hotkey: HotkeyDescriptor) -> (config: CustomAliasConfig, isEnterExtension: Bool)? {
        for alias in settingsStore.snapshot.aliases {
            if alias.openHotkey == hotkey {
                return (alias, false)
            }
            if alias.enterExtensionHotkey == hotkey {
                return (alias, true)
            }
        }
        return nil
    }

    // MARK: - Internal Helpers

    private func provider(for item: SearchItem) -> SearchProvider? {
        lock.lock()
        let ownerID = itemProviderMap[item.id]
        let owner = ownerID.flatMap { providerByID[$0] }
        let snapshotProviders = providers
        lock.unlock()

        if let owner { return owner }
        return snapshotProviders.first { $0.supportedCategories.contains(item.category) }
    }

    private func recordOwnership(items: [SearchItem], providerID: String) {
        lock.lock()
        for item in items {
            itemProviderMap[item.id] = providerID
        }
        lock.unlock()
    }

    private func boostConfiguredAliases(
        items: [SearchItem],
        aliases: [CustomAliasConfig],
        queryLower: String
    ) -> [SearchItem] {
        let aliasByTarget = Dictionary(grouping: aliases, by: \.targetItemID)
        return items.map { item in
            guard let cfgs = aliasByTarget[item.id] else { return item }
            var copy = item
            for cfg in cfgs {
                let a = cfg.alias.lowercased()
                if a == queryLower {
                    copy.score += 4500.0
                } else if a.hasPrefix(queryLower) {
                    copy.score += 1200.0
                }
            }
            return copy
        }
    }

    private func applyStaticAliasesAndSort(
        items: [SearchItem],
        query: String,
        configuredAliases: [CustomAliasConfig]
    ) -> [SearchItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var aliasMap: [String: [String]] = [:]
        for cfg in configuredAliases where !cfg.alias.isEmpty {
            aliasMap[cfg.targetItemID, default: []].append(cfg.alias.lowercased())
        }
        return items.map { item in
            var copy = item
            let aliases = (aliasMap[item.id] ?? []) + (item.alias.map { [$0.lowercased()] } ?? [])
            if !q.isEmpty {
                if aliases.contains(q) {
                    copy.score += 5000.0
                } else if aliases.contains(where: { $0.hasPrefix(q) }) {
                    copy.score += 1500.0
                }
            }
            return copy
        }.sorted { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
    }

    private func effectiveSectionGroup(for item: SearchItem) -> SearchSectionGroup {
        if item.category == .directLink && (item.id.hasPrefix("directlink:") || item.id.hasPrefix("directurl:")) {
            return .appsAndExtensions
        }
        return item.category.sectionGroup
    }

    private func organizeByMode(
        items: [SearchItem],
        mode: SearchMode,
        maxResults: Int
    ) -> ([SearchItem], [SearchSection]) {
        let appsItems = items.filter { effectiveSectionGroup(for: $0) == .appsAndExtensions }
        let docItems = items.filter { effectiveSectionGroup(for: $0) == .documents }
        let webItems = items.filter { effectiveSectionGroup(for: $0) == .defaultWebSearch }

        let sectionOrder: [SearchSectionGroup]
        if appsItems.isEmpty && docItems.isEmpty && !webItems.isEmpty {
            sectionOrder = [.defaultWebSearch]
        } else {
            switch mode {
            case .hybrid, .appsFirst:
                sectionOrder = [.appsAndExtensions, .documents, .defaultWebSearch]
            case .docsFirst:
                sectionOrder = [.documents, .appsAndExtensions, .defaultWebSearch]
            }
        }

        var orderedItems: [SearchItem] = []
        var sections: [SearchSection] = []
        var remaining = maxResults

        for group in sectionOrder {
            guard remaining > 0 else { break }
            let bucket: [SearchItem]
            switch group {
            case .appsAndExtensions: bucket = appsItems
            case .documents: bucket = docItems
            case .defaultWebSearch: bucket = webItems
            }
            guard !bucket.isEmpty else { continue }
            let slice = Array(bucket.prefix(remaining))
            orderedItems.append(contentsOf: slice)
            sections.append(SearchSection(group: group, items: slice))
            remaining -= slice.count
        }

        return (orderedItems, sections)
    }
}
