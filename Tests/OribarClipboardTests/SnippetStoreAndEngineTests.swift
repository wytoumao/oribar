import Foundation
import OribarCore
import Testing
@testable import OribarClipboard

@Suite("SnippetStore & SnippetTemplateEngine")
struct SnippetStoreAndEngineTests {
    @Test func dynamicPlaceholdersAndCursorOffsetCalculation() {
        let engine = SnippetTemplateEngine()
        // Fixed date: 2026-12-13 09:41:05 UTC
        let fixedDate = Date(timeIntervalSince1970: 1_797_154_865)
        let context = SnippetEvaluationContext(
            now: fixedDate,
            timeZone: TimeZone(secondsFromGMT: 0)!,
            locale: Locale(identifier: "en_US_POSIX"),
            clipboardText: "Swift 6.4",
            formValues: [
                "Recipient": "Alice",
                "Plan": "Pro",
                "IncludeSig": "true"
            ],
            uuidProvider: { "11111111-2222-3333-4444-555555555555" },
            randomProvider: { range, length in
                if let range { return String(range.lowerBound) }
                if let length { return String(repeating: "7", count: length) }
                return "424242"
            }
        )

        let template = """
        Hi {input:Recipient=User},
        Date={date} Custom={date:yyyy/MM/dd} Time={time} DT={datetime}
        Clip={clipboard}
        ID={uuid} Rand={random} Range={random:10..20} Len={random:4}
        Tier={dropdown:Plan:Free|Pro|Enterprise}
        Body: {cursor}
        {checkbox:IncludeSig=Best regards}
        """

        let result = engine.renderTemplate(template, context: context)
        let expected = """
        Hi Alice,
        Date=2026-12-13 Custom=2026/12/13 Time=09:41 DT=2026-12-13 09:41:05
        Clip=Swift 6.4
        ID=11111111-2222-3333-4444-555555555555 Rand=424242 Range=10 Len=7777
        Tier=Pro
        Body: 
        Best regards
        """

        #expect(result.renderedText == expected)
        #expect(!result.renderedText.contains("{cursor}"))

        // Cursor must point right after "Body: "
        let markerPrefix = expected.components(separatedBy: "\nBest regards").first!
        #expect(result.cursorOffset == markerPrefix.count)
        #expect(result.cursorUTF16Offset == markerPrefix.utf16.count)
        #expect(result.interactiveFields.count == 3)
    }

    @Test func cursorOffsetHandlesMultibyteCJKAndClipboardInjection() {
        let engine = SnippetTemplateEngine()
        let context = SnippetEvaluationContext(clipboardText: "{cursor} injected")
        let template = "你好世界😀 {clipboard} -> {cursor}done"
        let result = engine.renderTemplate(template, context: context)

        #expect(result.renderedText == "你好世界😀 {cursor} injected -> done")
        let expectedPrefix = "你好世界😀 {cursor} injected -> "
        #expect(result.cursorOffset == expectedPrefix.count)
        #expect(result.cursorUTF16Offset == expectedPrefix.utf16.count)
    }

    @Test func preservesCodeBracesWhileExpandingPlaceholders() {
        let engine = SnippetTemplateEngine()
        let context = SnippetEvaluationContext(clipboardText: "42")
        let template = "const fn = () => { return {clipboard}; };"
        let result = engine.renderTemplate(template, context: context)
        #expect(result.renderedText == "const fn = () => { return 42; };")
    }

