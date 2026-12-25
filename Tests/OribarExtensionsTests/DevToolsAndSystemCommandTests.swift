import Darwin
import Foundation
import OribarCore
import Testing
@testable import OribarExtensions

private final class LockedBuffer<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [T] = []

    func append(_ value: T) {
        lock.lock()
        storage.append(value)
        lock.unlock()
    }

    var values: [T] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}

private final class MockSystemCommandExecutor: SystemCommandExecutor, @unchecked Sendable {
    private let lock = NSLock()
    var recordedProcesses: [(String, [String])] = []
    var recordedAppleScripts: [String] = []
    var recordedURLs: [URL] = []

    private func appendProcess(_ exe: String, _ args: [String]) {
        lock.lock()
        recordedProcesses.append((exe, args))
        lock.unlock()
    }

    private func appendScript(_ script: String) {
        lock.lock()
        recordedAppleScripts.append(script)
        lock.unlock()
    }

    private func appendURL(_ url: URL) {
        lock.lock()
        recordedURLs.append(url)
        lock.unlock()
    }

    func runProcess(executablePath: String, arguments: [String]) async throws -> ShellCommandOutput {
        appendProcess(executablePath, arguments)
        if executablePath == "/usr/sbin/networksetup" && arguments == ["-listallhardwareports"] {
            return ShellCommandOutput(stdout: "Hardware Port: Wi-Fi\nDevice: en0\n", stderr: "", exitCode: 0)
        }
        return ShellCommandOutput(stdout: "ok", stderr: "", exitCode: 0)
    }

    func runAppleScript(_ script: String) async throws -> String {
        appendScript(script)
        return "ok"
    }

    func openURL(_ url: URL) async -> Bool {
        appendURL(url)
        return true
    }
}

@Suite("DevTools, System Commands & Terminal Runner")
struct DevToolsAndSystemCommandTests {
    @Test("JSON Formatter validate, pretty-print high-precision numbers, minify, escape/unescape & tree breakdown")
    func jsonFormatter() throws {
        let raw = #"{"big":900719925474099312345,"name":"Oribar\nLauncher","arr":[1,true,null]}"#
        let validation = JSONFormatterTool.validate(raw)
        #expect(validation.isValid)

        let pretty = try JSONFormatterTool.prettyPrint(raw, indentSpaces: 2, sortKeys: true)
        #expect(pretty.contains("900719925474099312345"))
        #expect(pretty.contains("  \"arr\": ["))

        let minified = try JSONFormatterTool.minify(pretty)
        #expect(!minified.contains("\n"))
        #expect(minified.contains("900719925474099312345"))

        let tree = try JSONFormatterTool.buildTree(raw)
        #expect(tree.valueType == .object)
        #expect(tree.children.count == 3)
        #expect(tree.children.first { $0.key == "arr" }?.children.count == 3)

        let escaped = JSONFormatterTool.escapeString("line1\n\"quote\"")
        #expect(escaped == #"line1\n\"quote\""#)
        #expect(try JSONFormatterTool.unescapeString(escaped) == "line1\n\"quote\"")

        let bad = "{\n  \"a\": 1,\n  \"b\": \n}"
        let badRes = JSONFormatterTool.validate(bad)
        #expect(!badRes.isValid)
        #expect(badRes.errorLine == 4)
    }

    @Test("Unix Timestamp auto-detection (10-digit s & 13-digit ms) and bidirectional ISO/local/UTC conversion")
    func unixTimestampConverter() throws {
        let ref = Date(timeIntervalSince1970: 1_700_000_000)

        let tenDigit = try #require(UnixTimestampTool.autoDetect("1700000000", referenceDate: ref, timeZone: TimeZone(secondsFromGMT: 0)!))
        #expect(tenDigit.detectedKind == .seconds)
        #expect(tenDigit.unixSeconds == 1_700_000_000)
        #expect(tenDigit.unixMilliseconds == 1_700_000_000_000)
        #expect(tenDigit.iso8601UTC == "2023-11-14T22:13:20Z")
        #expect(tenDigit.relativeTime == "just now")

        let thirteenDigit = try #require(UnixTimestampTool.autoDetect("1700000000500", referenceDate: ref, timeZone: TimeZone(secondsFromGMT: 0)!))
        #expect(thirteenDigit.detectedKind == .milliseconds)
        #expect(thirteenDigit.unixMilliseconds == 1_700_000_000_500)

        let fromISO = try #require(UnixTimestampTool.autoDetect("2023-11-14T22:13:20Z", referenceDate: ref))
        #expect(fromISO.detectedKind == .dateString)
        #expect(fromISO.unixSeconds == 1_700_000_000)

        // Not 10 or 13 digits -> autoDetect returns nil
        #expect(UnixTimestampTool.autoDetect("12345") == nil)
        // Explicit convert supports any length
        #expect(UnixTimestampTool.convert("0")?.unixSeconds == 0)
    }

