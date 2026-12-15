import Combine
import Foundation

public enum SequentialPasteOrder: String, Codable, Hashable, Sendable, CaseIterable {
    /// First copied item is pasted first (先拷贝先粘贴).
    case fifo
    /// Last copied item is pasted first (先拷贝后粘贴).
    case lifo
}

public enum SequentialPasteRemovalMode: String, Codable, Hashable, Sendable, CaseIterable {
    /// Removes the item from the queue once pasted (default).
    case removeAfterPaste
    /// Keeps the item in the queue list marked as pasted.
    case keepAfterPaste
}

public enum SequentialSplitDelimiter: Codable, Hashable, Sendable {
    case newline
    case tab
    case comma
    case semicolon
    case custom(String)

    public func split(_ text: String, trimWhitespace: Bool = true, ignoreEmpty: Bool = true) -> [String] {
        let rawParts: [String]
        switch self {
        case .newline:
            let normalized = text
                .replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
            rawParts = normalized.components(separatedBy: "\n")
        case .tab:
            rawParts = text.components(separatedBy: "\t")
        case .comma:
            rawParts = text.components(separatedBy: ",")
        case .semicolon:
            rawParts = text.components(separatedBy: ";")
        case .custom(let sep):
            if sep.isEmpty {
                rawParts = text.map { String($0) }
            } else {
                rawParts = text.components(separatedBy: sep)
            }
        }

        return rawParts.compactMap { part in
            let cleaned = trimWhitespace ? part.trimmingCharacters(in: .whitespacesAndNewlines) : part
            if ignoreEmpty && cleaned.isEmpty {
                return nil
            }
            return cleaned
        }
    }
}

public struct SequentialPasteItem: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public var plainText: String
    public var rtfData: Data?
    public var htmlString: String?
    public var imageData: Data?
    public var fileURLs: [String]
    public var sourceClipboardItemID: String?
    public let enqueuedAt: Date
    public var hasBeenPasted: Bool

    public init(
        id: String = UUID().uuidString,
        plainText: String,
        rtfData: Data? = nil,
        htmlString: String? = nil,
        imageData: Data? = nil,
        fileURLs: [String] = [],
        sourceClipboardItemID: String? = nil,
        enqueuedAt: Date = Date(),
        hasBeenPasted: Bool = false
    ) {
        self.id = id
        self.plainText = plainText
        self.rtfData = rtfData
        self.htmlString = htmlString
        self.imageData = imageData
        self.fileURLs = fileURLs
        self.sourceClipboardItemID = sourceClipboardItemID
        self.enqueuedAt = enqueuedAt
        self.hasBeenPasted = hasBeenPasted
    }
}

/// Manages Oribar's Sequential Pasteboard (`顺序粘贴板`, `⌘T`) supporting FIFO/LIFO ordering,
/// pause/resume, list-to-sequential-paste splitting, `restorePrevious()`,
/// delete-after-paste, and auto-close on empty.
public final class SequentialPasteQueue: ObservableObject, @unchecked Sendable {
    public let objectWillChange = ObservableObjectPublisher()

    private let pasteboardClient: PasteboardClient
    private let pasteEventDispatcher: PasteEventDispatching
    private weak var clipboardStore: ClipboardStore?
    private let lock = NSRecursiveLock()

    private var _storage: [SequentialPasteItem] = []
    private var _removedHistory: [SequentialPasteItem] = []
    private var _pastedIDStack: [String] = []

    private var _isActive: Bool = false
    private var _isPaused: Bool = false
    private var _order: SequentialPasteOrder = .fifo
    private var _removalMode: SequentialPasteRemovalMode = .removeAfterPaste
    private var _autoCloseWhenEmpty: Bool = false
    private var _shouldAutoClose: Bool = false
    private var _plainTextOnly: Bool = false

    public init(
        pasteboardClient: PasteboardClient = SystemPasteboardClient(),
        pasteEventDispatcher: PasteEventDispatching = SystemPasteEventDispatcher(),
        clipboardStore: ClipboardStore? = nil,
        order: SequentialPasteOrder = .fifo,
        removalMode: SequentialPasteRemovalMode = .removeAfterPaste,
        autoCloseWhenEmpty: Bool = false,
        plainTextOnly: Bool = false
    ) {
        self.pasteboardClient = pasteboardClient
        self.pasteEventDispatcher = pasteEventDispatcher
        self.clipboardStore = clipboardStore
        self._order = order
        self._removalMode = removalMode
        self._autoCloseWhenEmpty = autoCloseWhenEmpty
        self._plainTextOnly = plainTextOnly
    }

