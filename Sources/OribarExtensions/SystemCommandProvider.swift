import AppKit
import Foundation
import OribarCore

// MARK: - Command Executor Abstraction (Safe Testing + Live Execution)

public struct ShellCommandOutput: Hashable, Sendable {
    public let stdout: String
    public let stderr: String
    public let exitCode: Int32

    public init(stdout: String, stderr: String, exitCode: Int32) {
        self.stdout = stdout
        self.stderr = stderr
        self.exitCode = exitCode
    }
}

public protocol SystemCommandExecutor: Sendable {
    func runProcess(executablePath: String, arguments: [String]) async throws -> ShellCommandOutput
    func runAppleScript(_ script: String) async throws -> String
    func openURL(_ url: URL) async -> Bool
}

public final class LiveSystemCommandExecutor: SystemCommandExecutor, @unchecked Sendable {
    public static let shared = LiveSystemCommandExecutor()

    public init() {}

    public func runProcess(executablePath: String, arguments: [String]) async throws -> ShellCommandOutput {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: executablePath)
                proc.arguments = arguments
                let outPipe = Pipe()
                let errPipe = Pipe()
                proc.standardOutput = outPipe
                proc.standardError = errPipe
                do {
                    try proc.run()
                    let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                    let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                    proc.waitUntilExit()
                    continuation.resume(returning: ShellCommandOutput(
                        stdout: String(data: outData, encoding: .utf8) ?? "",
                        stderr: String(data: errData, encoding: .utf8) ?? "",
                        exitCode: proc.terminationStatus
                    ))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    public func runAppleScript(_ script: String) async throws -> String {
        let out = try await runProcess(executablePath: "/usr/bin/osascript", arguments: ["-e", script])
        if out.exitCode != 0 {
            throw NSError(
                domain: "OribarSystemCommand",
                code: Int(out.exitCode),
                userInfo: [NSLocalizedDescriptionKey: out.stderr.isEmpty ? "AppleScript failed" : out.stderr]
            )
        }
        return out.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func openURL(_ url: URL) async -> Bool {
        await MainActor.run {
            NSWorkspace.shared.open(url)
        }
    }
}

// MARK: - System Command Catalog (All 19 Oribar Commands + Utilities)

public struct SystemCommandDefinition: Identifiable, Hashable, Sendable {
    public var id: String { commandID }
    public let commandID: String
    public let displayName: String
    public let chineseName: String
    public let defaultKeyword: String
    public let iconName: String
    public let defaultNeedsConfirmation: Bool
    public let defaultEnabled: Bool
    public let supportsSecondaryMode: Bool
    public let isCoreOribarCommand: Bool

    public init(
        commandID: String,
        displayName: String,
        chineseName: String,
        defaultKeyword: String,
        iconName: String,
        defaultNeedsConfirmation: Bool,
        defaultEnabled: Bool = true,
        supportsSecondaryMode: Bool = false,
        isCoreOribarCommand: Bool = true
    ) {
        self.commandID = commandID
        self.displayName = displayName
        self.chineseName = chineseName
        self.defaultKeyword = defaultKeyword
        self.iconName = iconName
        self.defaultNeedsConfirmation = defaultNeedsConfirmation
        self.defaultEnabled = defaultEnabled
        self.supportsSecondaryMode = supportsSecondaryMode
        self.isCoreOribarCommand = isCoreOribarCommand
    }
}

public struct SystemCommandExecutionOutcome: Hashable, Sendable {
    public let commandID: String
    public let succeeded: Bool
    public let message: String
    public let enteredExtensionMode: ExtensionMode?

    public init(
        commandID: String,
        succeeded: Bool,
        message: String,
        enteredExtensionMode: ExtensionMode? = nil
    ) {
        self.commandID = commandID
        self.succeeded = succeeded
        self.message = message
        self.enteredExtensionMode = enteredExtensionMode
    }
}

public final class SystemCommandProvider: @unchecked Sendable {
    private static let lastExecutedKey = "oribar.syscommand.last_executed.v1"

    private let settingsStore: SettingsStore?
    private let sqliteStore: SQLiteStore?
    private let executor: SystemCommandExecutor
    private let lock = NSLock()
    private var lastExecutedMap: [String: TimeInterval]

    public init(
        settingsStore: SettingsStore? = nil,
        sqliteStore: SQLiteStore? = nil,
        executor: SystemCommandExecutor = LiveSystemCommandExecutor.shared
    ) {
        self.settingsStore = settingsStore
        self.sqliteStore = sqliteStore
        self.executor = executor
        if let sqliteStore,
           let saved = try? sqliteStore.codable([String: TimeInterval].self, forKey: Self.lastExecutedKey) {
            self.lastExecutedMap = saved
        } else {
            self.lastExecutedMap = [:]
        }
    }

    /// Built-in Oribar system commands, including `finderCut` and `keyboardClean`.
    public static let coreOribarDefinitions: [SystemCommandDefinition] = [
        SystemCommandDefinition(commandID: "switchBluetooth", displayName: "Switch Bluetooth", chineseName: "开关蓝牙", defaultKeyword: "bluetoothswitch", iconName: "antenna.radiowaves.left.and.right", defaultNeedsConfirmation: true),
        SystemCommandDefinition(commandID: "switchWiFi", displayName: "Switch Wi-Fi", chineseName: "开关 Wi-Fi", defaultKeyword: "wifiswitch", iconName: "wifi", defaultNeedsConfirmation: true),
        SystemCommandDefinition(commandID: "ejectVolume", displayName: "Eject All Volumes", chineseName: "推出所有磁盘", defaultKeyword: "popallvolume", iconName: "eject.fill", defaultNeedsConfirmation: true, supportsSecondaryMode: true),
        SystemCommandDefinition(commandID: "switchHiddenFiles", displayName: "Show/Hide Hidden Files", chineseName: "显示/隐藏隐藏文件", defaultKeyword: "showhiddenfiles", iconName: "eye.slash", defaultNeedsConfirmation: false),
        SystemCommandDefinition(commandID: "switchHiddenDesktopFiles", displayName: "Show/Hide Desktop Files", chineseName: "隐藏/显示桌面文档", defaultKeyword: "hidedesktopfiles", iconName: "menubar.dock.rectangle", defaultNeedsConfirmation: false),
        SystemCommandDefinition(commandID: "switchDarkMode", displayName: "Switch Dark Mode", chineseName: "切换深色模式", defaultKeyword: "switchdarkmode", iconName: "circle.lefthalf.filled", defaultNeedsConfirmation: false),
        SystemCommandDefinition(commandID: "resetTrackpadZoomInOut", displayName: "Reset Trackpad Zoom", chineseName: "重置触控板缩放", defaultKeyword: "resettrackpadzoomin/out", iconName: "hand.pinch", defaultNeedsConfirmation: false),
        SystemCommandDefinition(commandID: "showTrash", displayName: "Show Trash", chineseName: "显示废纸篓", defaultKeyword: "showtrash", iconName: "trash", defaultNeedsConfirmation: false),
        SystemCommandDefinition(commandID: "emptyTrash", displayName: "Empty Trash", chineseName: "清空废纸篓", defaultKeyword: "emptytrash", iconName: "trash.fill", defaultNeedsConfirmation: true),
        SystemCommandDefinition(commandID: "activeScreenSaver", displayName: "Screen Saver", chineseName: "启动屏幕保护程序", defaultKeyword: "screensaver", iconName: "sparkles.tv", defaultNeedsConfirmation: false),
        SystemCommandDefinition(commandID: "sleep", displayName: "Sleep", chineseName: "进入睡眠", defaultKeyword: "entersleep", iconName: "moon.zzz.fill", defaultNeedsConfirmation: true),
        SystemCommandDefinition(commandID: "displaySleep", displayName: "Display Sleep", chineseName: "显示器睡眠", defaultKeyword: "displaysleep", iconName: "display", defaultNeedsConfirmation: false),
        SystemCommandDefinition(commandID: "shutdown", displayName: "Shut Down", chineseName: "关机", defaultKeyword: "shutdown", iconName: "power", defaultNeedsConfirmation: true),
        SystemCommandDefinition(commandID: "restart", displayName: "Restart", chineseName: "重启电脑", defaultKeyword: "restart", iconName: "arrow.clockwise.circle", defaultNeedsConfirmation: true),
        SystemCommandDefinition(commandID: "switchTrackpadScrollDirection", displayName: "Switch Trackpad Scroll", chineseName: "切换滚动方向", defaultKeyword: "trackpad", iconName: "arrow.up.arrow.down", defaultNeedsConfirmation: true),
        SystemCommandDefinition(commandID: "rebuildSpotlightIndex", displayName: "Rebuild Spotlight Index", chineseName: "重置 Spotlight 索引", defaultKeyword: "reindex", iconName: "magnifyingglass.circle", defaultNeedsConfirmation: true),
        SystemCommandDefinition(commandID: "lockScreen", displayName: "Lock Screen", chineseName: "锁屏", defaultKeyword: "lockscreen", iconName: "lock.fill", defaultNeedsConfirmation: true),
        SystemCommandDefinition(commandID: "finderCut", displayName: "Finder Command+X", chineseName: "Finder Command+X 剪切", defaultKeyword: "findercut", iconName: "scissors", defaultNeedsConfirmation: false, defaultEnabled: false),
        SystemCommandDefinition(commandID: "keyboardClean", displayName: "Clean Screen & Keyboard", chineseName: "清洁屏幕与键盘", defaultKeyword: "cleanscreen", iconName: "keyboard", defaultNeedsConfirmation: false)
    ]

    /// Additional macOS productivity system commands (Volume/Mute, Hide All, Relaunch Finder, Network info).
    public static let extraDefinitions: [SystemCommandDefinition] = [
        SystemCommandDefinition(commandID: "toggleMute", displayName: "Toggle Volume Mute", chineseName: "静音/取消静音", defaultKeyword: "mute", iconName: "speaker.slash.fill", defaultNeedsConfirmation: false, isCoreOribarCommand: false),
        SystemCommandDefinition(commandID: "volumeUp", displayName: "Volume Up", chineseName: "增大音量", defaultKeyword: "volumeup", iconName: "speaker.wave.3.fill", defaultNeedsConfirmation: false, isCoreOribarCommand: false),
        SystemCommandDefinition(commandID: "volumeDown", displayName: "Volume Down", chineseName: "减小音量", defaultKeyword: "volumedown", iconName: "speaker.wave.1.fill", defaultNeedsConfirmation: false, isCoreOribarCommand: false),
        SystemCommandDefinition(commandID: "hideAllApps", displayName: "Hide All Apps", chineseName: "隐藏所有应用", defaultKeyword: "hideall", iconName: "rectangle.stack.badge.minus", defaultNeedsConfirmation: false, isCoreOribarCommand: false),
        SystemCommandDefinition(commandID: "relaunchFinder", displayName: "Relaunch Finder", chineseName: "重启访达", defaultKeyword: "relaunchfinder", iconName: "folder.badge.gearshape", defaultNeedsConfirmation: false, isCoreOribarCommand: false),
        SystemCommandDefinition(commandID: "wifiBluetoothInfo", displayName: "Wi-Fi & Bluetooth Info", chineseName: "Wi-Fi 与蓝牙信息", defaultKeyword: "netinfo", iconName: "wifi.circle", defaultNeedsConfirmation: false, isCoreOribarCommand: false)
    ]

    public static let allDefinitions: [SystemCommandDefinition] = coreOribarDefinitions + extraDefinitions

    public func effectiveConfigs() -> [(definition: SystemCommandDefinition, keyword: String, needsConfirmation: Bool, isEnabled: Bool)] {
        let configured = settingsStore?.snapshot.systemCommands ?? SettingsSnapshot.defaultSystemCommands
        var byID: [String: SystemCommandConfig] = [:]
        for cfg in configured {
            byID[cfg.commandID] = cfg
        }

        return Self.allDefinitions.map { def in
            if let cfg = byID[def.commandID] {
                return (def, cfg.keyword, cfg.needsConfirmation, cfg.isEnabled)
            }
            return (def, def.defaultKeyword, def.defaultNeedsConfirmation, def.defaultEnabled)
        }
    }

    public func searchItems(for query: SearchQuery) -> [SearchItem] {
        let q = query.cleanText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        let lower = q.lowercased()
        let pinyin = PinyinEngine.shared

        var results: [SearchItem] = []
        for entry in effectiveConfigs() where entry.isEnabled {
            let def = entry.definition
            var bestScore: Double = 0
            var matchRanges: [MatchRange] = []

            if entry.keyword.lowercased() == lower {
                bestScore = 950
            } else if entry.keyword.lowercased().hasPrefix(lower) {
                bestScore = 880
            } else if let m = pinyin.match(query: q, in: def.displayName) {
                bestScore = m.score * 0.9
                matchRanges = m.matchRanges
            } else if let mZH = pinyin.match(query: q, in: def.chineseName) {
                bestScore = mZH.score * 0.9
            } else {
                let exactPy = CurrencyConverter.literalMandarinPinyin(def.chineseName)
                if exactPy == lower {
                    bestScore = 790
                } else if exactPy.hasPrefix(lower) {
                    bestScore = 730
                } else if entry.keyword.localizedCaseInsensitiveContains(q) {
                    bestScore = 760
                }
            }

            guard bestScore > 0 else { continue }

            let lastDate = lastExecutedDate(for: def.commandID)
            results.append(SearchItem(
                id: "ext.syscmd.\(def.commandID)",
                title: def.displayName,
                subtitle: "\(def.chineseName) · Keyword: \(entry.keyword)\(entry.needsConfirmation ? " (Confirm)" : "")",
                category: .systemCommand,
                iconName: def.iconName,
                keywords: [entry.keyword, def.chineseName, def.displayName],
                supportsSecondaryMode: def.supportsSecondaryMode,
                score: bestScore,
                matchRanges: matchRanges,
                actions: [
                    ActionItem(
                        id: "exec.\(def.commandID)",
                        kind: .execute,
                        title: "Execute",
                        iconName: "play.fill",
                        isPrimary: true,
                        requiresConfirmation: entry.needsConfirmation
                    )
                ],
                preview: .systemCommand(
                    keyword: entry.keyword,
                    needsConfirm: entry.needsConfirmation,
                    lastExecuted: lastDate
                ),
                metadata: [
                    "commandID": def.commandID,
                    "keyword": entry.keyword,
                    "needsConfirmation": entry.needsConfirmation ? "true" : "false"
                ]
            ))
        }

        return results.sorted { $0.score > $1.score }
    }

    /// Secondary mode items for `ejectVolume` (`popallvolume` + `Tab`) listing individual mounted external volumes.
    public func mountedEjectableVolumeItems() -> [SearchItem] {
        let keys: [URLResourceKey] = [.volumeNameKey, .volumeIsRemovableKey, .volumeIsEjectableKey, .volumeIsInternalKey]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        var items: [SearchItem] = []
        for url in urls {
            let values = try? url.resourceValues(forKeys: Set(keys))
            let isExternalOrEjectable = (values?.volumeIsRemovable == true) || (values?.volumeIsEjectable == true) || (values?.volumeIsInternal == false)
            guard isExternalOrEjectable else { continue }
            let name = values?.volumeName ?? url.lastPathComponent
            items.append(SearchItem(
                id: "ext.syscmd.volume.\(url.path)",
                title: "Eject \(name)",
                subtitle: url.path,
                category: .systemCommand,
                iconName: "externaldrive.fill.badge.minus",
                filePath: url.path,
                score: 900,
                actions: [
                    ActionItem(id: "ejectOne", kind: .execute, title: "Eject Volume", iconName: "eject.fill", isPrimary: true)
                ],
                metadata: ["commandID": "ejectSingleVolume", "volumePath": url.path]
            ))
        }
        return items
    }

    public func execute(commandID: String, volumePath: String? = nil) async throws -> SystemCommandExecutionOutcome {
        recordExecution(commandID: commandID)

        switch commandID {
        case "switchDarkMode":
            _ = try await executor.runAppleScript("tell application \"System Events\" to tell appearance preferences to set dark mode to not dark mode")
            return SystemCommandExecutionOutcome(commandID: commandID, succeeded: true, message: "Toggled macOS Dark Mode")

        case "switchHiddenFiles":
            let check = try await executor.runProcess(executablePath: "/usr/bin/defaults", arguments: ["read", "com.apple.finder", "AppleShowAllFiles"])
            let currentlyShown = check.stdout.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "true" || check.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == "1"
            let nextVal = currentlyShown ? "false" : "true"
            _ = try await executor.runProcess(executablePath: "/usr/bin/defaults", arguments: ["write", "com.apple.finder", "AppleShowAllFiles", "-bool", nextVal])
            _ = try await executor.runProcess(executablePath: "/usr/bin/killall", arguments: ["Finder"])
            return SystemCommandExecutionOutcome(commandID: commandID, succeeded: true, message: "Hidden files \(currentlyShown ? "hidden" : "shown")")

        case "switchHiddenDesktopFiles":
            let check = try await executor.runProcess(executablePath: "/usr/bin/defaults", arguments: ["read", "com.apple.finder", "CreateDesktop"])
            let raw = check.stdout.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let currentlyShown = raw.isEmpty || raw == "1" || raw == "true"
            let nextVal = currentlyShown ? "false" : "true"
            _ = try await executor.runProcess(executablePath: "/usr/bin/defaults", arguments: ["write", "com.apple.finder", "CreateDesktop", "-bool", nextVal])
            _ = try await executor.runProcess(executablePath: "/usr/bin/killall", arguments: ["Finder"])
            return SystemCommandExecutionOutcome(commandID: commandID, succeeded: true, message: "Desktop icons \(currentlyShown ? "hidden" : "shown")")

        case "showTrash":
            let trashURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash")
            _ = await executor.openURL(trashURL)
            return SystemCommandExecutionOutcome(commandID: commandID, succeeded: true, message: "Opened Trash in Finder")

        case "emptyTrash":
            _ = try await executor.runAppleScript("tell application \"Finder\" to empty trash")
            return SystemCommandExecutionOutcome(commandID: commandID, succeeded: true, message: "Emptied Trash")

        case "activeScreenSaver":
            _ = try await executor.runProcess(executablePath: "/usr/bin/open", arguments: ["-a", "ScreenSaverEngine"])
            return SystemCommandExecutionOutcome(commandID: commandID, succeeded: true, message: "Started Screen Saver")

        case "sleep":
            _ = try await executor.runProcess(executablePath: "/usr/bin/pmset", arguments: ["sleepnow"])
            return SystemCommandExecutionOutcome(commandID: commandID, succeeded: true, message: "Mac entering sleep")

        case "displaySleep":
            _ = try await executor.runProcess(executablePath: "/usr/bin/pmset", arguments: ["displaysleepnow"])
            return SystemCommandExecutionOutcome(commandID: commandID, succeeded: true, message: "Display sleeping")

        case "lockScreen":
            _ = try await executor.runAppleScript("tell application \"System Events\" to keystroke \"q\" using {control down, command down}")
            return SystemCommandExecutionOutcome(commandID: commandID, succeeded: true, message: "Locked Screen")

        case "shutdown":
            _ = try await executor.runAppleScript("tell application \"System Events\" to shut down")
            return SystemCommandExecutionOutcome(commandID: commandID, succeeded: true, message: "Shutting down")

        case "restart":
            _ = try await executor.runAppleScript("tell application \"System Events\" to restart")
            return SystemCommandExecutionOutcome(commandID: commandID, succeeded: true, message: "Restarting Mac")

        case "ejectVolume":
            _ = try await executor.runAppleScript("tell application \"Finder\" to eject (every disk whose ejectable is true)")
            return SystemCommandExecutionOutcome(commandID: commandID, succeeded: true, message: "Ejected all ejectable volumes")

        case "ejectSingleVolume":
            guard let volumePath else {
                return SystemCommandExecutionOutcome(commandID: commandID, succeeded: false, message: "Missing volume path")
            }
            let out = try await executor.runProcess(executablePath: "/usr/sbin/diskutil", arguments: ["eject", volumePath])
            return SystemCommandExecutionOutcome(
                commandID: commandID,
                succeeded: out.exitCode == 0,
                message: out.exitCode == 0 ? "Ejected \(volumePath)" : out.stderr
            )

        case "switchWiFi":
            let info = try await executor.runProcess(executablePath: "/usr/sbin/networksetup", arguments: ["-listallhardwareports"])
            let dev = Self.parseWiFiDevice(from: info.stdout) ?? "en0"
            let stateOut = try await executor.runProcess(executablePath: "/usr/sbin/networksetup", arguments: ["-getairportpower", dev])
            let isOn = stateOut.stdout.lowercased().contains(": on")
            let nextState = isOn ? "off" : "on"
            _ = try await executor.runProcess(executablePath: "/usr/sbin/networksetup", arguments: ["-setairportpower", dev, nextState])
            return SystemCommandExecutionOutcome(commandID: commandID, succeeded: true, message: "Wi-Fi (\(dev)) turned \(nextState)")

        case "switchBluetooth":
            let out = try await executor.runProcess(executablePath: "/usr/sbin/system_profiler", arguments: ["SPBluetoothDataType", "-json"])
            let isPowerOn = out.stdout.contains("State: On") || out.stdout.contains("attrib_on")
            // Attempt blueutil if installed, else open Bluetooth Settings pane cleanly
            if FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/blueutil") {
                _ = try await executor.runProcess(executablePath: "/opt/homebrew/bin/blueutil", arguments: ["--power", isPowerOn ? "0" : "1"])
                return SystemCommandExecutionOutcome(commandID: commandID, succeeded: true, message: "Toggled Bluetooth")
            }
            if let url = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings") {
                _ = await executor.openURL(url)
            }
            return SystemCommandExecutionOutcome(commandID: commandID, succeeded: true, message: "Opened Bluetooth Settings")

        case "resetTrackpadZoomInOut":
            _ = try await executor.runProcess(executablePath: "/usr/bin/defaults", arguments: ["write", "com.apple.driver.AppleBluetoothMultitouch.trackpad", "TrackpadPinch", "-int", "1"])
            return SystemCommandExecutionOutcome(commandID: commandID, succeeded: true, message: "Reset Trackpad Pinch/Zoom preference")

        case "switchTrackpadScrollDirection":
            let cur = try await executor.runProcess(executablePath: "/usr/bin/defaults", arguments: ["read", "NSGlobalDomain", "com.apple.swipescrolldirection"])
            let isNatural = cur.stdout.trimmingCharacters(in: .whitespacesAndNewlines) != "0"
            _ = try await executor.runProcess(executablePath: "/usr/bin/defaults", arguments: ["write", "NSGlobalDomain", "com.apple.swipescrolldirection", "-bool", isNatural ? "false" : "true"])
            return SystemCommandExecutionOutcome(commandID: commandID, succeeded: true, message: "Toggled Trackpad Natural Scroll")

        case "rebuildSpotlightIndex":
            let out = try await executor.runProcess(executablePath: "/usr/bin/mdutil", arguments: ["-E", "/"])
            return SystemCommandExecutionOutcome(
                commandID: commandID,
                succeeded: out.exitCode == 0,
                message: out.exitCode == 0 ? "Triggered Spotlight reindex" : out.stderr
            )

        case "finderCut":
            settingsStore?.update { $0.finderCommandXEnabled.toggle() }
            let enabled = settingsStore?.snapshot.finderCommandXEnabled ?? true
            return SystemCommandExecutionOutcome(commandID: commandID, succeeded: true, message: "Finder Command+X \(enabled ? "enabled" : "disabled")")

        case "keyboardClean":
            return SystemCommandExecutionOutcome(
                commandID: commandID,
                succeeded: true,
                message: "Keyboard & Screen Clean mode activated (hold Esc to exit)",
                enteredExtensionMode: .inAppSearch(extensionID: "KEYBOARD_CLEAN", title: "Clean Screen & Keyboard")
            )

        case "toggleMute":
            _ = try await executor.runAppleScript("set curMuted to output muted of (get volume settings)\nset volume output muted (not curMuted)")
            return SystemCommandExecutionOutcome(commandID: commandID, succeeded: true, message: "Toggled Audio Mute")

        case "volumeUp":
            _ = try await executor.runAppleScript("set curVol to output volume of (get volume settings)\nset volume output volume (curVol + 10)")
            return SystemCommandExecutionOutcome(commandID: commandID, succeeded: true, message: "Increased Volume")

        case "volumeDown":
            _ = try await executor.runAppleScript("set curVol to output volume of (get volume settings)\nset volume output volume (curVol - 10)")
            return SystemCommandExecutionOutcome(commandID: commandID, succeeded: true, message: "Decreased Volume")

        case "hideAllApps":
            _ = try await executor.runAppleScript("tell application \"System Events\" to set visible of every process whose visible is true and frontmost is false to false")
            return SystemCommandExecutionOutcome(commandID: commandID, succeeded: true, message: "Hid background apps")

        case "relaunchFinder":
            _ = try await executor.runProcess(executablePath: "/usr/bin/killall", arguments: ["Finder"])
            return SystemCommandExecutionOutcome(commandID: commandID, succeeded: true, message: "Relaunched Finder")

        case "wifiBluetoothInfo":
            let wifi = try await executor.runProcess(executablePath: "/usr/sbin/networksetup", arguments: ["-listallhardwareports"])
            let bt = try await executor.runProcess(executablePath: "/usr/sbin/system_profiler", arguments: ["SPBluetoothDataType"])
            let summary = [wifi.stdout.prefix(400), bt.stdout.prefix(400)].joined(separator: "\n---\n")
            return SystemCommandExecutionOutcome(commandID: commandID, succeeded: true, message: String(summary))

        default:
            return SystemCommandExecutionOutcome(commandID: commandID, succeeded: false, message: "Unknown system command: \(commandID)")
        }
    }

