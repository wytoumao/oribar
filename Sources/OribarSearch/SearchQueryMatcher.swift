import AppKit
import Foundation
import OribarCore

/// Parsed boolean + extension-shorthand interpretation of a `SearchQuery`.
public struct ParsedQuerySpec: Sendable {
    public let rawQuery: SearchQuery
    public let trimmedText: String
    public let orBranches: [[String]] // Each inner array is AND-ed tokens
    public let extensionHint: String?
    public let nonExtensionTerms: [String]
    public let pastedPath: String?
    public let pastedURL: URL?

    public static let knownFileExtensions: Set<String> = [
        "pdf", "md", "markdown", "txt", "rtf", "rtfd", "doc", "docx", "xls", "xlsx",
        "ppt", "pptx", "pages", "numbers", "key", "csv", "json", "xml", "yaml", "yml",
        "toml", "plist", "html", "htm", "css", "scss", "js", "jsx", "ts", "tsx",
        "swift", "py", "rb", "go", "rs", "java", "kt", "c", "cpp", "h", "hpp", "m",
        "sh", "zsh", "bash", "sql", "png", "jpg", "jpeg", "gif", "heic", "webp",
        "svg", "tiff", "bmp", "icns", "mp3", "m4a", "wav", "aac", "flac", "aiff",
        "mp4", "mov", "m4v", "mkv", "avi", "webm", "zip", "tar", "gz", "tgz", "rar",
        "7z", "dmg", "pkg", "app", "prefpane", "fmp12", "log", "diff", "patch"
    ]

    public init(query: SearchQuery) {
        self.rawQuery = query
        let trimmed = query.rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        self.trimmedText = trimmed

        // Detect pasted file path (`~/...`, `/...`, or `file:///...`)
        if let url = URL(string: trimmed), url.isFileURL {
            self.pastedPath = url.path
            self.pastedURL = nil
        } else if trimmed.hasPrefix("/") || trimmed == "~" || trimmed.hasPrefix("~/") {
            self.pastedPath = (trimmed as NSString).expandingTildeInPath
            self.pastedURL = nil
        } else {
            self.pastedPath = nil
            if (trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://")),
               let parsedURL = URL(string: trimmed),
               parsedURL.host != nil {
                self.pastedURL = parsedURL
            } else {
                self.pastedURL = nil
            }
        }

        // Parse boolean OR (`|`) and AND (`&` or whitespace) inside `cleanText`.
        let body = query.cleanText.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawOrParts = body.components(separatedBy: "|")
        var branches: [[String]] = []
        for part in rawOrParts {
            // Split on whitespace AND `&` so `a & b` or `a&b` or `a b` all produce AND terms
            let normalizedPart = part.replacingOccurrences(of: "&", with: " ")
            let tokens = normalizedPart
                .split(whereSeparator: { $0.isWhitespace })
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            if !tokens.isEmpty {
                branches.append(tokens)
            }
        }
        self.orBranches = branches

        // Extension-first shorthand (`pdf baogao`) applies when single OR branch has >= 1 token
        if branches.count == 1, let firstBranch = branches.first, let first = firstBranch.first {
            let lowered = first.lowercased()
            if Self.knownFileExtensions.contains(lowered) && firstBranch.count >= 2 {
                self.extensionHint = lowered
                self.nonExtensionTerms = Array(firstBranch.dropFirst())
            } else {
                self.extensionHint = nil
                self.nonExtensionTerms = firstBranch
            }
        } else {
            self.extensionHint = nil
            self.nonExtensionTerms = branches.first ?? []
        }
    }

    public var isEmpty: Bool {
        orBranches.isEmpty && pastedPath == nil && pastedURL == nil
    }
}

/// Evaluates Pinyin, literal, fuzzy subsequence, and boolean `&`/`|` matching against `SearchItem` candidates.
public enum SearchQueryMatcher {
    public struct MatchEvaluation: Sendable {
        public let score: Double
        public let matchRanges: [MatchRange]
    }

