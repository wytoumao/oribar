import AppKit
import Foundation
import OribarCore
import OribarExtensions
import OribarSearch
import OribarUI

/// Connects `OribarSearchModule` + `OribarClipboardModule` + `OribarExtensionsModule` (via `SearchAggregator`)
/// to `OribarUI`'s `LauncherSearchServicing` protocol.
public final class LauncherSearchAdapter: LauncherSearchServicing, @unchecked Sendable {
    public let searchModule: OribarSearchModule
    public let extensionsModule: OribarExtensionsModule
    private weak var launcherViewModel: LauncherViewModel?
    @MainActor public var onAnnotateImagePath: (String) -> Void = { _ in }
    @MainActor public var onKeyboardCleanMode: () -> Void = {}

    public init(
        searchModule: OribarSearchModule,
        extensionsModule: OribarExtensionsModule,
        launcherViewModel: LauncherViewModel? = nil
    ) {
        self.searchModule = searchModule
        self.extensionsModule = extensionsModule
        self.launcherViewModel = launcherViewModel
    }

    @MainActor
    public func attach(viewModel: LauncherViewModel) {
        self.launcherViewModel = viewModel
    }

    public func defaultSuggestions(mode: SearchMode) async -> [SearchItem] {
        let context = searchModule.aggregator.makeSearchContext()
        if mode == .docsFirst {
            return searchModule.fileNavigationProvider.listDirectory(
                directoryPath: NSHomeDirectory(),
                filterTerm: "",
                includeHidden: false,
                maxResults: 12
            )
        }
        let appItems = await searchModule.appCatalog.search(
            query: SearchQuery(rawText: "", mode: mode),
            context: context
        )
        let appsOnly = appItems.filter { $0.category == .app }
        if let ranker = searchModule.usageRanker {
            let ranked = ranker.rank(
                items: appsOnly,
                query: "",
                configuredAliases: searchModule.settingsStore.snapshot.aliases
            )
            return Array(ranked.prefix(12))
        }
        return Array(appsOnly.prefix(12))
    }

    public func search(query: SearchQuery, context: SearchContext) async -> [SearchItem] {
        let trimmed = query.cleanText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty && !query.isPathNavigation && query.activeExtensionID == nil && query.prefix == .none {
            return await defaultSuggestions(mode: query.mode)
        }
        return await searchModule.searchAggregated(query: query, context: context).items
    }

    public func enterExtension(item: SearchItem, subQuery: String, context: SearchContext) async -> [SearchItem] {
        if item.id.hasPrefix("ext.devtools.kill") {
            let procs = ProcessManagerTool.listProcesses(filter: subQuery)
            let dtos = procs.prefix(60).map {
                ProcessEntryDTO(
                    id: $0.pid,
                    name: $0.name,
                    path: $0.executablePath,
                    port: nil,
                    cpuPercent: $0.cpuPercent,
                    memoryMB: $0.memoryMB
                )
            }
            await MainActor.run { [weak launcherViewModel] in
                launcherViewModel?.processRows = dtos
            }
        }
        return await searchModule.enterExtension(item: item, subQuery: subQuery, context: context)
    }

    public func execute(action: ActionItem, on item: SearchItem) async throws -> ActionExecutionResult {
        if action.kind == .annotate, let path = item.filePath {
            await onAnnotateImagePath(path)
            return ActionExecutionResult(shouldDismissLauncher: true)
        }

        if item.id.hasPrefix("ext.terminal.") && action.kind == .execute {
            let cmd = item.metadata["command"] ?? ""
            let result = try await extensionsModule.terminalRunner.executeCommand(cmd)
            let outputText = "$ \(cmd)\n\(result.combinedOutput)"
            await MainActor.run { [weak launcherViewModel] in
                launcherViewModel?.terminalOutput = outputText
            }
            return ActionExecutionResult(
                shouldDismissLauncher: false,
                bannerMessage: "Exit \(result.exitCode)"
            )
        }

        let outcome = try await searchModule.execute(action: action, on: item)

        if case .inAppSearch(let extID, _) = outcome.enteredExtensionMode, extID == "KEYBOARD_CLEAN" {
            await onKeyboardCleanMode()
            return ActionExecutionResult(shouldDismissLauncher: true, bannerMessage: outcome.bannerMessage)
        }

        return outcome
    }
}

/// Connects `OribarSearch.WindowManagementService` + `UsageRanker` to `OribarUI.WindowManagementServicing`.
public final class WindowManagementAdapter: WindowManagementServicing {
    public let service: WindowManagementService
    public let usageRanker: UsageRanker?
    public var onBannerMessage: ((String) -> Void)?

    public init(
        service: WindowManagementService,
        usageRanker: UsageRanker? = nil,
        onBannerMessage: ((String) -> Void)? = nil
    ) {
        self.service = service
        self.usageRanker = usageRanker
        self.onBannerMessage = onBannerMessage
    }