    // MARK: - State Properties

    public var isActive: Bool {
        lock.withLock { _isActive }
    }

    public var isPaused: Bool {
        lock.withLock { _isPaused }
    }

    public var order: SequentialPasteOrder {
        get { lock.withLock { _order } }
        set {
            lock.withLock { _order = newValue }
            notifyObservers()
        }
    }

    public var removalMode: SequentialPasteRemovalMode {
        get { lock.withLock { _removalMode } }
        set {
            lock.withLock { _removalMode = newValue }
            notifyObservers()
        }
    }

    public var autoCloseWhenEmpty: Bool {
        get { lock.withLock { _autoCloseWhenEmpty } }
        set {
            lock.withLock { _autoCloseWhenEmpty = newValue }
            notifyObservers()
        }
    }

    public var shouldAutoClose: Bool {
        lock.withLock { _shouldAutoClose }
    }

    public var plainTextOnly: Bool {
        get { lock.withLock { _plainTextOnly } }
        set {
            lock.withLock { _plainTextOnly = newValue }
            notifyObservers()
        }
    }

    /// Items ordered according to the active FIFO/LIFO queue mode.
    public var orderedItems: [SequentialPasteItem] {
        lock.withLock {
            _order == .fifo ? _storage : Array(_storage.reversed())
        }
    }

    /// Unpasted items remaining in paste order.
    public var remainingItems: [SequentialPasteItem] {
        orderedItems.filter { !$0.hasBeenPasted }
    }

    public var remainingCount: Int {
        lock.withLock {
            _storage.reduce(0) { $0 + ($1.hasBeenPasted ? 0 : 1) }
        }
    }

    public var totalCount: Int {
        lock.withLock { _storage.count }
    }

    public var isEmpty: Bool {
        remainingCount == 0
    }

    // MARK: - Lifecycle & Controls

    public func activate() {
        lock.withLock {
            _isActive = true
            _shouldAutoClose = false
        }
        notifyObservers()
    }

    public func deactivate() {
        lock.withLock {
            _isActive = false
        }
        notifyObservers()
    }

    public func pause() {
        lock.withLock { _isPaused = true }
        notifyObservers()
    }

    public func resume() {
        lock.withLock { _isPaused = false }
        notifyObservers()
    }

    public func togglePause() {
        lock.withLock { _isPaused.toggle() }
        notifyObservers()
    }

    public func toggleOrder() {
        lock.withLock {
            _order = (_order == .fifo) ? .lifo : .fifo
        }
        notifyObservers()
    }

    public func clear() {
        lock.withLock {
            _storage.removeAll()
            _removedHistory.removeAll()
            _pastedIDStack.removeAll()
            _shouldAutoClose = false
        }
        notifyObservers()
    }

    // MARK: - Enqueue & List-to-Sequential-Paste

    @discardableResult
    public func enqueue(_ text: String, at date: Date = Date()) -> SequentialPasteItem {
        let item = SequentialPasteItem(plainText: text, enqueuedAt: date)
        lock.withLock {
            _storage.append(item)
            _shouldAutoClose = false
        }
        notifyObservers()
        return item
    }

    @discardableResult
    public func enqueue(item clipboardItem: ClipboardItem, at date: Date = Date()) -> SequentialPasteItem {
        let imgData = clipboardItem.kind == .image ? (clipboardStore?.loadImageData(for: clipboardItem.id) ?? clipboardItem.imageData) : nil
        let seqItem = SequentialPasteItem(
            plainText: clipboardItem.plainText,
            rtfData: clipboardItem.rtfData,
            htmlString: clipboardItem.htmlString,
            imageData: imgData,
            fileURLs: clipboardItem.fileURLs,
            sourceClipboardItemID: clipboardItem.id,
            enqueuedAt: date
        )
        lock.withLock {
            _storage.append(seqItem)
            _shouldAutoClose = false
        }
        notifyObservers()
        return seqItem
    }