    /// Evaluates `spec` against a candidate item's searchable fields.
    public static func evaluate(
        spec: ParsedQuerySpec,
        title: String,
        subtitle: String = "",
        keywords: [String] = [],
        alias: String? = nil,
        fileExtension: String? = nil,
        pinyinFull: String? = nil,
        pinyinInitials: String? = nil,
        fuzzyEnabled: Bool = true
    ) -> MatchEvaluation? {
        if spec.orBranches.isEmpty {
            return MatchEvaluation(score: 100.0, matchRanges: [])
        }

        // Extension-first shorthand (`pdf baogao`): enforce extension match if hint is active
        if let extHint = spec.extensionHint {
            let candidateExt = (fileExtension ?? (title as NSString).pathExtension).lowercased()
            let titleHasExt = title.lowercased().hasSuffix("." + extHint)
            if candidateExt == extHint || titleHasExt {
                var remainingScore = 0.0
                var allRanges: [MatchRange] = []
                for term in spec.nonExtensionTerms {
                    guard let termMatch = matchSingleTerm(
                        term,
                        title: title,
                        subtitle: subtitle,
                        keywords: keywords,
                        alias: alias,
                        pinyinFull: pinyinFull,
                        pinyinInitials: pinyinInitials,
                        fuzzyEnabled: fuzzyEnabled
                    ) else {
                        return nil
                    }
                    remainingScore += termMatch.score
                    allRanges.append(contentsOf: termMatch.matchRanges)
                }
                let avgScore = (remainingScore / Double(max(1, spec.nonExtensionTerms.count))) + 180.0
                return MatchEvaluation(score: avgScore, matchRanges: deduplicateRanges(allRanges))
            }
        }

        // Standard OR-of-ANDs evaluation
        var bestBranchEval: MatchEvaluation?
        for branch in spec.orBranches {
            var totalScore = 0.0
            var ranges: [MatchRange] = []
            var allMatched = true
            for term in branch {
                guard let m = matchSingleTerm(
                    term,
                    title: title,
                    subtitle: subtitle,
                    keywords: keywords,
                    alias: alias,
                    pinyinFull: pinyinFull,
                    pinyinInitials: pinyinInitials,
                    fuzzyEnabled: fuzzyEnabled
                ) else {
                    allMatched = false
                    break
                }
                totalScore += m.score
                ranges.append(contentsOf: m.matchRanges)
            }
            if allMatched {
                let avg = totalScore / Double(max(1, branch.count))
                if bestBranchEval == nil || avg > bestBranchEval!.score {
                    bestBranchEval = MatchEvaluation(score: avg, matchRanges: deduplicateRanges(ranges))
                }
            }
        }
        return bestBranchEval
    }

    private static func lowercaseIfNeeded(_ s: String) -> String {
        for b in s.utf8 where (b >= 65 && b <= 90) || b >= 128 {
            return s.lowercased()
        }
        return s
    }