    public func lastExecutedDate(for commandID: String) -> Date? {
        lock.lock()
        let ts = lastExecutedMap[commandID]
        lock.unlock()
        return ts.map { Date(timeIntervalSince1970: $0) }
    }

    private func recordExecution(commandID: String) {
        let ts = Date().timeIntervalSince1970
        lock.lock()
        lastExecutedMap[commandID] = ts
        let snapshot = lastExecutedMap
        lock.unlock()
        try? sqliteStore?.setCodable(snapshot, forKey: Self.lastExecutedKey)
    }

    public static func parseWiFiDevice(from hardwarePortsOutput: String) -> String? {
        let lines = hardwarePortsOutput.components(separatedBy: .newlines)
        for (idx, line) in lines.enumerated() {
            if line.contains("Hardware Port: Wi-Fi") || line.contains("Hardware Port: AirPort") {
                for next in lines.dropFirst(idx + 1).prefix(3) {
                    if let range = next.range(of: "Device: ") {
                        return String(next[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                    }
                }
            }
        }
        return nil
    }
}

// MARK: - Terminal Runner (`>` prefix + Live Output + History + Terminal/iTerm2/Warp/Ghostty)

public struct TerminalOutputChunk: Hashable, Sendable {
    public enum StreamKind: String, Sendable {
        case stdout
        case stderr
    }

    public let stream: StreamKind
    public let text: String
    public let timestamp: Date

    public init(stream: StreamKind, text: String, timestamp: Date = Date()) {
        self.stream = stream
        self.text = text
        self.timestamp = timestamp
    }
}

public struct TerminalExecutionResult: Hashable, Sendable {
    public let command: String
    public let stdout: String
    public let stderr: String
    public let exitCode: Int32
    public let workingDirectory: String
    public let durationMs: Int
    public let wasTimedOut: Bool

    public init(
        command: String,
        stdout: String,
        stderr: String,
        exitCode: Int32,
        workingDirectory: String,
        durationMs: Int,
        wasTimedOut: Bool = false
    ) {
        self.command = command
        self.stdout = stdout
        self.stderr = stderr
        self.exitCode = exitCode
        self.workingDirectory = workingDirectory
        self.durationMs = durationMs
        self.wasTimedOut = wasTimedOut
    }

    public var combinedOutput: String {
        if stderr.isEmpty { return stdout }
        if stdout.isEmpty { return stderr }
        return stdout + (stdout.hasSuffix("\n") ? "" : "\n") + stderr
    }
}

public final class TerminalRunner: @unchecked Sendable {
    private let settingsStore: SettingsStore?
    private let executor: SystemCommandExecutor
    private let shellPath: String

    public init(
        settingsStore: SettingsStore? = nil,
        executor: SystemCommandExecutor = LiveSystemCommandExecutor.shared,
        shellPath: String = "/bin/zsh"
    ) {
        self.settingsStore = settingsStore
        self.executor = executor
        self.shellPath = shellPath
    }

    /// Executes a shell command in-process, streaming live stdout/stderr chunks and returning the final result.
    public func executeCommand(
        _ command: String,
        workingDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        timeoutSeconds: TimeInterval = 30.0,
        onChunk: (@Sendable (TerminalOutputChunk) -> Void)? = nil
    ) async throws -> TerminalExecutionResult {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return TerminalExecutionResult(
                command: "",
                stdout: "",
                stderr: "Empty command",
                exitCode: 1,
                workingDirectory: workingDirectory.path,
                durationMs: 0
            )
        }

        let start = Date()
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: self.shellPath)
                process.arguments = ["-lc", trimmed]
                process.currentDirectoryURL = workingDirectory

                let outPipe = Pipe()
                let errPipe = Pipe()
                process.standardOutput = outPipe
                process.standardError = errPipe

                let bufferLock = NSLock()
                var outData = Data()
                var errData = Data()
                var timedOut = false

                let timeoutWork = DispatchWorkItem {
                    if process.isRunning {
                        timedOut = true
                        process.terminate()
                    }
                }

                do {
                    try process.run()
                    try? outPipe.fileHandleForWriting.close()
                    try? errPipe.fileHandleForWriting.close()

                    let readGroup = DispatchGroup()
                    readGroup.enter()
                    DispatchQueue.global(qos: .userInitiated).async {
                        defer { readGroup.leave() }
                        let handle = outPipe.fileHandleForReading
                        while true {
                            let chunk = handle.availableData
                            if chunk.isEmpty { break }
                            bufferLock.lock()
                            outData.append(chunk)
                            bufferLock.unlock()
                            if let text = String(data: chunk, encoding: .utf8) {
                                onChunk?(TerminalOutputChunk(stream: .stdout, text: text))
                            }
                        }
                    }

                    readGroup.enter()
                    DispatchQueue.global(qos: .userInitiated).async {
                        defer { readGroup.leave() }
                        let handle = errPipe.fileHandleForReading
                        while true {
                            let chunk = handle.availableData
                            if chunk.isEmpty { break }
                            bufferLock.lock()
                            errData.append(chunk)
                            bufferLock.unlock()
                            if let text = String(data: chunk, encoding: .utf8) {
                                onChunk?(TerminalOutputChunk(stream: .stderr, text: text))
                            }
                        }
                    }

                    DispatchQueue.global(qos: .utility).asyncAfter(
                        deadline: .now() + timeoutSeconds,
                        execute: timeoutWork
                    )
                    process.waitUntilExit()
                    timeoutWork.cancel()

                    // Wait for both dedicated pipe reader loops to hit EOF before snapshotting buffers.
                    _ = readGroup.wait(timeout: .now() + (timedOut ? 0.3 : 2.0))

                    bufferLock.lock()
                    let finalOut = String(data: outData, encoding: .utf8) ?? ""
                    let finalErr = String(data: errData, encoding: .utf8) ?? ""
                    bufferLock.unlock()

                    let elapsed = max(0, Int(Date().timeIntervalSince(start) * 1000))
                    continuation.resume(returning: TerminalExecutionResult(
                        command: trimmed,
                        stdout: finalOut,
                        stderr: finalErr,
                        exitCode: process.terminationStatus,
                        workingDirectory: workingDirectory.path,
                        durationMs: elapsed,
                        wasTimedOut: timedOut
                    ))
                } catch {
                    timeoutWork.cancel()
                    try? outPipe.fileHandleForWriting.close()
                    try? errPipe.fileHandleForWriting.close()
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// Streams live terminal chunks via `AsyncThrowingStream` and finishes with exit code notice if non-zero.
    public func streamCommand(
        _ command: String,
        workingDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        timeoutSeconds: TimeInterval = 30.0
    ) -> AsyncThrowingStream<TerminalOutputChunk, Error> {
        AsyncThrowingStream { continuation in
            Task {
                do {
                    let result = try await self.executeCommand(
                        command,
                        workingDirectory: workingDirectory,
                        timeoutSeconds: timeoutSeconds
                    ) { chunk in
                        continuation.yield(chunk)
                    }
                    if result.wasTimedOut {
                        continuation.yield(TerminalOutputChunk(stream: .stderr, text: "\n[Timed out after \(Int(timeoutSeconds))s]\n"))
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }

    /// Opens and executes a command (or opens a directory) inside Terminal, iTerm2, Warp, Alacritty, Kitty, or Ghostty.
    @discardableResult
    public func openInPreferredTerminal(
        command: String? = nil,
        directory: String? = nil,
        app overrideApp: PreferredTerminalApp? = nil
    ) async throws -> ShellCommandOutput {
        let targetApp = overrideApp ?? settingsStore?.snapshot.preferredTerminal ?? .terminal
        let fullCommand: String
        if let dir = directory, !dir.isEmpty {
            let escapedDir = Self.shellSingleQuote(dir)
            if let cmd = command, !cmd.isEmpty {
                fullCommand = "cd \(escapedDir) && \(cmd)"
            } else {
                fullCommand = "cd \(escapedDir)"
            }
        } else {
            fullCommand = command ?? ""
        }

        switch targetApp {
        case .terminal:
            let escapedAS = Self.appleScriptEscape(fullCommand)
            let script = """
            tell application "Terminal"
                activate
                do script "\(escapedAS)"
            end tell
            """
            let out = try await executor.runAppleScript(script)
            return ShellCommandOutput(stdout: out, stderr: "", exitCode: 0)

        case .iterm2:
            let escapedAS = Self.appleScriptEscape(fullCommand)
            let script = """
            tell application "iTerm"
                activate
                if (count of windows) = 0 then
                    create window with default profile
                else
                    tell current window to create tab with default profile
                end if
                tell current session of current window
                    write text "\(escapedAS)"
                end tell
            end tell
            """
            let out = try await executor.runAppleScript(script)
            return ShellCommandOutput(stdout: out, stderr: "", exitCode: 0)

        case .warp:
            if let dir = directory, !dir.isEmpty {
                return try await executor.runProcess(executablePath: "/usr/bin/open", arguments: ["-a", "Warp", dir])
            }
            return try await executor.runProcess(executablePath: "/usr/bin/open", arguments: ["-a", "Warp"])

        case .ghostty:
            if let dir = directory, !dir.isEmpty, fullCommand.isEmpty {
                return try await executor.runProcess(executablePath: "/usr/bin/open", arguments: ["-a", "Ghostty", dir])
            }
            var args = ["-a", "Ghostty"]
            if !fullCommand.isEmpty {
                args.append(contentsOf: ["--args", "-e", "/bin/zsh", "-lc", "\(fullCommand); exec /bin/zsh"])
            }
            return try await executor.runProcess(executablePath: "/usr/bin/open", arguments: args)

        case .alacritty:
            var args = ["-a", "Alacritty"]
            if !fullCommand.isEmpty {
                args.append(contentsOf: ["--args", "-e", "/bin/zsh", "-lc", "\(fullCommand); exec /bin/zsh"])
            }
            return try await executor.runProcess(executablePath: "/usr/bin/open", arguments: args)

        case .kitty:
            var args = ["-a", "kitty"]
            if !fullCommand.isEmpty {
                args.append(contentsOf: ["--args", "/bin/zsh", "-lc", "\(fullCommand); exec /bin/zsh"])
            }
            return try await executor.runProcess(executablePath: "/usr/bin/open", arguments: args)
        }
    }

    /// Reads shell history from `~/.zsh_history` and `~/.bash_history`, stripping zsh extended timestamps.
    public static func readShellHistory(
        limit: Int = 200,
        filter: String = "",
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [String] {
        var commands: [String] = []
        var seen = Set<String>()

        let historyFiles = [
            homeDirectory.appendingPathComponent(".zsh_history"),
            homeDirectory.appendingPathComponent(".bash_history")
        ]

        for url in historyFiles {
            guard let data = try? Data(contentsOf: url),
                  let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
                continue
            }
            for rawLine in text.components(separatedBy: .newlines).reversed() {
                let cmd = parseHistoryLine(rawLine)
                guard !cmd.isEmpty else { continue }
                if !filter.isEmpty && !cmd.localizedCaseInsensitiveContains(filter) {
                    continue
                }
                if seen.insert(cmd).inserted {
                    commands.append(cmd)
                    if commands.count >= limit { return commands }
                }
            }
        }

        return commands
    }

    public static func parseHistoryLine(_ rawLine: String) -> String {
        let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        // Strip zsh extended history format `: 1700000000:0;git status`
        if trimmed.hasPrefix(":"), let semiIdx = trimmed.firstIndex(of: ";") {
            let prefixPart = trimmed[trimmed.index(after: trimmed.startIndex)..<semiIdx].trimmingCharacters(in: .whitespaces)
            if prefixPart.contains(":") {
                return String(trimmed[trimmed.index(after: semiIdx)...]).trimmingCharacters(in: .whitespaces)
            }
        }
        return trimmed
    }

    public func searchItems(for query: SearchQuery) -> [SearchItem] {
        let raw = query.rawText.trimmingCharacters(in: .whitespaces)
        guard raw.hasPrefix(">") else { return [] }
        let cmd = String(raw.dropFirst()).trimmingCharacters(in: .whitespaces)
        let preferred = settingsStore?.snapshot.preferredTerminal ?? .terminal

        var items: [SearchItem] = []
        let primaryTitle = cmd.isEmpty ? "Run Terminal Command" : "Run: \(cmd)"
        items.append(SearchItem(
            id: "ext.terminal.run",
            title: primaryTitle,
            subtitle: "Execute in shell or open in \(preferred.rawValue)",
            category: .extensionTool,
            iconName: "terminal.fill",
            keywords: [">", "terminal", "shell"],
            supportsSecondaryMode: true,
            score: 985.0,
            actions: [
                ActionItem(id: "runInline", kind: .execute, title: "Run Command", iconName: "play.fill", isPrimary: true),
                ActionItem(id: "openTerm", kind: .custom("openInTerminal"), title: "Open in \(preferred.rawValue)", iconName: "arrow.up.forward.app")
            ],
            preview: .text(title: "Terminal Runner", body: cmd.isEmpty ? "Type a shell command after `>`" : "$ \(cmd)", language: "bash"),
            metadata: ["command": cmd]
        ))

        let history = Self.readShellHistory(limit: 8, filter: cmd)
        for (idx, histCmd) in history.enumerated() where histCmd != cmd {
            items.append(SearchItem(
                id: "ext.terminal.hist.\(idx)",
                title: histCmd,
                subtitle: "Shell History",
                category: .extensionTool,
                iconName: "clock.arrow.circlepath",
                score: 880.0 - Double(idx * 5),
                actions: [
                    ActionItem(id: "runHist", kind: .execute, title: "Run Command", iconName: "play.fill", isPrimary: true),
                    ActionItem(id: "openTermHist", kind: .custom("openInTerminal"), title: "Open in \(preferred.rawValue)", iconName: "arrow.up.forward.app")
                ],
                preview: .text(title: "History Command", body: "$ \(histCmd)", language: "bash"),
                metadata: ["command": histCmd]
            ))
        }

        return items
    }

    private static func shellSingleQuote(_ str: String) -> String {
        "'" + str.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
    }

    private static func appleScriptEscape(_ str: String) -> String {
        str
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }
}