    @discardableResult
    public func enqueue(items clipboardItems: [ClipboardItem], at date: Date = Date()) -> [SequentialPasteItem] {
        guard !clipboardItems.isEmpty else { return [] }
        let created: [SequentialPasteItem] = clipboardItems.map { item in
            let imgData = item.kind == .image ? (clipboardStore?.loadImageData(for: item.id) ?? item.imageData) : nil
            return SequentialPasteItem(
                plainText: item.plainText,
                rtfData: item.rtfData,
                htmlString: item.htmlString,
                imageData: imgData,
                fileURLs: item.fileURLs,
                sourceClipboardItemID: item.id,
                enqueuedAt: date
            )
        }
        lock.withLock {
            _storage.append(contentsOf: created)
            _shouldAutoClose = false
        }
        notifyObservers()
        return created
    }

    /// Enqueues a newly captured pasteboard payload when the queue is active and unpaused.
    @discardableResult
    public func handleCapturedPayload(_ payload: PasteboardPayload, at date: Date = Date()) -> SequentialPasteItem? {
        let canAccept = lock.withLock { _isActive && !_isPaused }
        guard canAccept, !payload.isEmpty, !payload.isConcealedOrAutoGenerated else {
            return nil
        }

        let text = payload.plainText ?? payload.fileURLs.map(\.path).joined(separator: "\n")
        let item = SequentialPasteItem(
            plainText: text,
            rtfData: payload.rtfData,
            htmlString: payload.htmlString,
            imageData: payload.imageData,
            fileURLs: payload.fileURLs.map(\.path),
            enqueuedAt: date
        )
        lock.withLock {
            _storage.append(item)
            _shouldAutoClose = false
        }
        notifyObservers()
        return item
    }

    /// Splits multi-line or delimited text into sequential queued paste items (List-to-Sequential-Paste).
    @discardableResult
    public func splitIntoSequentialQueue(
        _ text: String,
        delimiter: SequentialSplitDelimiter = .newline,
        ignoreEmptyLines: Bool = true,
        trimWhitespace: Bool = true,
        replaceExisting: Bool = false,
        at date: Date = Date()
    ) -> [SequentialPasteItem] {
        let segments = delimiter.split(text, trimWhitespace: trimWhitespace, ignoreEmpty: ignoreEmptyLines)
        let newItems = segments.map { SequentialPasteItem(plainText: $0, enqueuedAt: date) }

        lock.withLock {
            if replaceExisting {
                _storage.removeAll()
                _removedHistory.removeAll()
                _pastedIDStack.removeAll()
            }
            _storage.append(contentsOf: newItems)
            _shouldAutoClose = false
        }
        notifyObservers()
        return newItems
    }

    @discardableResult
    public func splitClipboardItemIntoQueue(
        _ item: ClipboardItem,
        delimiter: SequentialSplitDelimiter = .newline,
        ignoreEmptyLines: Bool = true,
        trimWhitespace: Bool = true,
        replaceExisting: Bool = false,
        at date: Date = Date()
    ) -> [SequentialPasteItem] {
        let sourceText: String = {
            if item.kind == .file && !item.fileURLs.isEmpty {
                return item.fileURLs.joined(separator: "\n")
            }
            return item.plainText
        }()
        return splitIntoSequentialQueue(
            sourceText,
            delimiter: delimiter,
            ignoreEmptyLines: ignoreEmptyLines,
            trimWhitespace: trimWhitespace,
            replaceExisting: replaceExisting,
            at: date
        )
    }

    // MARK: - Step-by-Step Paste & Restore

