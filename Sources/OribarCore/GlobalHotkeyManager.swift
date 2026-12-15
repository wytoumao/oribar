import AppKit
import Carbon
import Combine
import Foundation

public struct HotkeyModifiers: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: UInt32

    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    public static let command = HotkeyModifiers(rawValue: 1 << 0)
    public static let option = HotkeyModifiers(rawValue: 1 << 1)
    public static let shift = HotkeyModifiers(rawValue: 1 << 2)
    public static let control = HotkeyModifiers(rawValue: 1 << 3)
    public static let function = HotkeyModifiers(rawValue: 1 << 4)

    public var carbonFlags: UInt32 {
        var flags: UInt32 = 0
        if contains(.command) { flags |= UInt32(cmdKey) }
        if contains(.option) { flags |= UInt32(optionKey) }
        if contains(.shift) { flags |= UInt32(shiftKey) }
        if contains(.control) { flags |= UInt32(controlKey) }
        return flags
    }

    public init(nsFlags: NSEvent.ModifierFlags) {
        var mods: HotkeyModifiers = []
        if nsFlags.contains(.command) { mods.insert(.command) }
        if nsFlags.contains(.option) { mods.insert(.option) }
        if nsFlags.contains(.shift) { mods.insert(.shift) }
        if nsFlags.contains(.control) { mods.insert(.control) }
        if nsFlags.contains(.function) { mods.insert(.function) }
        self = mods
    }

    public var symbolString: String {
        var out = ""
        if contains(.control) { out += "⌃" }
        if contains(.option) { out += "⌥" }
        if contains(.shift) { out += "⇧" }
        if contains(.command) { out += "⌘" }
        if contains(.function) { out += "Fn" }
        return out
    }
}

public enum ModifierKey: String, Codable, Hashable, Sendable, CaseIterable {
    case command
    case option
    case shift
    case control

    public var symbol: String {
        switch self {
        case .command: return "⌘"
        case .option: return "⌥"
        case .shift: return "⇧"
        case .control: return "⌃"
        }
    }

    public var nsFlag: NSEvent.ModifierFlags {
        switch self {
        case .command: return .command
        case .option: return .option
        case .shift: return .shift
        case .control: return .control
        }
    }
}

public struct HotkeyDescriptor: Codable, Hashable, Sendable {
    public var keyCode: UInt32
    public var modifiers: HotkeyModifiers
    public var doubleTapModifier: ModifierKey?
    public var isFnKey: Bool

