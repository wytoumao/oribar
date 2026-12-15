import Foundation
import OribarCore
import Testing
@testable import OribarClipboard

@Suite("OribarClipboardModule SearchProvider")
struct OribarClipboardModuleTests {
    @Test func searchProviderMatchesExtensionTriggersClipsAndExecutesActions() async throws {
        let pb = InMemoryPasteboardClient()
        let module = try OribarClipboardModule(
            sqliteStore: try .inMemory(),
            pasteboardClient: pb
        )

        let clip = try #require(try module.clipboardStore.addText(
            "Quarterly OKR Notes",
            rtfData: Data("{\\rtf1 Quarterly OKR Notes}".utf8),
            sourceAppName: "Notes"
        ))
        let snip = try module.snippetStore.createSnippet(
            title: "Daily Standup",
            content: "Standup ({date:yyyy-MM-dd}): {cursor}",
            category: .text,
            triggerKeyword: ";standup"
        )

        // Trigger keyword search ("jtb" = 剪贴板 initials)
        let triggerResults = await module.search(query: SearchQuery(rawText: "jtb"), context: SearchContext())
        #expect(triggerResults.contains(where: { $0.id == OribarClipboardModule.clipboardLauncherItemID }))

        let launcherItem = try #require(triggerResults.first(where: { $0.id == OribarClipboardModule.clipboardLauncherItemID }))
        let openClipResult = try await module.execute(action: launcherItem.actions[0], on: launcherItem)
        #expect(openClipResult.enteredExtensionMode == .clipboardList)

        // Enter secondary extension mode on Clipboard
        let extResults = await module.enterExtension(item: launcherItem, subQuery: "OKR", context: SearchContext())
        let clipResult = try #require(extResults.first(where: { $0.metadata["clipboardItemID"] == clip.id }))
        let plainPasteAction = try #require(clipResult.actions.first(where: { $0.kind == .custom("pastePlainText") }))
        let execClip = try await module.execute(action: plainPasteAction, on: clipResult)
        #expect(execClip.shouldDismissLauncher)
        #expect(pb.readPayload()?.plainText == "Quarterly OKR Notes")
        #expect(pb.readPayload()?.rtfData == nil)

        // Search & execute snippet
        let snippetResults = await module.search(query: SearchQuery(rawText: "Standup"), context: SearchContext())
        let snipResult = try #require(snippetResults.first(where: { $0.metadata["snippetID"] == snip.id }))
        let execSnip = try await module.execute(action: snipResult.actions[0], on: snipResult)
        #expect(execSnip.shouldDismissLauncher)
        #expect(pb.readPayload()?.plainText?.hasPrefix("Standup (") == true)
    }
}