    /// Pops/advances the next item according to FIFO/LIFO order, writes it to the pasteboard,
    /// and optionally dispatches a synthetic `⌘V` keystroke. Returns `nil` when paused or empty.
    @discardableResult
    public func pasteNext(
        ignorePause: Bool = false,
        triggerSystemPaste: Bool = false
    ) -> SequentialPasteItem? {
        let nextItem: SequentialPasteItem? = lock.withLock {
            if _isPaused && !ignorePause {
                return nil
            }

            let targetIndex: Int?
            if _order == .fifo {
                targetIndex = _storage.firstIndex(where: { !$0.hasBeenPasted })
            } else {
                targetIndex = _storage.lastIndex(where: { !$0.hasBeenPasted })
            }
            guard let idx = targetIndex else { return nil }

            var chosen = _storage[idx]
            chosen.hasBeenPasted = true

            if _removalMode == .removeAfterPaste {
                _storage.remove(at: idx)
                _removedHistory.append(chosen)
            } else {
                _storage[idx] = chosen
                _pastedIDStack.append(chosen.id)
            }

            let hasRemaining = _storage.contains(where: { !$0.hasBeenPasted })
            if _autoCloseWhenEmpty && !hasRemaining {
                _shouldAutoClose = true
            }
            return chosen
        }

        guard let nextItem else { return nil }
        writeToPasteboard(nextItem)

        if triggerSystemPaste {
            _ = pasteEventDispatcher.sendPasteShortcut()
        }
        notifyObservers()
        return nextItem
    }

    /// Restores the most recently pasted item back to the front of the remaining queue.
    @discardableResult
    public func restorePrevious() -> SequentialPasteItem? {
        let restored: SequentialPasteItem? = lock.withLock {
            if _removalMode == .removeAfterPaste {
                guard var last = _removedHistory.popLast() else { return nil }
                last.hasBeenPasted = false
                if _order == .fifo {
                    _storage.insert(last, at: 0)
                } else {
                    _storage.append(last)
                }
                _shouldAutoClose = false
                return last
            } else {
                guard let lastID = _pastedIDStack.popLast(),
                      let idx = _storage.firstIndex(where: { $0.id == lastID }) else {
                    return nil
                }
                _storage[idx].hasBeenPasted = false
                _shouldAutoClose = false
                return _storage[idx]
            }
        }
        if restored != nil { notifyObservers() }
        return restored
    }

    // MARK: - Reordering & Inline Editing

    public func moveItem(from sourceDisplayIndex: Int, to destinationDisplayIndex: Int) {
        lock.withLock {
            var current = _order == .fifo ? _storage : Array(_storage.reversed())
            guard sourceDisplayIndex >= 0, sourceDisplayIndex < current.count,
                  destinationDisplayIndex >= 0, destinationDisplayIndex < current.count,
                  sourceDisplayIndex != destinationDisplayIndex else {
                return
            }
            let moved = current.remove(at: sourceDisplayIndex)
            current.insert(moved, at: destinationDisplayIndex)
            _storage = (_order == .fifo) ? current : Array(current.reversed())
        }
        notifyObservers()
    }

    @discardableResult
    public func updateItem(id: String, newText: String) -> SequentialPasteItem? {
        let updated: SequentialPasteItem? = lock.withLock {
            guard let idx = _storage.firstIndex(where: { $0.id == id }) else { return nil }
            _storage[idx].plainText = newText
            _storage[idx].rtfData = nil
            _storage[idx].htmlString = nil
            return _storage[idx]
        }
        if updated != nil { notifyObservers() }
        return updated
    }

    public func removeItem(id: String) {
        lock.withLock {
            _storage.removeAll { $0.id == id }
            _pastedIDStack.removeAll { $0 == id }
        }
        notifyObservers()
    }

    // MARK: - Private Helpers

    private func writeToPasteboard(_ item: SequentialPasteItem) {
        let changeCount: Int
        if _plainTextOnly || (item.rtfData == nil && item.htmlString == nil && item.imageData == nil && item.fileURLs.isEmpty) {
            changeCount = pasteboardClient.writePlainText(item.plainText)
        } else {
            let payload = PasteboardPayload(
                plainText: item.plainText,
                rtfData: item.rtfData,
                htmlString: item.htmlString,
                imageData: item.imageData,
                imageUTI: item.imageData != nil ? "public.png" : nil,
                fileURLs: item.fileURLs.map { URL(fileURLWithPath: $0) }
            )
            changeCount = pasteboardClient.writePayload(payload)
        }
        clipboardStore?.suppressChangeCount(changeCount)
    }

    private func notifyObservers() {
        if Thread.isMainThread {
            objectWillChange.send()
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.objectWillChange.send()
            }
        }
    }
}