    public static func matchSingleTerm(
        _ term: String,
        title: String,
        subtitle: String = "",
        keywords: [String] = [],
        alias: String? = nil,
        pinyinFull: String? = nil,
        pinyinInitials: String? = nil,
        fuzzyEnabled: Bool = true
    ) -> MatchEvaluation? {
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lowered = PinyinEngine.shared.stripTones(trimmed)
        let trimmedIsASCII = trimmed.utf8.allSatisfy { $0 < 128 }

        // 1. Alias direct / prefix match
        if let aliasRaw = alias, !aliasRaw.isEmpty {
            let alias = lowercaseIfNeeded(aliasRaw)
            if alias == lowered {
                return MatchEvaluation(score: 1200.0, matchRanges: [])
            }
            if alias.hasPrefix(lowered) {
                return MatchEvaluation(score: 980.0, matchRanges: [])
            }
        }

        // 2. Title match via PinyinEngine (exact, prefix, substring, full pinyin, initials, mixed, acronym)
        if let titleMatch = PinyinEngine.shared.match(query: trimmed, in: title) {
            return MatchEvaluation(score: titleMatch.score, matchRanges: titleMatch.matchRanges)
        }

        // 3. Precomputed Pinyin fast-path (if caller provided pre-indexed strings for non-standard characters)
        if let pfRaw = pinyinFull, !pfRaw.isEmpty {
            let pf = lowercaseIfNeeded(pfRaw)
            if pf == lowered {
                return MatchEvaluation(score: 740.0, matchRanges: [])
            }
            if pf.hasPrefix(lowered) {
                return MatchEvaluation(score: 720.0, matchRanges: [])
            }
            if pf.contains(lowered) {
                return MatchEvaluation(score: 640.0, matchRanges: [])
            }
        }
        if let piRaw = pinyinInitials, !piRaw.isEmpty {
            let pi = lowercaseIfNeeded(piRaw)
            if pi == lowered || pi.hasPrefix(lowered) {
                return MatchEvaluation(score: 690.0, matchRanges: [])
            }
            if pi.contains(lowered) {
                return MatchEvaluation(score: 600.0, matchRanges: [])
            }
        }

        // 4. Keywords match (PinyinEngine)
        var bestKeywordScore = 0.0
        for kw in keywords where !kw.isEmpty {
            if trimmedIsASCII && kw.utf8.allSatisfy({ $0 < 128 }) && kw.utf8.count < trimmed.utf8.count {
                continue
            }
            if let kwMatch = PinyinEngine.shared.match(query: trimmed, in: kw) {
                let weighted = kwMatch.score * 0.85
                if weighted > bestKeywordScore {
                    bestKeywordScore = weighted
                }
            }
        }
        if bestKeywordScore > 0 {
            return MatchEvaluation(score: bestKeywordScore, matchRanges: [])
        }

        // 5. Subtitle match (lower weight; avoid Pinyin DFS/acronym backtracking on long ASCII file paths)
        if !subtitle.isEmpty {
            let subIsASCII = subtitle.utf8.allSatisfy { $0 < 128 }
            if subIsASCII && trimmedIsASCII {
                if let literalRange = PinyinEngine.asciiCaseInsensitiveRange(of: trimmed, in: subtitle) {
                    let isPrefix = literalRange.lowerBound == subtitle.startIndex
                    return MatchEvaluation(score: (isPrefix ? 920.0 : 800.0) * 0.6, matchRanges: [])
                }
            } else if let literalRange = subtitle.range(of: trimmed, options: [.caseInsensitive, .diacriticInsensitive]) {
                let isPrefix = literalRange.lowerBound == subtitle.startIndex
                return MatchEvaluation(score: (isPrefix ? 920.0 : 800.0) * 0.6, matchRanges: [])
            }
            if PinyinEngine.shared.containsHanzi(subtitle) || (!subtitle.hasPrefix("/") && subtitle.count <= 48) {
                if let subMatch = PinyinEngine.shared.match(query: trimmed, in: subtitle) {
                    return MatchEvaluation(score: subMatch.score * 0.6, matchRanges: [])
                }
            }
        }

        // 6. Fuzzy subsequence match on title (`sfri` -> `Safari`, `fndr` -> `Finder`)
        if fuzzyEnabled, let fuzzy = fuzzySubsequenceMatch(query: lowered, in: title) {
            return fuzzy
        }

        return nil
    }

