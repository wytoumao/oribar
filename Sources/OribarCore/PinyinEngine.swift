import Foundation

public enum PinyinMatchKind: String, Codable, Hashable, Sendable {
    case exact
    case prefix
    case substring
    case fullPinyin
    case pinyinInitials
    case mixedPinyin
    case acronym
}

public struct PinyinMatchResult: Hashable, Sendable {
    public let score: Double
    public let kind: PinyinMatchKind
    public let matchRanges: [MatchRange]

    public init(score: Double, kind: PinyinMatchKind, matchRanges: [MatchRange]) {
        self.score = score
        self.kind = kind
        self.matchRanges = matchRanges
    }
}

/// High-performance Pinyin + English acronym search engine supporting:
/// - Full Pinyin (`wangyiyun` -> `网易云音乐`)
/// - Pinyin initials (`wyy` -> `网易云音乐`)
/// - Tone stripping (`wǎngyì` -> `wangyi`, `ü` -> `v` and `u`)
/// - 351-entry polyphone dictionary (`银行` -> `yh`/`yx`, `重庆` -> `cq`/`zq`, `音乐` -> `yy`/`yl`)
/// - Exact character highlight `MatchRange` computation for UI rendering
public final class PinyinEngine: @unchecked Sendable {
    public static let shared = PinyinEngine()

    private struct CharacterToken {
        let character: Character
        let rangeInTarget: Range<String.Index>
        let readings: [String] // lowercase ASCII readings, e.g. ["chong", "zhong"] or ["s"]
        let literalLower: String
        let literalLowerChars: [Character]
        let sortedReadingChars: [[Character]]
        let isHanzi: Bool
    }

    private let lock = NSLock()
    private var tokenCache: [String: [CharacterToken]] = [:]
    private let maxCacheCount = 16384

    public init() {}