    @Test("IP Lookup enumerates local network interfaces via getifaddrs and classifies IPs")
    func ipLookup() {
        let interfaces = IPLookupTool.localInterfaces(includeLoopback: true)
        #expect(!interfaces.isEmpty)
        #expect(interfaces.contains { $0.address == "127.0.0.1" || $0.address == "::1" })

        #expect(IPLookupTool.isValidIPAddress("192.168.1.1"))
        #expect(IPLookupTool.isValidIPAddress("2001:4860:4860::8888"))
        #expect(!IPLookupTool.isValidIPAddress("999.999.1.1"))
        #expect(IPLookupTool.classifyIP("192.168.1.50").contains("Private LAN"))
        #expect(IPLookupTool.classifyIP("8.8.8.8") == "Public IPv4")
    }

    @Test("Public IP & Geolocation lookup decodes GeoIP over https and says why when it fails")
    func publicIPGeoLookup() async {
        struct MockGeoTransport: HTTPTransport {
            var status = 200
            var json = #"{"ip":"8.8.8.8","success":true,"country":"United States","region":"California","city":"San Jose","connection":{"asn":15169,"org":"Google LLC","isp":"Google LLC"}}"#
            var isOffline = false
            func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
                #expect(request.url?.absoluteString.hasPrefix("https://ipwho.is/8.8.8.8?") == true)
                if isOffline { throw URLError(.notConnectedToInternet) }
                return (Data(json.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
            }
            func bytes(for request: URLRequest) async throws -> (AsyncThrowingStream<String, Error>, HTTPURLResponse) {
                throw HTTPTransportError.invalidResponse
            }
        }

        let online = await IPLookupTool.lookupPublicIP(targetIP: "8.8.8.8", transport: MockGeoTransport())
        #expect(!online.isOfflineFallback)
        #expect(online.ip == "8.8.8.8")
        #expect(online.locationSummary == "San Jose, California, United States")
        #expect(online.isp == "Google LLC")
        #expect(online.asn == "AS15169")

        let failures: [(MockGeoTransport, String)] = [
            (MockGeoTransport(isOffline: true), "Offline ("),
            (MockGeoTransport(status: 429, json: #"{"success":false,"message":"Rate limit exceeded"}"#), "Rate limit exceeded"),
            (MockGeoTransport(json: #"{"ip":"8.8.8.8","success":false,"message":"Reserved range"}"#), "Reserved range"),
            (MockGeoTransport(status: 502, json: "<html>Bad gateway</html>"), "Lookup HTTP 502")
        ]
        for (transport, note) in failures {
            let failed = await IPLookupTool.lookupPublicIP(targetIP: "8.8.8.8", transport: transport)
            #expect(failed.isOfflineFallback)
            #expect(failed.ip == "8.8.8.8")
            #expect(failed.locationSummary.hasPrefix(note), "\(failed.locationSummary)")
        }
    }

    @Test("Kill Process lists live processes and safely terminates a spawned test child process")
    func processListingAndKill() async throws {
        let allProcs = ProcessManagerTool.listProcesses()
        #expect(!allProcs.isEmpty)
        let myPID = getpid()
        #expect(allProcs.contains { $0.pid == myPID })

        // Self-protection guard
        #expect(!ProcessManagerTool.terminateProcess(pid: myPID, force: false).succeeded)
        #expect(!ProcessManagerTool.terminateProcess(pid: 1, force: true).succeeded)

        // Spawn a harmless `/bin/sleep 30` child and terminate it via ProcessManagerTool
        let sleeper = Process()
        sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep")
        sleeper.arguments = ["30"]
        try sleeper.run()
        let childPID = sleeper.processIdentifier

        let listed = ProcessManagerTool.listProcesses(filter: String(childPID))
        #expect(listed.contains { $0.pid == childPID })

        let signalRes = ProcessManagerTool.terminateProcess(pid: childPID, force: false)
        #expect(signalRes.succeeded)
        sleeper.waitUntilExit()
        #expect(!sleeper.isRunning)
    }

    @Test("Dev utilities: UUID, Base conversion, URL, Base64 & Regex")
    func devUtilities() throws {
        let uuid = DevUtilitiesTool.generateUUID(uppercase: true, hyphenated: true)
        #expect(UUID(uuidString: uuid) != nil)

        let base = try #require(DevUtilitiesTool.convertBase("0xFF"))
        #expect(base.decimal == 255)
        #expect(base.binary == "0b11111111")
        #expect(base.octal == "0o377")

        let b64 = DevUtilitiesTool.encodeBase64("Oribar")
        #expect(DevUtilitiesTool.decodeBase64(b64) == "Oribar")

        let urlEnc = DevUtilitiesTool.encodeURL("hello world&a=1")
        #expect(DevUtilitiesTool.decodeURL(urlEnc) == "hello world&a=1")

        let matches = try DevUtilitiesTool.testRegex(pattern: #"(\w+)=(\d+)"#, in: "a=10 b=20")
        #expect(matches.count == 2)
        #expect(matches[1].captureGroups == ["b", "20"])
    }

    @Test("All 19 Oribar System Commands, confirmation flags, search & safe execution")
    func systemCommands() async throws {
        #expect(SystemCommandProvider.coreOribarDefinitions.count == 19)

        let mockExec = MockSystemCommandExecutor()
        let provider = SystemCommandProvider(settingsStore: nil, sqliteStore: nil, executor: mockExec)

        let darkMatches = provider.searchItems(for: SearchQuery(rawText: "switchdarkmode"))
        #expect(darkMatches.first?.id == "ext.syscmd.switchDarkMode")
        #expect(darkMatches.first?.actions.first?.requiresConfirmation == false)

        let shutdownMatches = provider.searchItems(for: SearchQuery(rawText: "shutdown"))
        #expect(shutdownMatches.first?.id == "ext.syscmd.shutdown")
        #expect(shutdownMatches.first?.actions.first?.requiresConfirmation == true)

        let zhMatches = provider.searchItems(for: SearchQuery(rawText: "suoping"))
        #expect(zhMatches.contains { $0.id == "ext.syscmd.lockScreen" })

        for def in SystemCommandProvider.coreOribarDefinitions {
            let outcome = try await provider.execute(commandID: def.commandID)
            #expect(outcome.succeeded)
        }
        #expect(!mockExec.recordedAppleScripts.isEmpty)
        #expect(!mockExec.recordedProcesses.isEmpty)
    }

    @Test("Terminal Runner (>) captures live stdout/stderr, exit code, zsh history & Terminal/iTerm2/Warp/Ghostty")
    func terminalRunner() async throws {
        let mockExec = MockSystemCommandExecutor()
        let runner = TerminalRunner(settingsStore: nil, executor: mockExec)

        let box = LockedBuffer<TerminalOutputChunk>()
        let res = try await runner.executeCommand(
            "echo hello_stdout && echo hello_stderr >&2 && exit 0",
            workingDirectory: URL(fileURLWithPath: "/tmp")
        ) { chunk in
            box.append(chunk)
        }

        #expect(res.exitCode == 0)
        #expect(res.stdout.contains("hello_stdout"))
        #expect(res.stderr.contains("hello_stderr"))
        #expect(!box.values.isEmpty)

        let failing = try await runner.executeCommand("exit 42", workingDirectory: URL(fileURLWithPath: "/tmp"))
        #expect(failing.exitCode == 42)

        // Zsh extended history line parsing
        #expect(TerminalRunner.parseHistoryLine(": 1700000000:0;git status -sb") == "git status -sb")

        // Terminal app launch integrations
        for app in [PreferredTerminalApp.terminal, .iterm2, .warp, .ghostty] {
            _ = try await runner.openInPreferredTerminal(command: "ls -la", directory: "/tmp", app: app)
        }
        #expect(mockExec.recordedAppleScripts.count == 2) // Terminal + iTerm2
        #expect(mockExec.recordedProcesses.count == 2)    // Warp + Ghostty
    }

    @Test("OribarExtensionsModule unified SearchProvider integrates calculator, devtools, commands & terminal")
    func extensionsSearchProviderIntegration() async throws {
        let copiedBox = LockedBuffer<String>()
        let mockExec = MockSystemCommandExecutor()
        let module = OribarExtensionsModule(
            sqliteStore: try SQLiteStore.inMemory(),
            settingsStore: nil,
            systemExecutor: mockExec,
            allowFreeWebTranslateFallback: false,
            copyToPasteboard: { text in
                copiedBox.append(text)
            }
        )

        let ctx = SearchContext()
        let calcItems = await module.search(query: SearchQuery(rawText: "100 + 23.45"), context: ctx)
        let calcItem = try #require(calcItems.first)
        #expect(calcItem.category == .calculator)
        _ = try await module.execute(action: calcItem.actions[0], on: calcItem)
        #expect(copiedBox.values.last == "123.45")

        let jsonItems = await module.search(query: SearchQuery(rawText: #"{"a":1}"#), context: ctx)
        #expect(jsonItems.first?.id == "ext.devtools.json.live")

        let tsItems = await module.search(query: SearchQuery(rawText: "1700000000"), context: ctx)
        #expect(tsItems.first?.id == "ext.devtools.unixtime")

        let ipItems = await module.search(query: SearchQuery(rawText: "ip"), context: ctx)
        #expect(ipItems.first?.id == "ext.devtools.ip")

        let killItems = await module.search(query: SearchQuery(rawText: "kill"), context: ctx)
        let killRoot = try #require(killItems.first)
        let childProcs = await module.enterExtension(item: killRoot, subQuery: "", context: ctx)
        #expect(!childProcs.isEmpty)

        let termItems = await module.search(query: SearchQuery(rawText: "> echo hi"), context: ctx)
        let termRoot = try #require(termItems.first)
        let termOutcome = try await module.execute(action: termRoot.actions[0], on: termRoot)
        #expect(termOutcome.bannerMessage?.contains("hi") == true)
    }
}