    /// Ordered character subsequence match with boundary & tightness scoring.
    public static func fuzzySubsequenceMatch(query: String, in target: String) -> MatchEvaluation? {
        guard !target.isEmpty else { return nil }

        // Zero-allocation ASCII fast-path (avoids heap allocations on 99% non-matching items)
        if query.utf8.allSatisfy({ $0 < 128 }) && target.utf8.allSatisfy({ $0 < 128 }) {
            let qRaw = Array(query.utf8)
            guard qRaw.count >= 2 else { return nil }
            var qBytes = qRaw
            for i in 0..<qBytes.count where qBytes[i] >= 65 && qBytes[i] <= 90 {
                qBytes[i] += 32
            }

            let targetUTF8 = target.utf8
            guard targetUTF8.count >= qBytes.count else { return nil }

            // Pass 1: existence check with zero allocations
            var qIdx = 0
            for tByte in targetUTF8 {
                let lb = (tByte >= 65 && tByte <= 90) ? (tByte + 32) : tByte
                if lb == qBytes[qIdx] {
                    qIdx += 1
                    if qIdx == qBytes.count { break }
                }
            }
            guard qIdx == qBytes.count else { return nil }

            // Pass 2: collect matched ASCII byte offsets (which equal UTF-16 offsets for pure ASCII)
            var matchedOffsets: [Int] = []
            matchedOffsets.reserveCapacity(qBytes.count)
            qIdx = 0
            var offset = 0
            for tByte in targetUTF8 {
                let lb = (tByte >= 65 && tByte <= 90) ? (tByte + 32) : tByte
                if lb == qBytes[qIdx] {
                    matchedOffsets.append(offset)
                    qIdx += 1
                    if qIdx == qBytes.count { break }
                }
                offset += 1
            }

            var merged: [MatchRange] = []
            merged.reserveCapacity(matchedOffsets.count)
            for off in matchedOffsets {
                if let last = merged.last, last.location + last.length == off {
                    merged[merged.count - 1] = MatchRange(location: last.location, length: last.length + 1)
                } else {
                    merged.append(MatchRange(location: off, length: 1))
                }
            }

            let firstOffset = matchedOffsets[0]
            let lastOffset = matchedOffsets[matchedOffsets.count - 1]
            let span = max(1, lastOffset - firstOffset + 1)
            let compactness = Double(qBytes.count) / Double(span)
            let prefixBonus = (firstOffset == 0) ? 50.0 : 0.0
            let score = 380.0 + compactness * 120.0 + prefixBonus
            return MatchEvaluation(score: score, matchRanges: merged)
        }

        let qChars = Array(query.lowercased())
        guard qChars.count >= 2 else { return nil }

        var matchedIndices: [String.Index] = []
        matchedIndices.reserveCapacity(qChars.count)

        var qIdx = 0
        var idx = target.startIndex
        while idx < target.endIndex && qIdx < qChars.count {
            let ch = target[idx]
            let lowerCh: Character?
            if let ascii = ch.asciiValue {
                lowerCh = (ascii >= 65 && ascii <= 90) ? Character(UnicodeScalar(ascii + 32)) : ch
            } else {
                lowerCh = String(ch).lowercased().first
            }
            if lowerCh == qChars[qIdx] {
                matchedIndices.append(idx)
                qIdx += 1
            }
            idx = target.index(after: idx)
        }

        guard qIdx == qChars.count else { return nil }

        var ranges: [MatchRange] = []
        for mIdx in matchedIndices {
            let nextIdx = target.index(after: mIdx)
            if let mr = MatchRange(range: mIdx..<nextIdx, in: target) {
                ranges.append(mr)
            }
        }

        let firstOffset = target.distance(from: target.startIndex, to: matchedIndices[0])
        let lastOffset = target.distance(from: target.startIndex, to: matchedIndices[matchedIndices.count - 1])
        let span = max(1, lastOffset - firstOffset + 1)
        let compactness = Double(qChars.count) / Double(span)
        let prefixBonus = (firstOffset == 0) ? 50.0 : 0.0
        let score = 380.0 + compactness * 120.0 + prefixBonus

        return MatchEvaluation(score: score, matchRanges: mergeAdjacentRanges(ranges))
    }

    private static func deduplicateRanges(_ ranges: [MatchRange]) -> [MatchRange] {
        var seen = Set<MatchRange>()
        var result: [MatchRange] = []
        for r in ranges where !seen.contains(r) {
            seen.insert(r)
            result.append(r)
        }
        return result
    }

    private static func mergeAdjacentRanges(_ ranges: [MatchRange]) -> [MatchRange] {
        let sorted = ranges.sorted { $0.location < $1.location }
        var merged: [MatchRange] = []
        for r in sorted {
            if let last = merged.last, last.location + last.length == r.location {
                merged[merged.count - 1] = MatchRange(location: last.location, length: last.length + r.length)
            } else {
                merged.append(r)
            }
        }
        return merged
    }
}

/// Builds standardized Dock `ActionItem` lists.
public enum DockActionFactory {
    public static func appActions(
        isRunning: Bool,
        supportsNewDocument: Bool,
        isOribarSelf: Bool = false
    ) -> [ActionItem] {
        var actions: [ActionItem] = [
            ActionItem(id: "appOpen", kind: .open, title: "Open", iconName: "arrow.up.forward.app", commandBadge: "O", isPrimary: true)
        ]
        if supportsNewDocument {
            actions.append(ActionItem(id: "newDocument", kind: .newDocument, title: "New Document", iconName: "doc.badge.plus", commandBadge: "N"))
        }
        if isRunning {
            actions.append(ActionItem(id: "quitProcess", kind: .quitApp, title: "Quit App", iconName: "xmark.circle", commandBadge: "Q", requiresConfirmation: true))
            actions.append(ActionItem(id: "rebootProcess", kind: .restartApp, title: "Restart App", iconName: "arrow.clockwise.circle", commandBadge: "R", requiresConfirmation: true))
        }
        if isOribarSelf {
            actions.append(ActionItem(id: "custom.settings", kind: .custom("openSettings"), title: "Open Settings", iconName: "gearshape"))
        }
        actions.append(contentsOf: [
            ActionItem(id: "showInFinder", kind: .showInFinder, title: "Show in Finder", iconName: "folder", commandBadge: "↩"),
            ActionItem(id: "copyPath", kind: .copyPath, title: "Copy Path", iconName: "doc.on.doc"),
            ActionItem(id: "copyMore", kind: .copyMore, title: "Copy Bundle ID", iconName: "info.circle"),
            ActionItem(id: "getInfo", kind: .getInfo, title: "Get Info", iconName: "info.square", commandBadge: "I")
        ])
        return actions
    }