    public init(
        keyCode: UInt32 = 0,
        modifiers: HotkeyModifiers = [],
        doubleTapModifier: ModifierKey? = nil,
        isFnKey: Bool = false
    ) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.doubleTapModifier = doubleTapModifier
        self.isFnKey = isFnKey
    }

    public static func doubleTap(_ modifier: ModifierKey) -> HotkeyDescriptor {
        HotkeyDescriptor(keyCode: 0, modifiers: [], doubleTapModifier: modifier, isFnKey: false)
    }

    public static let fnTap = HotkeyDescriptor(keyCode: 63, modifiers: .function, doubleTapModifier: nil, isFnKey: true)

    public var displayString: String {
        if let doubleTapModifier {
            return "\(doubleTapModifier.symbol) Double-Tap"
        }
        if isFnKey {
            return "Fn"
        }
        return modifiers.symbolString + Self.keyName(for: keyCode)
    }

    public static func keyName(for keyCode: UInt32) -> String {
        switch keyCode {
        case 49: return "Space"
        case 36: return "↩"
        case 48: return "⇥"
        case 51: return "⌫"
        case 53: return "Esc"
        case 0: return "A"
        case 1: return "S"
        case 2: return "D"
        case 3: return "F"
        case 4: return "H"
        case 5: return "G"
        case 6: return "Z"
        case 7: return "X"
        case 8: return "C"
        case 9: return "V"
        case 11: return "B"
        case 12: return "Q"
        case 13: return "W"
        case 14: return "E"
        case 15: return "R"
        case 16: return "Y"
        case 17: return "T"
        case 31: return "O"
        case 32: return "U"
        case 34: return "I"
        case 35: return "P"
        case 37: return "L"
        case 38: return "J"
        case 40: return "K"
        case 45: return "N"
        case 46: return "M"
        case 43: return ","
        case 47: return "."
        case 18: return "1"
        case 19: return "2"
        case 20: return "3"
        case 21: return "4"
        case 23: return "5"
        case 22: return "6"
        case 26: return "7"
        case 28: return "8"
        case 25: return "9"
        case 29: return "0"
        case 27: return "-"
        case 24: return "="
        case 33: return "["
        case 30: return "]"
        case 41: return ";"
        case 39: return "'"
        case 42: return "\\"
        case 44: return "/"
        case 50: return "`"
        case 123: return "←"
        case 124: return "→"
        case 125: return "↓"
        case 126: return "↑"
        case 117: return "⌦"
        case 122: return "F1"
        case 120: return "F2"
        case 99: return "F3"
        case 118: return "F4"
        case 96: return "F5"
        case 97: return "F6"
        case 98: return "F7"
        case 100: return "F8"
        case 101: return "F9"
        case 109: return "F10"
        case 103: return "F11"
        case 111: return "F12"
        default: return "#\(keyCode)"
        }
    }

    public static let functionKeyCodes: Set<UInt32> = [
        122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111
    ]
}

/// Real-time modifier key hold state observed by UI components to render `⌘` / `⌥` keycap badges.
public struct ModifierHoldState: Equatable, Hashable, Sendable {
    public var isCommandHeld: Bool
    public var isOptionHeld: Bool
    public var isShiftHeld: Bool
    public var isControlHeld: Bool

    public static let none = ModifierHoldState()

    public init(
        isCommandHeld: Bool = false,
        isOptionHeld: Bool = false,
        isShiftHeld: Bool = false,
        isControlHeld: Bool = false
    ) {
        self.isCommandHeld = isCommandHeld
        self.isOptionHeld = isOptionHeld
        self.isShiftHeld = isShiftHeld
        self.isControlHeld = isControlHeld
    }

    public init(flags: NSEvent.ModifierFlags) {
        let relevant = flags.intersection([.command, .option, .shift, .control])
        self.isCommandHeld = relevant.contains(.command)
        self.isOptionHeld = relevant.contains(.option)
        self.isShiftHeld = relevant.contains(.shift)
        self.isControlHeld = relevant.contains(.control)
    }
}

/// Deterministic state machine for detecting double-tap modifier shortcuts (`⌘⌘`, `⌥⌥`, `⇧⇧`, `⌃⌃`).
public struct DoubleTapDetector: Sendable {
    public let maxInterval: TimeInterval

    private var activeDownModifier: ModifierKey?
    private var lastCompletedTapModifier: ModifierKey?
    private var lastCompletedTapTime: TimeInterval?
    private var wasAbortedByOtherKey = false

    public init(maxInterval: TimeInterval = 0.35) {
        self.maxInterval = maxInterval
    }

    /// Call whenever any non-modifier key is pressed to cancel pending modifier tap sequences.
    public mutating func handleNonModifierKeyDown() {
        wasAbortedByOtherKey = true
        lastCompletedTapModifier = nil
        lastCompletedTapTime = nil
    }

