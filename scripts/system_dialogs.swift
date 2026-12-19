// Lists macOS system dialogs (permission / keychain / Gatekeeper prompts) that are on screen right now, so the
// desktop gates can report an environment problem as such instead of as a product failure.
// Read-only: it never clicks, dismisses or answers anything.
//
// Usage: swift scripts/system_dialogs.swift [--windows-json <fixture.json>]
// Output: one "owner=<name> pid=<n> title=<text>" line per dialog. Exit 0 = none, 3 = at least one, 64 = usage/input error.

import ApplicationServices
import CoreGraphics
import Darwin
import Foundation

/// Processes that only put a window on screen to ask the person something.
let dialogOwners: Set<String> = [
    "UserNotificationCenter",   // TCC folder / data access prompts, CFUserNotification alerts
    "CoreServicesUIAgent",      // Gatekeeper, quarantine and "app can't be opened" alerts
    "SecurityAgent",            // keychain and administrator password prompts
    "universalAccessAuthWarn",  // Accessibility permission prompt
    "Setup Assistant",          // post-update setup screens
]

var fixturePath: String?
let args = Array(CommandLine.arguments.dropFirst())
if args.count == 2 && args[0] == "--windows-json" {
    fixturePath = args[1]
} else if !args.isEmpty {
    FileHandle.standardError.write(Data("Usage: system_dialogs.swift [--windows-json <fixture.json>]\n".utf8))
    exit(64)
}

let windows: [[String: Any]]
if let fixturePath {
    guard let data = FileManager.default.contents(atPath: fixturePath),
          let parsed = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else {
        FileHandle.standardError.write(Data("Cannot read window fixture: \(fixturePath)\n".utf8))
        exit(64)
    }
    windows = parsed
} else {
    guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else {
        FileHandle.standardError.write(Data("CGWindowListCopyWindowInfo returned nothing\n".utf8))
        exit(64)
    }
    windows = list
}

/// Executable name of a live process: owner names can be localized, executable names are not.
func executableName(_ pid: pid_t) -> String {
    var buffer = [CChar](repeating: 0, count: 4096)
    guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return "" }
    return (String(cString: buffer) as NSString).lastPathComponent
}

/// Permission prompts have an empty window title; their sentence is only readable through Accessibility.
func accessibilityText(_ pid: pid_t) -> String {
    func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var out: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &out) == .success ? out : nil
    }
    var texts: [String] = []
    func walk(_ element: AXUIElement, _ depth: Int) {
        if depth > 8 || texts.count >= 3 { return }
        if value(element, kAXRoleAttribute) as? String == kAXStaticTextRole,
           let text = value(element, kAXValueAttribute) as? String,
           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            texts.append(text.replacingOccurrences(of: "\n", with: " "))
        }
        for child in (value(element, kAXChildrenAttribute) as? [AXUIElement]) ?? [] { walk(child, depth + 1) }
    }
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 1.0)
    for window in (value(app, kAXWindowsAttribute) as? [AXUIElement]) ?? [] { walk(window, 0) }
    return texts.joined(separator: " ")
}

var found: [String] = []
for window in windows {
    let owner = window[kCGWindowOwnerName as String] as? String ?? ""
    let pid = pid_t((window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value ?? 0)
    let isDialogOwner = dialogOwners.contains(owner)
        || (fixturePath == nil && dialogOwners.contains(executableName(pid)))
    guard isDialogOwner else { continue }
    // Skip invisible and status-sized helper windows.
    let bounds = window[kCGWindowBounds as String] as? [String: Any]
    let width = (bounds?["Width"] as? NSNumber)?.doubleValue ?? 0
    let height = (bounds?["Height"] as? NSNumber)?.doubleValue ?? 0
    let alpha = (window[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1
    guard alpha > 0.01, width >= 100, height >= 50 else { continue }

    var title = window[kCGWindowName as String] as? String ?? ""
    if title.isEmpty && fixturePath == nil { title = accessibilityText(pid) }
    if title.isEmpty { title = "(title unavailable)" }
    let line = "owner=\(owner) pid=\(pid) title=\(title)"
    if !found.contains(line) { found.append(line) }
}

for line in found { print(line) }
exit(found.isEmpty ? 0 : 3)