    public static func fileActions(
        isDirectory: Bool,
        isImage: Bool = false,
        canNewDocumentInFolder: Bool = false
    ) -> [ActionItem] {
        var actions: [ActionItem] = [
            ActionItem(id: "fileOpen", kind: .open, title: "Open", iconName: isDirectory ? "folder" : "doc", commandBadge: "O", isPrimary: true)
        ]
        if isDirectory {
            actions.append(ActionItem(id: "fileNavigatorEnterFolder", kind: .enterFolder, title: "Enter Folder", iconName: "arrow.right.to.line"))
        }
        actions.append(contentsOf: [
            ActionItem(id: "copy", kind: .copy, title: "Copy", iconName: "doc.on.clipboard", commandBadge: "C"),
            ActionItem(id: "showInFinder", kind: .showInFinder, title: "Show in Finder", iconName: "magnifyingglass.circle", commandBadge: "↩"),
            ActionItem(id: "copyPath", kind: .copyPath, title: "Copy Path", iconName: "link"),
            ActionItem(id: "moveTo", kind: .moveTo, title: "Move to...", iconName: "arrow.right.doc.on.clipboard"),
            ActionItem(id: "copyTo", kind: .copyTo, title: "Copy to...", iconName: "plus.rectangle.on.folder"),
            ActionItem(id: "airDrop", kind: .airDrop, title: "AirDrop", iconName: "airplayaudio"),
            ActionItem(id: "getInfo", kind: .getInfo, title: "Get Info", iconName: "info.circle", commandBadge: "I"),
            ActionItem(id: "fileCDCommand", kind: .cdToHere, title: "cd to Here", iconName: "terminal"),
            ActionItem(id: "openWith", kind: .openWith, title: "Open With...", iconName: "arrow.up.forward.square"),
            ActionItem(id: "copyMore", kind: .copyMore, title: "Copy Name", iconName: "text.badge.plus"),
            ActionItem(id: "moveToTrash", kind: .moveToTrash, title: "Move to Trash", iconName: "trash", commandBadge: "D", requiresConfirmation: true)
        ])
        if isImage {
            actions.insert(
                ActionItem(id: "annotateImage", kind: .annotate, title: "Annotate", iconName: "pencil.tip.crop.circle", commandBadge: "E"),
                at: 2
            )
        }
        if isDirectory && canNewDocumentInFolder {
            actions.insert(
                ActionItem(id: "newDocumentWithPath", kind: .newDocument, title: "New File", iconName: "doc.badge.plus", commandBadge: "N"),
                at: 2
            )
        }
        return actions
    }

    public static func webLinkActions(allowSaveToDirectLink: Bool = true) -> [ActionItem] {
        var actions = [
            ActionItem(id: "websiteOpen", kind: .openLink, title: "Open Link", iconName: "safari", commandBadge: "O", isPrimary: true),
            ActionItem(id: "websiteCopyLink", kind: .copyLink, title: "Copy Link", iconName: "doc.on.doc", commandBadge: "C")
        ]
        if allowSaveToDirectLink {
            actions.append(ActionItem(id: "addSafariLinkToWebsitePlugin", kind: .saveDirectLink, title: "Save to Direct Links", iconName: "bookmark.circle"))
        }
        return actions
    }
}

/// Path formatting flavors for the copy-path action (4 formats).
public enum PathCopyFormat: String, CaseIterable, Sendable {
    case posix
    case tilde
    case shellQuoted
    case fileURL