    /// Processes a modifier flags change at `timestamp` and returns the modifier if a clean double-tap occurred.
    public mutating func process(flags: NSEvent.ModifierFlags, timestamp: TimeInterval) -> ModifierKey? {
        let relevant = flags.intersection([.command, .option, .shift, .control])
        let pressed = ModifierKey.allCases.filter { relevant.contains($0.nsFlag) }

        if pressed.count > 1 {
            // Chorded modifier press cancels single-modifier double tap
            activeDownModifier = nil
            lastCompletedTapModifier = nil
            lastCompletedTapTime = nil
            wasAbortedByOtherKey = true
            return nil
        }

        if let single = pressed.first {
            // Modifier key down
            activeDownModifier = single
            wasAbortedByOtherKey = false
            return nil
        } else {
            // All modifiers released
            defer {
                activeDownModifier = nil
                wasAbortedByOtherKey = false
            }
            guard !wasAbortedByOtherKey, let released = activeDownModifier else {
                return nil
            }
            if let prevMod = lastCompletedTapModifier,
               let prevTime = lastCompletedTapTime,
               prevMod == released,
               (timestamp - prevTime) <= maxInterval {
                lastCompletedTapModifier = nil
                lastCompletedTapTime = nil
                return released
            } else {
                lastCompletedTapModifier = released
                lastCompletedTapTime = timestamp
                return nil
            }
        }
    }

    public mutating func reset() {
        activeDownModifier = nil
        lastCompletedTapModifier = nil
        lastCompletedTapTime = nil
        wasAbortedByOtherKey = false
    }
}

/// Coordinates Carbon `RegisterEventHotKey` global shortcuts, double-tap modifier shortcuts,
/// `Fn` tap shortcuts, and live `⌘` / `⌥` hold state for keycap badge overlays.
public final class GlobalHotkeyManager: ObservableObject, @unchecked Sendable {
    public static let shared = GlobalHotkeyManager()

    @Published public private(set) var modifierHoldState: ModifierHoldState = .none

    private struct CarbonRegistration {
        let id: String
        let hotKeyID: UInt32
        let descriptor: HotkeyDescriptor
        let ref: EventHotKeyRef
        let handler: @Sendable () -> Void
    }

    private struct DoubleTapRegistration {
        let id: String
        let modifier: ModifierKey
        let handler: @Sendable () -> Void
    }

    private let lock = NSLock()
    private var carbonHandlerRef: EventHandlerRef?
    private var nextCarbonID: UInt32 = 1
    private var carbonRegistrations: [UInt32: CarbonRegistration] = [:]
    private var doubleTapRegistrations: [String: DoubleTapRegistration] = [:]
    private var fnRegistrations: [String: @Sendable () -> Void] = [:]
    private var isSuspended = false
    private var suspendedCarbonSpecs: [(id: String, descriptor: HotkeyDescriptor, handler: @Sendable () -> Void)] = []
    private var detector = DoubleTapDetector()
    private var globalFlagsMonitor: Any?
    private var localFlagsMonitor: Any?
    private var globalKeyMonitor: Any?
    private var localKeyMonitor: Any?
    private var wasFnHeld = false

    public init() {}

    deinit {
        stopMonitoring()
        unregisterAll()
    }

    public func startMonitoring() {
        lock.lock()
        defer { lock.unlock() }
        installCarbonEventHandlerIfNeededLocked()
        installNSEventMonitorsLocked()
    }

    public func stopMonitoring() {
        lock.lock()
        let monitors = [globalFlagsMonitor, localFlagsMonitor, globalKeyMonitor, localKeyMonitor]
        globalFlagsMonitor = nil
        localFlagsMonitor = nil
        globalKeyMonitor = nil
        localKeyMonitor = nil
        lock.unlock()

        for monitor in monitors.compactMap({ $0 }) {
            NSEvent.removeMonitor(monitor)
        }
        DispatchQueue.main.async { [weak self] in
            self?.modifierHoldState = .none
        }
    }

