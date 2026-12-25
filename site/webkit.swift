// Opens a page in the system WebKit (Safari's engine), in a window outside the screen, and runs the
// JavaScript from standard input as soon as the page has loaded. Prints { "result": …, "problems": […] }.
//   swift webkit.swift <address> < checks.js
import AppKit
import WebKit

final class Page: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    var problems: [String] = []

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        problems.append("\(message.body)")
    }

    func finish(_ result: Any) -> Never {
        let data = try! JSONSerialization.data(withJSONObject: ["result": result, "problems": problems])
        print(String(decoding: data, as: UTF8.self))
        exit(0)
    }

    func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) {
        let checks = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
        Task { @MainActor in
            do { finish(try await view.callAsyncJavaScript(checks, contentWorld: .page) ?? NSNull()) } catch { finish("\(error)") }
        }
    }

    func webView(_ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finish(error.localizedDescription)
    }
}

let page = Page(), setup = WKWebViewConfiguration()
setup.websiteDataStore = .nonPersistent() // a first visit every time
setup.userContentController.add(page, name: "problem")
setup.userContentController.addUserScript(WKUserScript(source: """
    {
      const tell = (text) => webkit.messageHandlers.problem.postMessage(text);
      addEventListener('error', (e) => tell('error: ' + (e.message || e.target.src || e.target.href)), true);
      addEventListener('unhandledrejection', (e) => tell('rejection: ' + e.reason));
      addEventListener('securitypolicyviolation', (e) => tell('policy: ' + e.blockedURI + ' ' + e.violatedDirective));
    }
    """, injectionTime: .atDocumentStart, forMainFrameOnly: true))

NSApplication.shared.setActivationPolicy(.accessory)
let outside = NSPoint(x: -6000, y: 0)
let window = NSWindow(contentRect: NSRect(origin: outside, size: NSSize(width: 1280, height: 800)), styleMask: .borderless, backing: .buffered, defer: false)
let view = WKWebView(frame: window.contentLayoutRect, configuration: setup)
// WebKit pauses pages nobody can see. This switch, which its own tests use, keeps them running.
let occlusion = Selector(("_setWindowOcclusionDetectionEnabled:"))
if view.responds(to: occlusion) {
    typealias Setter = @convention(c) (AnyObject, Selector, Bool) -> Void
    unsafeBitCast(view.method(for: occlusion), to: Setter.self)(view, occlusion, false)
}
view.navigationDelegate = page
window.contentView = view
window.setFrameOrigin(outside)
window.orderFrontRegardless()
view.load(URLRequest(url: URL(string: CommandLine.arguments[1])!))
DispatchQueue.main.asyncAfter(deadline: .now() + 30) { page.finish("no answer after 30 s") }
NSApplication.shared.run()