    public func format(path: String) -> String {
        switch self {
        case .posix:
            return path
        case .tilde:
            let home = NSHomeDirectory()
            if path == home { return "~" }
            if path.hasPrefix(home + "/") {
                return "~/" + String(path.dropFirst(home.count + 1))
            }
            return path
        case .shellQuoted:
            let escaped = path.replacingOccurrences(of: "'", with: "'\\''")
            return "'\(escaped)'"
        case .fileURL:
            return URL(fileURLWithPath: path).absoluteString
        }
    }
}

/// Executes real macOS file, app, pasteboard, and terminal actions cleanly without blocking.
public enum FileActionExecutor {
    public static func copyToPasteboard(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    public static func copyFileToPasteboard(at url: URL) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([url as NSURL])
    }

    public static func openFile(at path: String, withAppPath appPath: String? = nil) -> Bool {
        let url = URL(fileURLWithPath: path)
        if let appPath {
            let appURL = URL(fileURLWithPath: appPath)
            NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
            return true
        }
        return NSWorkspace.shared.open(url)
    }

    public static func revealInFinder(path: String) {
        let url = URL(fileURLWithPath: path)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    public static func trashItem(at path: String) throws -> URL? {
        let url = URL(fileURLWithPath: path)
        var resultingURL: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &resultingURL)
        return resultingURL as URL?
    }

    public static func quitApp(bundleIdentifier: String?, force: Bool = false) -> Bool {
        guard let bundleID = bundleIdentifier else { return false }
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        var acted = false
        for app in apps {
            acted = (force ? app.forceTerminate() : app.terminate()) || acted
        }
        return acted
    }

    public static func restartApp(bundleIdentifier: String?, appPath: String?) -> Bool {
        guard let appPath else { return false }
        if let bundleID = bundleIdentifier {
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID) {
                app.terminate()
            }
        }
        let appURL = URL(fileURLWithPath: appPath)
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            NSWorkspace.shared.openApplication(at: appURL, configuration: config) { _, _ in }
        }
        return true
    }

    public static func openInTerminal(directoryPath: String, terminal: PreferredTerminalApp = .terminal) -> Bool {
        let targetDir: String = {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: directoryPath, isDirectory: &isDir), isDir.boolValue {
                return directoryPath
            }
            return URL(fileURLWithPath: directoryPath).deletingLastPathComponent().path
        }()
        let dirURL = URL(fileURLWithPath: targetDir)

        let candidateBundleIDs: [String]
        switch terminal {
        case .terminal: candidateBundleIDs = ["com.apple.Terminal"]
        case .iterm2: candidateBundleIDs = ["com.googlecode.iterm2"]
        case .warp: candidateBundleIDs = ["dev.warp.Warp-Stable"]
        case .alacritty: candidateBundleIDs = ["org.alacritty"]
        case .kitty: candidateBundleIDs = ["net.kovidgoyal.kitty"]
        case .ghostty: candidateBundleIDs = ["com.mitchellh.ghostty"]
        }

        for bundleID in candidateBundleIDs {
            if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                NSWorkspace.shared.open([dirURL], withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
                return true
            }
        }
        if let termURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") {
            NSWorkspace.shared.open([dirURL], withApplicationAt: termURL, configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
            return true
        }
        return false
    }

    public static func showGetInfo(for path: String) {
        let escaped = path
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let script = "tell application \"Finder\" to open information window of (POSIX file \"\(escaped)\" as alias)"
        if let appleScript = NSAppleScript(source: script) {
            var err: NSDictionary?
            appleScript.executeAndReturnError(&err)
        }
    }

    public static func shareViaAirDrop(path: String) -> Bool {
        let url = URL(fileURLWithPath: path)
        guard let service = NSSharingService(named: .sendViaAirDrop) else { return false }
        if service.canPerform(withItems: [url]) {
            service.perform(withItems: [url])
            return true
        }
        return false
    }

    public static func openURL(_ urlString: String, browserBundleID: String? = nil) -> Bool {
        guard let url = URL(string: urlString) else { return false }
        if let browserBundleID,
           let browserURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: browserBundleID) {
            NSWorkspace.shared.open([url], withApplicationAt: browserURL, configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
            return true
        }
        return NSWorkspace.shared.open(url)
    }
}