    @MainActor
    public func isAccessibilityTrusted() -> Bool {
        LiveAXWindowSystemDriver().isAccessibilityTrusted()
    }

    @MainActor
    public func applyPreset(_ preset: WindowLayoutPreset) {
        do {
            _ = try service.applyPreset(preset)
            try? usageRanker?.recordFeatureUsage(.windowManagement)
        } catch {
            onBannerMessage?(error.localizedDescription)
        }
    }

    @MainActor
    public func applyCustomLayout(_ layout: CustomWindowLayout) {
        do {
            _ = try service.applyCustomLayout(layout)
            try? usageRanker?.recordFeatureUsage(.windowManagement)
        } catch {
            onBannerMessage?(error.localizedDescription)
        }
    }

    @MainActor
    public func saveCustomLayout(_ layout: CustomWindowLayout) throws {
        try service.saveCustomLayout(layout)
    }

    @MainActor
    public func deleteCustomLayout(id: String) {
        service.deleteCustomLayout(id: id)
    }
}

/// Connects `TerminalRunner` + `ProcessManagerTool` to `OribarUI.SystemToolsServicing`.
public final class SystemToolsAdapter: SystemToolsServicing {
    public let terminalRunner: TerminalRunner

    public init(terminalRunner: TerminalRunner) {
        self.terminalRunner = terminalRunner
    }

    @MainActor
    public func runTerminalCommand(_ command: String) async -> String {
        do {
            let res = try await terminalRunner.executeCommand(command)
            let body = res.combinedOutput.trimmingCharacters(in: .newlines)
            if res.exitCode == 0 {
                return "$ \(command)\n\(body)"
            }
            return "$ \(command)\n\(body)\n[exit \(res.exitCode)]"
        } catch {
            return "$ \(command)\nError: \(error.localizedDescription)"
        }
    }

    @MainActor
    public func listProcesses(filter: String) async -> [ProcessEntryDTO] {
        await Task.detached(priority: .userInitiated) {
            ProcessManagerTool.listProcesses(filter: filter).prefix(80).map { proc in
                ProcessEntryDTO(
                    id: proc.pid,
                    name: proc.name,
                    path: proc.executablePath,
                    port: nil,
                    cpuPercent: proc.cpuPercent,
                    memoryMB: proc.memoryMB
                )
            }
        }.value
    }

    @MainActor
    public func killProcess(pid: Int32, force: Bool) async -> Bool {
        ProcessManagerTool.terminateProcess(pid: pid, force: force).succeeded
    }
}

/// Connects SQLite-backed `OribarNotesStore` to `OribarUI.NotesServicing`.
public final class NotesAdapter: NotesServicing {
    public let notesStore: OribarNotesStore
    public let usageRanker: UsageRanker?
    public var onErrorMessage: ((String) -> Void)?

    public init(notesStore: OribarNotesStore, usageRanker: UsageRanker? = nil) {
        self.notesStore = notesStore
        self.usageRanker = usageRanker
    }

    @MainActor
    public func loadNotes(query: String) async -> [NoteEntryDTO] {
        do {
            let notes = try notesStore.searchNotes(query: query, limit: 200)
            return notes.map { note in
                NoteEntryDTO(
                    id: note.id,
                    title: note.title,
                    markdownBody: note.markdownBody,
                    tags: note.tags,
                    isPinned: note.isPinned,
                    createdAt: note.createdAt,
                    updatedAt: note.updatedAt
                )
            }
        } catch {
            onErrorMessage?("Load notes failed: \(error.localizedDescription)")
            return []
        }
    }

    @MainActor
    public func saveNote(_ note: NoteEntryDTO) async {
        do {
            if try notesStore.note(id: note.id) != nil {
                try notesStore.updateNote(
                    id: note.id,
                    title: note.title,
                    markdownBody: note.markdownBody,
                    tags: note.tags,
                    isPinned: note.isPinned,
                    at: note.updatedAt
                )
            } else {
                try notesStore.createNote(
                    id: note.id,
                    title: note.title,
                    markdownBody: note.markdownBody,
                    tags: note.tags,
                    isPinned: note.isPinned,
                    at: note.createdAt
                )
                try? usageRanker?.recordFeatureUsage(.notes)
            }
        } catch {
            onErrorMessage?("Save note failed: \(error.localizedDescription)")
        }
    }

    @MainActor
    public func deleteNote(id: String) async {
        do {
            try notesStore.deleteNote(id: id)
        } catch {
            onErrorMessage?("Delete note failed: \(error.localizedDescription)")
        }
    }

    @MainActor
    public func togglePin(id: String) async {
        do {
            _ = try notesStore.togglePin(id: id)
        } catch {
            onErrorMessage?("Toggle note pin failed: \(error.localizedDescription)")
        }
    }
}