    /// Returns `true` if `text` contains at least one CJK unified ideograph / compatibility ideograph.
    public func containsHanzi(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            if Self.isCJKScalar(scalar.value) {
                return true
            }
        }
        return false
    }

    /// Strips tone marks and normalizes `ü`/`ǖ`/`ǘ`/`ǚ`/`ǜ`/`u:` to `v`.
    public func stripTones(_ input: String) -> String {
        if input.utf8.allSatisfy({ $0 < 128 }) {
            if !input.utf8.contains(UInt8(ascii: ":")) {
                return input.lowercased()
            }
            return input
                .replacingOccurrences(of: "u:", with: "v", options: .literal)
                .replacingOccurrences(of: "U:", with: "v", options: .literal)
                .lowercased()
        }
        var preNormalized = input.precomposedStringWithCanonicalMapping
            .replacingOccurrences(of: "u:", with: "v", options: .literal)
            .replacingOccurrences(of: "U:", with: "v", options: .literal)
            .replacingOccurrences(of: "u\u{0308}", with: "v", options: .literal)
            .replacingOccurrences(of: "U\u{0308}", with: "v", options: .literal)
        for umlaut in ["ü", "ǖ", "ǘ", "ǚ", "ǜ", "Ü", "Ǖ", "Ǘ", "Ǚ", "Ǜ"] {
            preNormalized = preNormalized.replacingOccurrences(of: umlaut, with: "v", options: .literal)
        }
        let mutable = NSMutableString(string: preNormalized)
        CFStringTransform(mutable, nil, kCFStringTransformStripDiacritics, false)
        return (mutable as String).lowercased()
    }

    /// Converts a string (Chinese or mixed) to its primary tone-stripped full Pinyin representation.
    public func fullPinyin(of text: String, separator: String = "") -> String {
        if text.utf8.allSatisfy({ $0 < 128 }) && !text.utf8.contains(UInt8(ascii: ":")) {
            if separator.isEmpty {
                return text.lowercased()
            }
            return text.lowercased().map { String($0) }.joined(separator: separator)
        }
        let tokens = tokenize(text)
        return tokens
            .map { $0.readings.first ?? String($0.character).lowercased() }
            .joined(separator: separator)
    }

    /// Extracts primary Pinyin initials (plus word/camelCase initials for Latin segments).
    public func initials(of text: String) -> String {
        if text.utf8.allSatisfy({ $0 < 128 }) && !text.utf8.contains(UInt8(ascii: ":")) {
            return text.lowercased()
        }
        let tokens = tokenize(text)
        var result = ""
        for token in tokens {
            if let first = token.readings.first?.first {
                result.append(first)
            }
        }
        return result
    }

    /// Returns all polyphone-expanded full pinyin variants (capped for pathological long inputs).
    public func allFullPinyinVariants(of text: String, maxVariants: Int = 16) -> [String] {
        let tokens = tokenize(text)
        var variants = [""]
        for token in tokens {
            let choices = token.readings.isEmpty ? [String(token.character).lowercased()] : token.readings
            var next: [String] = []
            next.reserveCapacity(min(maxVariants, variants.count * choices.count))
            for prefix in variants {
                for choice in choices {
                    next.append(prefix + choice)
                    if next.count >= maxVariants { break }
                }
                if next.count >= maxVariants { break }
            }
            variants = next
        }
        return Array(Set(variants)).sorted()
    }

    public static let nonASCIIBit: UInt64 = UInt64(1) << 36
    private static let letterVBit: UInt64 = UInt64(1) << UInt64(UInt8(ascii: "v") - UInt8(ascii: "a"))
    private static let letterUBit: UInt64 = UInt64(1) << UInt64(UInt8(ascii: "u") - UInt8(ascii: "a"))

    private static let asciiSeparatorMask: (lo: UInt64, hi: UInt64) = {
        var lo: UInt64 = 0
        var hi: UInt64 = 0
        for b: UInt8 in 0..<128 {
            let ch = Character(UnicodeScalar(b))
            if ch.isWhitespace || ch.isPunctuation || ch == "-" || ch == "_" {
                if b < 64 {
                    lo |= UInt64(1) << UInt64(b)
                } else {
                    hi |= UInt64(1) << UInt64(b - 64)
                }
            }
        }
        return (lo, hi)
    }()

    @inline(__always)
    private static func isASCIISeparator(_ byte: UInt8) -> Bool {
        if byte < 64 {
            return (asciiSeparatorMask.lo & (UInt64(1) << UInt64(byte))) != 0
        }
        return byte < 128 && (asciiSeparatorMask.hi & (UInt64(1) << UInt64(byte - 64))) != 0
    }

    /// Computes a lossless character presence bitmask (`a-z` -> bits `0..25`, `0-9` -> bits `26..35`, non-ASCII -> bit `36`).
    public static func asciiBitmask(for text: String) -> UInt64 {
        var mask: UInt64 = 0
        for byte in text.utf8 {
            if byte >= 97 && byte <= 122 {
                mask |= UInt64(1) << UInt64(byte - 97)
            } else if byte >= 65 && byte <= 90 {
                mask |= UInt64(1) << UInt64(byte - 65)
            } else if byte >= 48 && byte <= 57 {
                mask |= UInt64(1) << UInt64(26 + (byte - 48))
            } else if byte >= 128 {
                mask |= nonASCIIBit
            }
        }
        return mask
    }

    /// Builds a lossless candidate filter bitmask for an indexed entry including polyphone readings and `ü`/`u` variants.
    public func nameSearchBitmask(name: String, pinyinFull: String, pinyinInitials: String) -> UInt64 {
        var mask = Self.asciiBitmask(for: name)
            | Self.asciiBitmask(for: pinyinFull)
            | Self.asciiBitmask(for: pinyinInitials)
        if (mask & Self.nonASCIIBit) != 0 {
            mask |= Self.asciiBitmask(for: stripTones(name))
            for ch in name {
                if let poly = PinyinPolyphones.table[ch] {
                    for reading in poly {
                        mask |= Self.asciiBitmask(for: normalizePinyinSyllable(reading))
                    }
                }
            }
        }
        if (mask & Self.letterVBit) != 0 {
            mask |= Self.letterUBit
        }
        return mask
    }

    /// Computes required alphanumeric/non-ASCII bitmask for a tone-stripped query term.
    public static func queryRequiredBitmask(for normalizedTerm: String) -> UInt64 {
        asciiBitmask(for: normalizedTerm)
    }

    /// Pure Swift UTF-8 ASCII case-insensitive substring search (zero heap allocations for `haystack`).
    public static func asciiCaseInsensitiveRange(of needle: String, in haystack: String) -> Range<String.Index>? {
        let needleCount = needle.utf8.count
        guard needleCount > 0 else { return haystack.startIndex..<haystack.startIndex }
        let hayUTF8 = haystack.utf8
        guard hayUTF8.count >= needleCount else { return nil }

        let needleUTF8 = Array(needle.utf8)
        var lowerNeedle = needleUTF8
        for i in 0..<needleCount where lowerNeedle[i] >= 65 && lowerNeedle[i] <= 90 {
            lowerNeedle[i] += 32
        }

        let first = lowerNeedle[0]
        var startIdx = hayUTF8.startIndex
        let endBound = hayUTF8.index(hayUTF8.endIndex, offsetBy: -(needleCount - 1))
        while startIdx < endBound {
            let b = hayUTF8[startIdx]
            let lb = (b >= 65 && b <= 90) ? (b + 32) : b
            if lb == first {
                var hCur = hayUTF8.index(after: startIdx)
                var j = 1
                var matched = true
                while j < needleCount {
                    let hb = hayUTF8[hCur]
                    let lhb = (hb >= 65 && hb <= 90) ? (hb + 32) : hb
                    if lhb != lowerNeedle[j] {
                        matched = false
                        break
                    }
                    hCur = hayUTF8.index(after: hCur)
                    j += 1
                }
                if matched {
                    return startIdx..<hCur
                }
            }
            startIdx = hayUTF8.index(after: startIdx)
        }
        return nil
    }

    /// Fast boolean ASCII case-insensitive substring check sharing the zero-allocation UTF-8 scan.
    public static func asciiContainsCaseInsensitive(_ needle: String, in haystack: String) -> Bool {
        asciiCaseInsensitiveRange(of: needle, in: haystack) != nil
    }

    /// Matches `query` against `target` with full Pinyin, initials, polyphone, and highlight-range support.
    public func match(query rawQuery: String, in target: String) -> PinyinMatchResult? {
        let trimmedQuery = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty, !target.isEmpty else { return nil }

        let targetIsASCII = target.utf8.allSatisfy { $0 < 128 }
        let queryIsASCII = trimmedQuery.utf8.allSatisfy { $0 < 128 } && !trimmedQuery.utf8.contains(UInt8(ascii: ":"))
        let query = (queryIsASCII ? trimmedQuery.lowercased() : stripTones(trimmedQuery))
        guard !query.isEmpty else { return nil }

        // 1. Direct case/diacritic-insensitive literal match
        if targetIsASCII && queryIsASCII {
            if let literalRange = Self.asciiCaseInsensitiveRange(of: trimmedQuery, in: target) {
                if target.utf8.count == query.utf8.count {
                    return PinyinMatchResult(score: 1000.0, kind: .exact, matchRanges: [MatchRange(location: 0, length: target.utf8.count)])
                }
                let mr = MatchRange(range: literalRange, in: target)
                let isPrefix = literalRange.lowerBound == target.startIndex
                return PinyinMatchResult(
                    score: isPrefix ? 920.0 : 800.0,
                    kind: isPrefix ? .prefix : .substring,
                    matchRanges: mr.map { [$0] } ?? []
                )
            }
        } else {
            let loweredTarget = target.lowercased()
            if loweredTarget == query {
                if let range = MatchRange(range: target.startIndex..<target.endIndex, in: target) {
                    return PinyinMatchResult(score: 1000.0, kind: .exact, matchRanges: [range])
                }
            }
            if let literalRange = target.range(of: trimmedQuery, options: [.caseInsensitive, .diacriticInsensitive]) {
                let mr = MatchRange(range: literalRange, in: target)
                let isPrefix = literalRange.lowerBound == target.startIndex
                return PinyinMatchResult(
                    score: isPrefix ? 920.0 : 800.0,
                    kind: isPrefix ? .prefix : .substring,
                    matchRanges: mr.map { [$0] } ?? []
                )
            }
        }

        // Normalize query by stripping spaces for pinyin matching (`wang yi` -> `wangyi`)
        let compactQuery = query.contains(" ") ? query.replacingOccurrences(of: " ", with: "", options: .literal) : query
        guard !compactQuery.isEmpty else { return nil }

        // Non-Hanzi fast-path: skip expensive tokenization & DFS backtracking
        if !containsHanzi(target) {
            let targetMask = Self.asciiBitmask(for: target)
            let compactMask = Self.queryRequiredBitmask(for: compactQuery)
            guard (targetMask & compactMask) == compactMask else { return nil }

            if targetIsASCII && compactQuery.utf8.allSatisfy({ $0 < 128 }) {
                var hasSep = (compactQuery != query)
                if !hasSep {
                    for b in target.utf8 where Self.isASCIISeparator(b) {
                        hasSep = true
                        break
                    }
                }
                if hasSep, let sepMatch = matchSeparatorSkippedASCII(compactQuery: compactQuery, in: target) {
                    return sepMatch
                }
            } else if compactQuery != query || target.contains(where: { $0.isWhitespace || $0.isPunctuation || $0 == "-" || $0 == "_" }) {
                let queryChars = Array(compactQuery)
                if let sepMatch = matchSeparatorSkippedNonHanzi(queryChars: queryChars, in: target, targetIsASCII: targetIsASCII) {
                    return sepMatch
                }
            }
            return matchAcronym(query: compactQuery, in: target)
        }

        let tokens = tokenize(target)
        guard !tokens.isEmpty else { return nil }
        let queryChars = Array(compactQuery)
        guard let firstQ = queryChars.first else { return nil }

        // 2. Try matching starting from pruned candidate token positions
        var bestResult: PinyinMatchResult?
        for startIndex in tokens.indices {
            let tok = tokens[startIndex]
            let canStart = (tok.literalLowerChars.first == firstQ)
                || (tok.isHanzi && tok.sortedReadingChars.contains(where: { $0.first == firstQ }))
            guard canStart else { continue }

            if let matched = matchFrom(tokenIndex: startIndex, tokens: tokens, queryChars: queryChars, in: target) {
                if bestResult == nil || matched.score > bestResult!.score {
                    bestResult = matched
                }
            }
        }
        if let bestResult {
            return bestResult
        }

        // 3. English acronym / CamelCase initials fallback (e.g. `vsc` -> `VSCode`, `ob` -> `Oribar`)
        return matchAcronym(query: compactQuery, in: target)
    }

    // MARK: - Internal Tokenization & Backtracking Matcher

    private func tokenize(_ text: String) -> [CharacterToken] {
        lock.lock()
        if let cached = tokenCache[text] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        var tokens: [CharacterToken] = []
        tokens.reserveCapacity(text.count)
        var idx = text.startIndex
        while idx < text.endIndex {
            let nextIdx = text.index(after: idx)
            let ch = text[idx]
            let isHanzi = isCJKUnifiedIdeograph(ch)
            let readings: [String]
            let literalLower: String

            if isHanzi {
                var variants: [String] = []
                if let poly = PinyinPolyphones.table[ch] {
                    variants.append(contentsOf: poly.map { normalizePinyinSyllable($0) })
                }
                let cfPrimary = transliterateHanziToPinyin(String(ch))
                if !cfPrimary.isEmpty {
                    variants.removeAll { $0 == cfPrimary }
                    variants.insert(cfPrimary, at: 0)
                }
                // Also support `u` equivalence when reading contains `v` (e.g. `nv`/`nu`, `lv`/`lu`)
                var expanded: [String] = []
                for v in variants {
                    if !expanded.contains(v) { expanded.append(v) }
                    if v.contains("v") {
                        let uAlt = v.replacingOccurrences(of: "v", with: "u")
                        if !expanded.contains(uAlt) { expanded.append(uAlt) }
                    }
                }
                readings = expanded.isEmpty ? [String(ch).lowercased()] : expanded
                literalLower = String(ch).lowercased()
            } else {
                let s: String
                if let ascii = ch.asciiValue, ascii != UInt8(ascii: ":") {
                    s = (ascii >= 65 && ascii <= 90)
                        ? String(UnicodeScalar(ascii + 32))
                        : String(ch)
                } else {
                    s = stripTones(String(ch))
                }
                literalLower = s
                readings = s.isEmpty ? [String(ch).lowercased()] : [s]
            }

            let sortedReadings = readings
                .filter { !$0.isEmpty }
                .sorted { $0.count > $1.count }
                .map { Array($0) }

            tokens.append(CharacterToken(
                character: ch,
                rangeInTarget: idx..<nextIdx,
                readings: readings,
                literalLower: literalLower,
                literalLowerChars: Array(literalLower),
                sortedReadingChars: sortedReadings,
                isHanzi: isHanzi
            ))
            idx = nextIdx
        }

        lock.lock()
        if tokenCache.count >= maxCacheCount {
            tokenCache.removeAll(keepingCapacity: true)
        }
        tokenCache[text] = tokens
        lock.unlock()
        return tokens
    }

    private func transliterateHanziToPinyin(_ hanzi: String) -> String {
        let mutable = NSMutableString(string: hanzi)
        CFStringTransform(mutable, nil, kCFStringTransformMandarinLatin, false)
        return normalizePinyinSyllable(stripTones(mutable as String))
    }

    private func normalizePinyinSyllable(_ raw: String) -> String {
        var s = raw.precomposedStringWithCanonicalMapping.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        s = s.replacingOccurrences(of: "u\u{0308}", with: "v", options: .literal)
        s = s.replacingOccurrences(of: "ü", with: "v", options: .literal)
        s = s.replacingOccurrences(of: "u:", with: "v", options: .literal)
        s = s.replacingOccurrences(of: " ", with: "", options: .literal)
        return s
    }

    private static func isCJKScalar(_ v: UInt32) -> Bool {
        (0x4E00...0x9FFF).contains(v)
            || (0x3400...0x4DBF).contains(v)
            || (0x20000...0x2A6DF).contains(v)
            || (0xF900...0xFAFF).contains(v)
    }

    private func isCJKUnifiedIdeograph(_ ch: Character) -> Bool {
        guard let scalar = ch.unicodeScalars.first, ch.unicodeScalars.count == 1 else { return false }
        return Self.isCJKScalar(scalar.value)
    }

    private func matchesPrefix(_ haystack: [Character], at offset: Int, prefix: [Character]) -> Bool {
        let count = prefix.count
        guard count > 0, offset + count <= haystack.count else { return false }
        for i in 0..<count {
            if haystack[offset + i] != prefix[i] {
                return false
            }
        }
        return true
    }

    private func matchSeparatorSkippedASCII(compactQuery: String, in target: String) -> PinyinMatchResult? {
        let qUTF8 = compactQuery.utf8
        let tUTF8 = target.utf8
        guard let qFirstRaw = qUTF8.first, !tUTF8.isEmpty else { return nil }
        let qFirst = (qFirstRaw >= 65 && qFirstRaw <= 90) ? (qFirstRaw + 32) : qFirstRaw
        let qCount = qUTF8.count

        var startIdx = tUTF8.startIndex
        while startIdx < tUTF8.endIndex {
            let b0 = tUTF8[startIdx]
            let lb0 = (b0 >= 65 && b0 <= 90) ? (b0 + 32) : b0
            if lb0 == qFirst {
                var tCur = startIdx
                var qCur = qUTF8.startIndex
                while tCur < tUTF8.endIndex && qCur < qUTF8.endIndex {
                    let tb = tUTF8[tCur]
                    if qCur > qUTF8.startIndex && Self.isASCIISeparator(tb) {
                        tCur = tUTF8.index(after: tCur)
                        continue
                    }
                    let ltb = (tb >= 65 && tb <= 90) ? (tb + 32) : tb
                    let qb = qUTF8[qCur]
                    let lqb = (qb >= 65 && qb <= 90) ? (qb + 32) : qb
                    if ltb == lqb {
                        qCur = qUTF8.index(after: qCur)
                        tCur = tUTF8.index(after: tCur)
                    } else {
                        break
                    }
                }
                if qCur == qUTF8.endIndex {
                    // Build MatchRanges only when a full match succeeded
                    var ranges: [MatchRange] = []
                    var rWalk = startIdx
                    var qWalk = qUTF8.startIndex
                    var currentLoc = tUTF8.distance(from: tUTF8.startIndex, to: startIdx)
                    var segStart = -1
                    var segLen = 0
                    while rWalk < tUTF8.endIndex && qWalk < qUTF8.endIndex {
                        let tb = tUTF8[rWalk]
                        if qWalk > qUTF8.startIndex && Self.isASCIISeparator(tb) {
                            if segLen > 0 {
                                ranges.append(MatchRange(location: segStart, length: segLen))
                                segStart = -1
                                segLen = 0
                            }
                            rWalk = tUTF8.index(after: rWalk)
                            currentLoc += 1
                            continue
                        }
                        if segLen == 0 { segStart = currentLoc }
                        segLen += 1
                        qWalk = qUTF8.index(after: qWalk)
                        rWalk = tUTF8.index(after: rWalk)
                        currentLoc += 1
                    }
                    if segLen > 0 {
                        ranges.append(MatchRange(location: segStart, length: segLen))
                    }
                    let isAtStart = (startIdx == tUTF8.startIndex)
                    let coverage = Double(qCount) / Double(max(1, tUTF8.count))
                    let score = (isAtStart ? 720.0 : 630.0) + coverage * 40.0
                    return PinyinMatchResult(score: score, kind: .mixedPinyin, matchRanges: ranges)
                }
            }
            startIdx = tUTF8.index(after: startIdx)
        }
        return nil
    }

    private func matchSeparatorSkippedNonHanzi(
        queryChars: [Character],
        in target: String,
        targetIsASCII: Bool
    ) -> PinyinMatchResult? {
        guard let firstQ = queryChars.first else { return nil }
        var idx = target.startIndex
        let endIdx = target.endIndex

        @inline(__always)
        func lowerScalar(_ ch: Character) -> Character? {
            if let ascii = ch.asciiValue, ascii != UInt8(ascii: ":") {
                if ascii >= 65 && ascii <= 90 {
                    return Character(UnicodeScalar(ascii + 32))
                }
                return ch
            }
            if targetIsASCII {
                return ch == ":" ? ":" : ch
            }
            return stripTones(String(ch)).first
        }

        while idx < endIdx {
            let ch = target[idx]
            if lowerScalar(ch) == firstQ {
                var tCur = idx
                var qCur = 0
                var matchedCount = 0
                var ranges: [Range<String.Index>] = []

                while tCur < endIdx && qCur < queryChars.count {
                    let c = target[tCur]
                    let next = target.index(after: tCur)
                    if qCur > 0 && (c.isWhitespace || c.isPunctuation || c == "-" || c == "_") {
                        tCur = next
                        continue
                    }
                    if lowerScalar(c) == queryChars[qCur] {
                        if let last = ranges.last, last.upperBound == tCur {
                            ranges[ranges.count - 1] = last.lowerBound..<next
                        } else {
                            ranges.append(tCur..<next)
                        }
                        matchedCount += 1
                        qCur += 1
                        tCur = next
                    } else {
                        break
                    }
                }

                if qCur == queryChars.count {
                    let matchRanges = ranges.compactMap { MatchRange(range: $0, in: target) }
                    let isAtStart = (idx == target.startIndex)
                    let coverage = Double(matchedCount) / Double(max(1, target.count))
                    let score = (isAtStart ? 720.0 : 630.0) + coverage * 40.0
                    return PinyinMatchResult(score: score, kind: .mixedPinyin, matchRanges: matchRanges)
                }
            }
            idx = target.index(after: idx)
        }
        return nil
    }

    private func matchFrom(
        tokenIndex: Int,
        tokens: [CharacterToken],
        queryChars: [Character],
        in target: String
    ) -> PinyinMatchResult? {
        // Recursive DFS with memoization on (tokenIdx, qOffset)
        struct MemoKey: Hashable {
            let tokenIdx: Int
            let queryOffset: Int
        }
        struct BestStep {
            let matchedTokenIndices: [Int]
            let usedFullSyllables: Int
            let usedInitials: Int
            let usedHanziLiteral: Int
        }

        var failed = Set<MemoKey>()

        func dfs(tIdx: Int, qIdx: Int) -> BestStep? {
            if qIdx == queryChars.count {
                return BestStep(matchedTokenIndices: [], usedFullSyllables: 0, usedInitials: 0, usedHanziLiteral: 0)
            }
            if tIdx >= tokens.count {
                return nil
            }
            let key = MemoKey(tokenIdx: tIdx, queryOffset: qIdx)
            if failed.contains(key) {
                return nil
            }

            let token = tokens[tIdx]

            // Skip whitespace/punctuation separators inside target mid-match only after starting
            if !token.isHanzi && (token.character.isWhitespace || token.character.isPunctuation || token.character == "-" || token.character == "_") {
                if qIdx > 0, let skipped = dfs(tIdx: tIdx + 1, qIdx: qIdx) {
                    return skipped
                }
            }

            // 1. Literal character match (supports mixed Hanzi + Pinyin like `网易y`)
            if !token.literalLowerChars.isEmpty && matchesPrefix(queryChars, at: qIdx, prefix: token.literalLowerChars) {
                let nextQ = qIdx + token.literalLowerChars.count
                if let tail = dfs(tIdx: tIdx + 1, qIdx: nextQ) {
                    return BestStep(
                        matchedTokenIndices: [tIdx] + tail.matchedTokenIndices,
                        usedFullSyllables: tail.usedFullSyllables,
                        usedInitials: tail.usedInitials,
                        usedHanziLiteral: tail.usedHanziLiteral + (token.isHanzi ? 1 : 0)
                    )
                }
            }

            // 2. Full or prefix syllable match on Hanzi readings (already sorted longest-first)
            if token.isHanzi {
                for readingChars in token.sortedReadingChars where !readingChars.isEmpty {
                    // Full syllable match
                    if matchesPrefix(queryChars, at: qIdx, prefix: readingChars) {
                        if let tail = dfs(tIdx: tIdx + 1, qIdx: qIdx + readingChars.count) {
                            return BestStep(
                                matchedTokenIndices: [tIdx] + tail.matchedTokenIndices,
                                usedFullSyllables: tail.usedFullSyllables + 1,
                                usedInitials: tail.usedInitials,
                                usedHanziLiteral: tail.usedHanziLiteral
                            )
                        }
                    }
                    // Digraph initial match (`zh`, `ch`, `sh`)
                    if readingChars.count >= 2 && readingChars[1] == "h" {
                        let digraph: [Character] = [readingChars[0], readingChars[1]]
                        if matchesPrefix(queryChars, at: qIdx, prefix: digraph),
                           let tail = dfs(tIdx: tIdx + 1, qIdx: qIdx + 2) {
                            return BestStep(
                                matchedTokenIndices: [tIdx] + tail.matchedTokenIndices,
                                usedFullSyllables: tail.usedFullSyllables,
                                usedInitials: tail.usedInitials + 1,
                                usedHanziLiteral: tail.usedHanziLiteral
                            )
                        }
                    }
                    // Initial letter match (single char)
                    if let first = readingChars.first, queryChars[qIdx] == first {
                        if let tail = dfs(tIdx: tIdx + 1, qIdx: qIdx + 1) {
                            return BestStep(
                                matchedTokenIndices: [tIdx] + tail.matchedTokenIndices,
                                usedFullSyllables: tail.usedFullSyllables,
                                usedInitials: tail.usedInitials + 1,
                                usedHanziLiteral: tail.usedHanziLiteral
                            )
                        }
                    }
                    // Terminal partial-syllable prefix match (e.g. `zh` -> `zhongyao`, `shezh` -> `shezhi`)
                    let remaining = queryChars.count - qIdx
                    if remaining >= 2 && remaining < readingChars.count &&
                        matchesPrefix(readingChars, at: 0, prefix: Array(queryChars[qIdx...])) {
                        return BestStep(
                            matchedTokenIndices: [tIdx],
                            usedFullSyllables: 0,
                            usedInitials: 1,
                            usedHanziLiteral: 0
                        )
                    }
                }
            }

            failed.insert(key)
            return nil
        }

        guard let result = dfs(tIdx: tokenIndex, qIdx: 0), !result.matchedTokenIndices.isEmpty else {
            return nil
        }

        let mergedRanges = mergeTokenRanges(result.matchedTokenIndices, tokens: tokens, in: target)
        let isAtStart = (tokenIndex == 0)
        let kind: PinyinMatchKind
        var score: Double

        if result.usedHanziLiteral > 0 && (result.usedFullSyllables > 0 || result.usedInitials > 0) {
            kind = .mixedPinyin
            score = isAtStart ? 760.0 : 680.0
        } else if result.usedFullSyllables > 0 && result.usedInitials == 0 {
            kind = .fullPinyin
            score = isAtStart ? 740.0 : 650.0
        } else if result.usedInitials > 0 && result.usedFullSyllables == 0 {
            kind = .pinyinInitials
            score = isAtStart ? 700.0 : 610.0
        } else {
            kind = .mixedPinyin
            score = isAtStart ? 720.0 : 630.0
        }

        // Bonus for covering a larger fraction of target tokens
        let coverage = Double(result.matchedTokenIndices.count) / Double(max(1, tokens.count))
        score += coverage * 40.0

        return PinyinMatchResult(score: score, kind: kind, matchRanges: mergedRanges)
    }

    private func matchAcronym(query: String, in target: String) -> PinyinMatchResult? {
        if target.utf8.allSatisfy({ $0 < 128 }) && query.utf8.allSatisfy({ $0 < 128 }) {
            let qLen = query.utf8.count
            guard qLen > 0 else { return nil }

            // Zero-allocation Pass 1: compute boundary bitmask & count before allocating any arrays
            var boundaryMask: UInt64 = 0
            var boundaryCount = 0
            var prevWasAlphaNum = false
            var prevWasLower = false
            for b in target.utf8 {
                let isUpper = (b >= 65 && b <= 90)
                let isLower = (b >= 97 && b <= 122)
                let isDigit = (b >= 48 && b <= 57)
                let isAlphaNum = isUpper || isLower || isDigit
                if isAlphaNum && (!prevWasAlphaNum || (isUpper && prevWasLower)) {
                    boundaryCount += 1
                    if isUpper || isLower {
                        let lb = isUpper ? (b + 32) : b
                        boundaryMask |= UInt64(1) << UInt64(lb - 97)
                    } else {
                        boundaryMask |= UInt64(1) << UInt64(26 + (b - 48))
                    }
                }
                prevWasAlphaNum = isAlphaNum
                prevWasLower = isLower
            }
            let qMask = Self.asciiBitmask(for: query)
            guard boundaryCount >= qLen, (boundaryMask & qMask) == qMask else { return nil }

            // Pass 2: collect exact boundary offsets only for bitmask survivors
            let qBytes = Array(query.utf8)
            var bChars: [UInt8] = []
            var bOffsets: [Int] = []
            bChars.reserveCapacity(boundaryCount)
            bOffsets.reserveCapacity(boundaryCount)

            prevWasAlphaNum = false
            prevWasLower = false
            var offset = 0

            for b in target.utf8 {
                let isUpper = (b >= 65 && b <= 90)
                let isLower = (b >= 97 && b <= 122)
                let isDigit = (b >= 48 && b <= 57)
                let isAlphaNum = isUpper || isLower || isDigit

                if isAlphaNum && (!prevWasAlphaNum || (isUpper && prevWasLower)) {
                    bChars.append(isUpper ? (b + 32) : b)
                    bOffsets.append(offset)
                }

                prevWasAlphaNum = isAlphaNum
                prevWasLower = isLower
                offset += 1
            }

            guard bChars.count >= qLen else { return nil }
            for start in 0...(bChars.count - qLen) {
                var matched = true
                for i in 0..<qLen {
                    if bChars[start + i] != qBytes[i] {
                        matched = false
                        break
                    }
                }
                if matched {
                    var ranges: [MatchRange] = []
                    ranges.reserveCapacity(qLen)
                    for i in 0..<qLen {
                        ranges.append(MatchRange(location: bOffsets[start + i], length: 1))
                    }
                    let score = (start == 0) ? 620.0 : 540.0
                    return PinyinMatchResult(score: score, kind: .acronym, matchRanges: ranges)
                }
            }
            return nil
        }

        // Collect word-start / uppercase boundary characters without heap-allocating MatchRanges unless matched
        var boundaries: [(char: Character, range: Range<String.Index>)] = []
        boundaries.reserveCapacity(16)
        var prevWasAlphaNum = false
        var prevWasLower = false
        var idx = target.startIndex

        while idx < target.endIndex {
            let nextIdx = target.index(after: idx)
            let ch = target[idx]
            let isUpper = ch.isUppercase
            let isAlphaNum = ch.isLetter || ch.isNumber

            if isAlphaNum && (!prevWasAlphaNum || (isUpper && prevWasLower)) {
                let loweredChar: Character?
                if let ascii = ch.asciiValue {
                    loweredChar = (ascii >= 65 && ascii <= 90) ? Character(UnicodeScalar(ascii + 32)) : ch
                } else {
                    loweredChar = String(ch).lowercased().first
                }
                if let loweredChar {
                    boundaries.append((loweredChar, idx..<nextIdx))
                }
            }

            prevWasAlphaNum = isAlphaNum
            prevWasLower = ch.isLowercase
            idx = nextIdx
        }

        guard boundaries.count >= query.count else { return nil }
        let qChars = Array(query)

        for start in 0...(boundaries.count - qChars.count) {
            var matched = true
            for offset in 0..<qChars.count {
                if boundaries[start + offset].char != qChars[offset] {
                    matched = false
                    break
                }
            }
            if matched {
                var ranges: [MatchRange] = []
                ranges.reserveCapacity(qChars.count)
                for offset in 0..<qChars.count {
                    if let mr = MatchRange(range: boundaries[start + offset].range, in: target) {
                        ranges.append(mr)
                    }
                }
                let score = (start == 0) ? 620.0 : 540.0
                return PinyinMatchResult(score: score, kind: .acronym, matchRanges: ranges)
            }
        }

        return nil
    }

    private func mergeTokenRanges(
        _ indices: [Int],
        tokens: [CharacterToken],
        in target: String
    ) -> [MatchRange] {
        let sorted = indices.sorted()
        guard let firstIdx = sorted.first else { return [] }

        var ranges: [MatchRange] = []
        var currentStart = tokens[firstIdx].rangeInTarget.lowerBound
        var currentEnd = tokens[firstIdx].rangeInTarget.upperBound
        var prevTokenIdx = firstIdx

        for idx in sorted.dropFirst() {
            if idx == prevTokenIdx + 1 {
                currentEnd = tokens[idx].rangeInTarget.upperBound
            } else {
                if let mr = MatchRange(range: currentStart..<currentEnd, in: target) {
                    ranges.append(mr)
                }
                currentStart = tokens[idx].rangeInTarget.lowerBound
                currentEnd = tokens[idx].rangeInTarget.upperBound
            }
            prevTokenIdx = idx
        }

        if let mr = MatchRange(range: currentStart..<currentEnd, in: target) {
            ranges.append(mr)
        }
        return ranges
    }
}