    @discardableResult
    public func register(
        id: String,
        descriptor: HotkeyDescriptor,
        handler: @escaping @Sendable () -> Void
    ) -> Bool {
        unregister(id: id)

        if let doubleTapMod = descriptor.doubleTapModifier {
            lock.lock()
            doubleTapRegistrations[id] = DoubleTapRegistration(id: id, modifier: doubleTapMod, handler: handler)
            installNSEventMonitorsLocked()
            lock.unlock()
            return true
        }

        if descriptor.isFnKey {
            lock.lock()
            fnRegistrations[id] = handler
            installNSEventMonitorsLocked()
            lock.unlock()
            return true
        }

        lock.lock()
        if isSuspended {
            suspendedCarbonSpecs.removeAll { $0.id == id }
            suspendedCarbonSpecs.append((id: id, descriptor: descriptor, handler: handler))
            lock.unlock()
            return true
        }
        installCarbonEventHandlerIfNeededLocked()
        let hkNumericID = nextCarbonID
        nextCarbonID += 1
        lock.unlock()

        let signature: OSType = 0x4F524252 // 'ORBR'
        let eventHotKeyID = EventHotKeyID(signature: signature, id: hkNumericID)
        var hotKeyRef: EventHotKeyRef?
        let status = RegisterEventHotKey(
            descriptor.keyCode,
            descriptor.modifiers.carbonFlags,
            eventHotKeyID,
            GetEventDispatcherTarget(),
            0,
            &hotKeyRef
        )

        guard status == noErr, let ref = hotKeyRef else {
            return false
        }

        lock.lock()
        if isSuspended {
            // Suspended concurrently during registration: tear down active Carbon ref and stash spec.
            suspendedCarbonSpecs.removeAll { $0.id == id }
            suspendedCarbonSpecs.append((id: id, descriptor: descriptor, handler: handler))
            lock.unlock()
            UnregisterEventHotKey(ref)
            return true
        }
        carbonRegistrations[hkNumericID] = CarbonRegistration(
            id: id,
            hotKeyID: hkNumericID,
            descriptor: descriptor,
            ref: ref,
            handler: handler
        )
        lock.unlock()
        return true
    }

    public func setSuspended(_ suspended: Bool) {
        if suspended {
            lock.lock()
            guard !isSuspended else {
                lock.unlock()
                return
            }
            isSuspended = true
            let activeRegs = carbonRegistrations.values.sorted { $0.hotKeyID < $1.hotKeyID }
            for reg in activeRegs {
                suspendedCarbonSpecs.removeAll { $0.id == reg.id }
                suspendedCarbonSpecs.append((id: reg.id, descriptor: reg.descriptor, handler: reg.handler))
            }
            carbonRegistrations.removeAll()
            lock.unlock()

            for reg in activeRegs {
                UnregisterEventHotKey(reg.ref)
            }
        } else {
            lock.lock()
            guard isSuspended else {
                lock.unlock()
                return
            }
            isSuspended = false
            let specsToRestore = suspendedCarbonSpecs
            suspendedCarbonSpecs.removeAll()
            let alreadyRegistered = Set(carbonRegistrations.values.map(\.id))
            lock.unlock()

            for spec in specsToRestore where !alreadyRegistered.contains(spec.id) {
                _ = register(id: spec.id, descriptor: spec.descriptor, handler: spec.handler)
            }
        }
    }

    public func unregister(id: String) {
        lock.lock()
        doubleTapRegistrations.removeValue(forKey: id)
        fnRegistrations.removeValue(forKey: id)
        suspendedCarbonSpecs.removeAll { $0.id == id }
        let matching = carbonRegistrations.filter { $0.value.id == id }
        for (numericID, reg) in matching {
            carbonRegistrations.removeValue(forKey: numericID)
            _ = reg
        }
        lock.unlock()

        for (_, reg) in matching {
            UnregisterEventHotKey(reg.ref)
        }
    }

    public func unregisterAll() {
        lock.lock()
        let allRegs = Array(carbonRegistrations.values)
        carbonRegistrations.removeAll()
        doubleTapRegistrations.removeAll()
        fnRegistrations.removeAll()
        suspendedCarbonSpecs.removeAll()
        lock.unlock()

        for reg in allRegs {
            UnregisterEventHotKey(reg.ref)
        }
    }