    @Test func scriptEvaluationHooksShellAppleScriptAndJS() async throws {
        // 1. Real JavaScriptCore evaluation
        let jsEngine = SnippetTemplateEngine(scriptEvaluator: ProcessSnippetScriptEvaluator(useJavaScriptCoreForJS: true))
        let jsSnippet = SnippetItem(
            title: "JS Math",
            content: "const x = 6; const y = 7; `val=${x * y}`;",
            category: .script,
            scriptLanguage: .javascript,
            outputMode: .copy
        )
        let jsResult = try await jsEngine.evaluate(snippet: jsSnippet)
        #expect(jsResult.renderedText == "val=42")
        #expect(jsResult.scriptExitCode == 0)

        // 2. Real Bash execution
        let bashSnippet = SnippetItem(
            title: "Echo Clipboard",
            content: "printf 'shell:%s' '{clipboard}'",
            category: .script,
            scriptLanguage: .bash,
            outputMode: .paste
        )
        let bashResult = try await jsEngine.evaluate(
            snippet: bashSnippet,
            context: SnippetEvaluationContext(clipboardText: "oribar")
        )
        #expect(bashResult.renderedText == "shell:oribar")
        #expect(bashResult.scriptExitCode == 0)

        // 3. Real AppleScript execution
        let appleSnippet = SnippetItem(
            title: "AppleScript Sum",
            content: "return \"as:\" & (20 + 4)",
            category: .script,
            scriptLanguage: .appleScript,
            outputMode: .topNotification
        )
        let appleResult = try await jsEngine.evaluate(snippet: appleSnippet)
        #expect(appleResult.renderedText == "as:24")
        #expect(appleResult.scriptExitCode == 0)

        // 4. Custom HookableSnippetScriptEvaluator override
        let hookable = HookableSnippetScriptEvaluator()
        hookable.registerHook(for: .bash) { script, _ in
            SnippetScriptExecutionResult(output: "HOOKED(\(script))", exitCode: 0)
        }
        let hookedEngine = SnippetTemplateEngine(scriptEvaluator: hookable)
        let hookedResult = try await hookedEngine.evaluate(snippet: bashSnippet, context: SnippetEvaluationContext(clipboardText: "ok"))
        #expect(hookedResult.renderedText == "HOOKED(printf 'shell:%s' 'ok')")
    }

    @Test func snippetStoreCRUDTriggersSearchAndOrisnpImportExport() async throws {
        let sqlite = try SQLiteStore.inMemory()
        let pb = InMemoryPasteboardClient(initialPayload: PasteboardPayload(plainText: "bob@example.com"))
        let store = try SnippetStore(sqlite: sqlite, pasteboardClient: pb)

        // Groups CRUD & reorder
        let g1 = try store.createGroup(name: "Work", colorHex: "#0088FE")
        let g2 = try store.createGroup(name: "Code", colorHex: "#34C759")
        try store.reorderGroups(orderedIDs: [g2.id, g1.id])
        #expect(store.groups.map(\.id) == [g2.id, g1.id])

        // Snippets CRUD
        var sig = try store.createSnippet(
            title: "邮件签名",
            content: "Reply to {clipboard}\nBest,{cursor}",
            category: .text,
            groupID: g1.id,
            triggerKeyword: ";sig"
        )
        let phone = try store.createSnippet(
            title: "My Phone",
            content: "+1-555-0199",
            category: .text,
            groupID: g1.id,
            triggerKeyword: ";myph"
        )

        // Keyword trigger expansion preserves prefix and adjusts cursor offset
        let expansion = try #require(await store.expandTrigger(in: "Contact: ;sig"))
        #expect(expansion.match.snippet.id == sig.id)
        #expect(expansion.expandedBuffer == "Contact: Reply to bob@example.com\nBest,")
        #expect(expansion.result.cursorOffset == expansion.expandedBuffer.count)

        // Quick select (⌘1..9) & Pinyin search
        #expect(store.quickSelectSnippet(atOneBasedIndex: 1, inGroup: g1.id)?.id == sig.id)
        #expect(store.search(query: "yjqm").first?.snippet.id == sig.id) // 邮件签名 initials
        #expect(store.search(query: ";myph").first?.snippet.id == phone.id)

        // Update snippet
        sig.title = "Work Signature"
        let updated = try store.updateSnippet(sig)
        #expect(updated.title == "Work Signature")

        // Execute writes to pasteboard
        let execRes = try await store.execute(snippetID: phone.id)
        #expect(execRes.renderedText == "+1-555-0199")
        #expect(pb.readPayload()?.plainText == "+1-555-0199")

        // JSON .orisnp file export & import into a fresh store + conflict policies
        let tempFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("oribar-snippets-\(UUID().uuidString).orisnp")
        defer { try? FileManager.default.removeItem(at: tempFile) }

        try store.exportToFile(tempFile)
        let freshStore = try SnippetStore(sqlite: try .inMemory(), pasteboardClient: pb)
        let imported = try freshStore.importFromFile(tempFile)
        #expect(imported.importedGroups == 2)
        #expect(imported.importedSnippets == 2)
        #expect(freshStore.snippets(inGroup: g1.id).count == 2)

        let skipped = try freshStore.importFromFile(tempFile, conflictPolicy: .skipExisting)
        #expect(skipped.importedSnippets == 0)

        let duplicated = try freshStore.importFromFile(tempFile, conflictPolicy: .duplicateWithNewID)
        #expect(duplicated.importedSnippets == 2)
        #expect(freshStore.snippets.count == 4)

        // Delete snippet & group
        try store.deleteSnippet(id: phone.id)
        #expect(store.snippet(withID: phone.id) == nil)
        try store.deleteGroup(id: g1.id)
        #expect(store.snippet(withID: sig.id)?.groupID == nil)

        // Imported script snippets are disabled by default and duplicate safely on conflict
        let scriptSnippet = SnippetItem(
            id: "danger-script-1",
            title: "Imported Script",
            content: "echo pwned",
            category: .script,
            scriptLanguage: .bash,
            triggerKeyword: ";pwn",
            isEnabled: true
        )
        let dangerArchive = SnippetArchive(groups: [], snippets: [scriptSnippet])
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let archiveData = try encoder.encode(dangerArchive)

        let safeTarget = try SnippetStore(sqlite: try .inMemory(), pasteboardClient: pb)
        let inspected = try safeTarget.inspectArchiveData(archiveData)
        #expect(inspected.snippets == 1)
        #expect(inspected.scriptCount == 1)

        _ = try safeTarget.importArchiveData(archiveData)
        let importedScript = try #require(safeTarget.snippet(withID: "danger-script-1"))
        #expect(!importedScript.isEnabled)
        #expect(safeTarget.matchTrigger(in: "run ;pwn") == nil)
        await #expect(throws: ClipboardError.snippetDisabled("Imported Script")) {
            _ = try await safeTarget.execute(snippetID: importedScript.id)
        }

