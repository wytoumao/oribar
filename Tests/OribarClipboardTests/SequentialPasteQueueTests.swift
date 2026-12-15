import Foundation
import Testing
@testable import OribarClipboard

@Suite("SequentialPasteQueue")
struct SequentialPasteQueueTests {
    @Test func fifoAndLifoProgressionAndOrderToggle() {
        let pb = InMemoryPasteboardClient()
        let queue = SequentialPasteQueue(pasteboardClient: pb, order: .fifo)
        queue.activate()

        queue.enqueue("First")
        queue.enqueue("Second")
        queue.enqueue("Third")
        #expect(queue.remainingCount == 3)

        // FIFO pastes First -> Second
        #expect(queue.pasteNext()?.plainText == "First")
        #expect(pb.readPayload()?.plainText == "First")
        #expect(queue.remainingCount == 2)

        // Toggle to LIFO -> next paste pops Third
        queue.toggleOrder()
        #expect(queue.order == .lifo)
        #expect(queue.pasteNext()?.plainText == "Third")
        #expect(pb.readPayload()?.plainText == "Third")
        #expect(queue.remainingCount == 1)

        // Restore previous brings Third back
        let restored = queue.restorePrevious()
        #expect(restored?.plainText == "Third")
        #expect(queue.remainingCount == 2)

        #expect(queue.pasteNext()?.plainText == "Third")
        #expect(queue.pasteNext()?.plainText == "Second")
        #expect(queue.isEmpty)
        #expect(queue.pasteNext() == nil)
    }

    @Test func pauseResumeClearAndAutoClose() {
        let pb = InMemoryPasteboardClient()
        let queue = SequentialPasteQueue(
            pasteboardClient: pb,
            removalMode: .keepAfterPaste,
            autoCloseWhenEmpty: true
        )
        queue.activate()

        // Captures incoming clipboard when active & unpaused
        let captured = queue.handleCapturedPayload(PasteboardPayload(plainText: "Item A"))
        #expect(captured?.plainText == "Item A")

        queue.pause()
        #expect(queue.isPaused)
        // Paused ignores new captures and blocks pasteNext()
        #expect(queue.handleCapturedPayload(PasteboardPayload(plainText: "Ignored")) == nil)
        #expect(queue.pasteNext() == nil)

        queue.resume()
        #expect(!queue.isPaused)
        queue.enqueue("Item B")
        #expect(queue.remainingCount == 2)

        #expect(queue.pasteNext()?.plainText == "Item A")
        #expect(!queue.shouldAutoClose)
        #expect(queue.pasteNext()?.plainText == "Item B")
        #expect(queue.shouldAutoClose)

        // keepAfterPaste retains items and allows restorePrevious()
        #expect(queue.totalCount == 2)
        #expect(queue.restorePrevious()?.plainText == "Item B")
        #expect(!queue.shouldAutoClose)
        #expect(queue.remainingCount == 1)

        queue.clear()
        #expect(queue.totalCount == 0)
        #expect(queue.remainingCount == 0)
    }

    @Test func listToSequentialPasteSplittingAndReordering() {
        let pb = InMemoryPasteboardClient()
        let queue = SequentialPasteQueue(pasteboardClient: pb)

        // Multi-line CRLF / LF list
        let multiLine = "A\r\n  B  \n\nC\rD\n"
        let splitItems = queue.splitIntoSequentialQueue(multiLine, delimiter: .newline)
        #expect(splitItems.map(\.plainText) == ["A", "B", "C", "D"])
        #expect(queue.remainingCount == 4)

        // Reorder: move index 3 ("D") to index 0
        queue.moveItem(from: 3, to: 0)
        #expect(queue.remainingItems.map(\.plainText) == ["D", "A", "B", "C"])

        // Inline edit
        let firstID = queue.remainingItems[0].id
        queue.updateItem(id: firstID, newText: "D-Edited")
        #expect(queue.pasteNext()?.plainText == "D-Edited")

        // Tab & comma delimiters replacing existing queue
        let csvItems = queue.splitIntoSequentialQueue("one, two, , three", delimiter: .comma, replaceExisting: true)
        #expect(csvItems.map(\.plainText) == ["one", "two", "three"])

        let tabItems = queue.splitIntoSequentialQueue("col1\tcol2\tcol3", delimiter: .tab, replaceExisting: true)
        #expect(tabItems.map(\.plainText) == ["col1", "col2", "col3"])

        // Converting a multi-line ClipboardItem directly into the sequential queue
        let clipItem = ClipboardItem(kind: .text, plainText: "row1;row2;row3")
        let fromClip = queue.splitClipboardItemIntoQueue(clipItem, delimiter: .semicolon, replaceExisting: true)
        #expect(fromClip.map(\.plainText) == ["row1", "row2", "row3"])
        #expect(queue.pasteNext()?.plainText == "row1")
    }
}