    public func registeredHotkeyIDs() -> Set<String> {
        lock.lock()
        defer { lock.unlock() }
        var ids = Set(carbonRegistrations.values.map(\.id))
        ids.formUnion(doubleTapRegistrations.keys)
        ids.formUnion(fnRegistrations.keys)
        return ids
    }

    public func clearModifierHoldState() {
        DispatchQueue.main.async { [weak self] in
            self?.modifierHoldState = .none
        }
    }

    internal func setModifierHoldStateForTesting(_ state: ModifierHoldState) {
        modifierHoldState = state
    }

    // MARK: - Private Event Plumbing

    private func installCarbonEventHandlerIfNeededLocked() {
        guard carbonHandlerRef == nil else { return }
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let userData = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())
        var handlerRef: EventHandlerRef?
        let status = InstallEventHandler(
            GetEventDispatcherTarget(),
            { _, event, userData -> OSStatus in
                guard let event, let userData else { return OSStatus(eventNotHandledErr) }
                let manager = Unmanaged<GlobalHotkeyManager>.fromOpaque(userData).takeUnretainedValue()
                var hotKeyID = EventHotKeyID()
                let err = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard err == noErr else { return err }
                manager.dispatchCarbonHotKey(id: hotKeyID.id)
                return noErr
            },
            1,
            &eventType,
            userData,
            &handlerRef
        )
        if status == noErr {
            carbonHandlerRef = handlerRef
        }
    }

    private func dispatchCarbonHotKey(id: UInt32) {
        lock.lock()
        let suspended = isSuspended
        let handler = suspended ? nil : carbonRegistrations[id]?.handler
        lock.unlock()
        if let handler {
            DispatchQueue.main.async { handler() }
        }
    }

    private func installNSEventMonitorsLocked() {
        if globalFlagsMonitor == nil {
            globalFlagsMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
                self?.handleFlagsChanged(event)
            }
        }
        if localFlagsMonitor == nil {
            localFlagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
                self?.handleFlagsChanged(event)
                return event
            }
        }
        if globalKeyMonitor == nil {
            globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] _ in
                self?.handleNonModifierKeyDown()
            }
        }
        if localKeyMonitor == nil {
            localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                self?.handleNonModifierKeyDown()
                return event
            }
        }
    }

    private func handleNonModifierKeyDown() {
        lock.lock()
        detector.handleNonModifierKeyDown()
        wasFnHeld = false
        lock.unlock()
    }

    private func handleFlagsChanged(_ event: NSEvent) {
        let holdState = ModifierHoldState(flags: event.modifierFlags)
        DispatchQueue.main.async { [weak self] in
            if self?.modifierHoldState != holdState {
                self?.modifierHoldState = holdState
            }
        }

        lock.lock()
        if isSuspended {
            detector.reset()
            wasFnHeld = false
            lock.unlock()
            return
        }
        let doubleTapTriggered = detector.process(flags: event.modifierFlags, timestamp: event.timestamp)
        let dtHandlers = doubleTapTriggered.map { mod in
            doubleTapRegistrations.values.filter { $0.modifier == mod }.map { $0.handler }
        } ?? []

        // Detect clean Fn press & release
        let fnNow = event.modifierFlags.contains(.function)
        let otherMods = !event.modifierFlags.intersection([.command, .option, .shift, .control]).isEmpty
        var fnHandlersToRun: [@Sendable () -> Void] = []
        if fnNow && !otherMods {
            wasFnHeld = true
        } else if !fnNow && wasFnHeld && !otherMods {
            wasFnHeld = false
            fnHandlersToRun = Array(fnRegistrations.values)
        } else if otherMods {
            wasFnHeld = false
        }
        lock.unlock()

        for handler in dtHandlers + fnHandlersToRun {
            DispatchQueue.main.async { handler() }
        }
    }
}
