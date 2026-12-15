import Foundation

/// Parsed target destination from an `oribar://` URL.
public enum URLRoute: Codable, Hashable, Sendable {
    case openExtension(extensionID: String, query: String)
    case clipboard(query: String?)
    case translate(query: String?)
    case notes(query: String?)
    /// `oribar://vault?action=new&query=...` — open Local Encrypted Vault (optionally in Quick Save mode).
    case vault(action: String?, query: String?)
    case aiChat(query: String?)
    case screenshot
    case screenshotTranslate
    case ocr
    case windowPreset(presetID: String)
    case settings(tab: String?)
    case search(query: String)
    /// `oribar://record?format=mp4|gif` — start/stop a screen recording. `format == nil` uses the user's default.
    case screenRecord(format: String?)
    /// `oribar://shelf` — toggle the Drag Shelf.
    case toggleDragShelf
}

/// Parses and dispatches `oribar://` deep links of the form `oribar://open?extensionID=...&query=...`
/// contract as well as direct subcommands.
public final class URLSchemeRouter: @unchecked Sendable {
    public static let scheme = "oribar"
    public static let acceptedSchemes: Set<String> = ["oribar"]

    public typealias RouteHandler = @Sendable (URLRoute) -> Void

    private let lock = NSLock()
    private var handlers: [RouteHandler] = []

    public init() {}

    public func addHandler(_ handler: @escaping RouteHandler) {
        lock.lock()
        handlers.append(handler)
        lock.unlock()
    }

    @discardableResult
    public func handle(_ url: URL) -> Bool {
        guard let route = Self.parse(url) else { return false }
        lock.lock()
        let activeHandlers = handlers
        lock.unlock()
        for handler in activeHandlers {
            handler(route)
        }
        return true
    }

    /// Parses an `oribar://` URL into a strongly-typed `URLRoute`.
    public static func parse(_ url: URL) -> URLRoute? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(),
              Self.acceptedSchemes.contains(scheme) else {
            return nil
        }

        let host = (components.host ?? "").lowercased()
        let queryItems = components.queryItems ?? []
        func param(_ name: String) -> String? {
            queryItems.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame })?.value
        }

        switch host {
        case "open":
            guard let extRaw = param("extensionID") ?? param("extensionId") ?? param("id"),
                  !extRaw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return nil
            }
            let ext = extRaw.uppercased()
            let query = param("query") ?? param("q") ?? ""
            return .openExtension(extensionID: ext, query: query)

        case "clipboard":
            return .clipboard(query: param("query") ?? param("q"))

        case "translate":
            return .translate(query: param("query") ?? param("q"))

        case "notes":
            return .notes(query: param("query") ?? param("q"))

        case "vault", "passwords", "pw":
            return .vault(action: param("action"), query: param("query") ?? param("q"))

        case "ai", "gpt":
            return .aiChat(query: param("query") ?? param("q"))

        case "screenshot":
            return .screenshot

        case "screenshot-translate", "screenshottranslate":
            return .screenshotTranslate

        case "ocr":
            return .ocr

        case "window":
            if let preset = param("preset") ?? param("action") ?? param("query"), !preset.isEmpty {
                return .windowPreset(presetID: preset)
            }
            return .openExtension(extensionID: "WINDOW", query: "")

        case "settings", "preferences":
            return .settings(tab: param("tab"))

        case "search":
            return .search(query: param("q") ?? param("query") ?? "")

        case "record", "screen-record", "screenrecord":
            let format = param("format")?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return .screenRecord(format: (format?.isEmpty ?? true) ? nil : format)

        case "shelf", "drag-shelf", "dragshelf":
            return .toggleDragShelf

        default:
            return nil
        }
    }

    /// Builds a valid `oribar://` URL for the given `URLRoute`.
    public static func buildURL(for route: URLRoute) -> URL? {
        var components = URLComponents()
        components.scheme = scheme

        switch route {
        case .openExtension(let extensionID, let query):
            components.host = "open"
            components.queryItems = [
                URLQueryItem(name: "extensionID", value: extensionID),
                URLQueryItem(name: "query", value: query)
            ]
        case .clipboard(let query):
            components.host = "clipboard"
            if let query { components.queryItems = [URLQueryItem(name: "query", value: query)] }
        case .translate(let query):
            components.host = "translate"
            if let query { components.queryItems = [URLQueryItem(name: "query", value: query)] }
        case .notes(let query):
            components.host = "notes"
            if let query { components.queryItems = [URLQueryItem(name: "query", value: query)] }
        case .vault(let action, let query):
            components.host = "vault"
            var items: [URLQueryItem] = []
            if let action, !action.isEmpty { items.append(URLQueryItem(name: "action", value: action)) }
            if let query, !query.isEmpty { items.append(URLQueryItem(name: "query", value: query)) }
            if !items.isEmpty { components.queryItems = items }
        case .aiChat(let query):
            components.host = "ai"
            if let query { components.queryItems = [URLQueryItem(name: "query", value: query)] }
        case .screenshot:
            components.host = "screenshot"
        case .screenshotTranslate:
            components.host = "screenshot-translate"
        case .ocr:
            components.host = "ocr"
        case .windowPreset(let presetID):
            components.host = "window"
            components.queryItems = [URLQueryItem(name: "preset", value: presetID)]
        case .settings(let tab):
            components.host = "settings"
            if let tab { components.queryItems = [URLQueryItem(name: "tab", value: tab)] }
        case .search(let query):
            components.host = "search"
            components.queryItems = [URLQueryItem(name: "q", value: query)]
        case .screenRecord(let format):
            components.host = "record"
            if let format { components.queryItems = [URLQueryItem(name: "format", value: format)] }
        case .toggleDragShelf:
            components.host = "shelf"
        }

        return components.url
    }
}