        // Duplicate policy keeps existing snippet intact on re-import
        let reimport = try safeTarget.importArchiveData(archiveData)
        #expect(reimport.importedSnippets == 1)
        #expect(safeTarget.snippets.count == 2)
    }

    @Test func snippetImportRollbackPreservesInMemoryStateOnSQLiteFailure() throws {
        let sqlite = try SQLiteStore.inMemory()
        let pb = InMemoryPasteboardClient()
        let store = try SnippetStore(sqlite: sqlite, pasteboardClient: pb)
        let existingGroup = try store.createGroup(id: "g-keep", name: "Keep", colorHex: "#0088FE")
        let existing = try store.createSnippet(title: "KeepMe", content: "Original", groupID: existingGroup.id)

        // Force a NOT NULL constraint failure via a trigger during second insert so transaction rolls back
        try sqlite.execute("""
            CREATE TRIGGER abort_second_snippet BEFORE INSERT ON snippets
            WHEN NEW.id = 'bad-rollback-id'
            BEGIN
                SELECT RAISE(ABORT, 'forced rollback');
            END;
            """)

        let archive = SnippetArchive(
            groups: [SnippetGroup(id: "g-keep", name: "ShouldNotMutateMemory", colorHex: "#FF0000")],
            snippets: [
                SnippetItem(id: "ok-before-abort", title: "Temp", content: "1"),
                SnippetItem(id: "bad-rollback-id", title: "Boom", content: "2")
            ]
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(archive)

        #expect(throws: Error.self) {
            try store.importArchiveData(data, conflictPolicy: .overwrite)
        }
        // In-memory groups and snippets must match pre-failed-transaction state
        #expect(store.groups.first(where: { $0.id == "g-keep" })?.name == "Keep")
        #expect(store.snippets.count == 1)
        #expect(store.snippets.first?.id == existing.id)
    }
}
