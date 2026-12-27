// AI Space for macOS: a native window around the AI Space web app.
// Opening it starts the local server when it is not running yet.
// Build with macos/build.sh.

import Cocoa
import WebKit

// MARK: - Config

struct DesktopConfig: Decodable {
  /// AI Space source checkout the start command runs in. Not set when the app starts an installed `aispace`.
  var repo: String?
  /// Folder with the `node` that can load the server's native modules.
  var nodeBin: String?
  /// Answers when the server is up.
  var serverUrl: String
  /// Where the UI is served, best first (vite dev server, then the server itself).
  var uiUrls: [String]
  /// Shell command that starts the server, run in `repo` (or the home folder).
  var startCommand: String
  var logFile: String
  /// Extra environment for the server (tests use it to isolate data).
  var env: [String: String]?
  var startTimeoutSeconds: Double?
  /// Start through an interactive login shell so the server sees the same PATH as a Terminal tab.
  var loginShell: Bool?
}

enum ConfigError: LocalizedError {
  case missing, unreadable(String)
  var errorDescription: String? {
    switch self {
    case .missing: return "config.json is missing from the app. Rebuild it with macos/build.sh."
    case .unreadable(let why): return "config.json could not be read: \(why)"
    }
  }
}

func loadConfig() throws -> DesktopConfig {
  let path = ProcessInfo.processInfo.environment["AI_SPACE_DESKTOP_CONFIG"]
    ?? Bundle.main.url(forResource: "config", withExtension: "json")?.path
  guard let path, let data = FileManager.default.contents(atPath: path) else { throw ConfigError.missing }
  do { return try JSONDecoder().decode(DesktopConfig.self, from: data) } catch { throw ConfigError.unreadable(error.localizedDescription) }
}

func expandHome(_ path: String) -> String { (path as NSString).expandingTildeInPath }

func shellQuote(_ value: String) -> String { "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'" }

func htmlEscape(_ value: String) -> String {
  value.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
}

// MARK: - Test hooks

/// AI_SPACE_DESKTOP_TEST=1 answers dialogs by itself and records external links instead of opening them.
/// AI_SPACE_DESKTOP_REPORT=<file.json> writes what happened (plus <file>.png) and quits.
struct TestHooks {
  let auto = ProcessInfo.processInfo.environment["AI_SPACE_DESKTOP_TEST"] == "1"
  let reportPath = ProcessInfo.processInfo.environment["AI_SPACE_DESKTOP_REPORT"]
  var dialogs: [[String: String]] = []
  var external: [String] = []
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
  var window: NSWindow!
  var webView: WKWebView!
  var config: DesktopConfig?
  var uiURL: URL?
  var startedServer = false
  var hooks = TestHooks()
  var reported = false
  var connecting = false
  let probe: URLSession = {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForRequest = 2
    configuration.timeoutIntervalForResource = 2
    return URLSession(configuration: configuration)
  }()

  func applicationDidFinishLaunching(_ notification: Notification) {
    buildMenu()
    buildWindow()
    if hooks.reportPath != nil { NSApp.setActivationPolicy(.accessory) } else { NSApp.activate(ignoringOtherApps: true) }
    do { config = try loadConfig() } catch { showError(error.localizedDescription); return }
    connect()
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    if !flag { window.makeKeyAndOrderFront(nil) }
    return true
  }

  // MARK: Window and menus

  func buildWindow() {
    let configuration = WKWebViewConfiguration()
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    configuration.applicationNameForUserAgent = "AISpaceDesktop/\(version)"
    configuration.preferences.setValue(true, forKey: "developerExtrasEnabled")
    webView = WKWebView(frame: .zero, configuration: configuration)
    webView.navigationDelegate = self
    webView.uiDelegate = self
    webView.allowsMagnification = true
    webView.allowsBackForwardNavigationGestures = false
    webView.setValue(false, forKey: "drawsBackground")
    if #available(macOS 13.3, *) { webView.isInspectable = true }
    let zoom = UserDefaults.standard.double(forKey: "pageZoom")
    if zoom > 0 { webView.pageZoom = zoom }

    window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 1440, height: 900),
      styleMask: [.titled, .closable, .miniaturizable, .resizable],
      backing: .buffered, defer: false)
    window.title = "AI Space"
    window.minSize = NSSize(width: 900, height: 600)
    window.backgroundColor = NSColor(srgbRed: 0.043, green: 0.055, blue: 0.078, alpha: 1)
    window.appearance = NSAppearance(named: .darkAqua)
    window.contentView = webView
    window.isReleasedWhenClosed = false
    window.center()
    window.setFrameAutosaveName("AISpaceMainWindow")
    if hooks.reportPath != nil { window.orderFront(nil) } else { window.makeKeyAndOrderFront(nil) }
  }

  func buildMenu() {
    let main = NSMenu()
    func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenu {
      let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
      let menu = NSMenu(title: title)
      items.forEach(menu.addItem)
      holder.submenu = menu
      main.addItem(holder)
      return menu
    }
    func item(_ title: String, _ action: Selector?, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
      let entry = NSMenuItem(title: title, action: action, keyEquivalent: key)
      entry.keyEquivalentModifierMask = modifiers
      return entry
    }
    _ = submenu("AI Space", [
      item("About AI Space", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
      .separator(),
      item("Hide AI Space", #selector(NSApplication.hide(_:)), "h"),
      item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
      item("Show All", #selector(NSApplication.unhideAllApplications(_:))),
      .separator(),
      item("Quit AI Space", #selector(NSApplication.terminate(_:)), "q"),
    ])
    _ = submenu("Edit", [
      item("Undo", Selector(("undo:")), "z"),
      item("Redo", Selector(("redo:")), "z", [.command, .shift]),
      .separator(),
      item("Cut", #selector(NSText.cut(_:)), "x"),
      item("Copy", #selector(NSText.copy(_:)), "c"),
      item("Paste", #selector(NSText.paste(_:)), "v"),
      item("Paste and Match Style", #selector(NSTextView.pasteAsPlainText(_:)), "v", [.command, .option, .shift]),
      item("Select All", #selector(NSText.selectAll(_:)), "a"),
    ])
    _ = submenu("View", [
      item("Reload", #selector(reload), "r"),
      .separator(),
      item("Actual Size", #selector(zoomReset), "0"),
      item("Zoom In", #selector(zoomIn), "="),
      item("Zoom In", #selector(zoomIn), "+"),
      item("Zoom Out", #selector(zoomOut), "-"),
      .separator(),
      item("Open in Browser", #selector(openInBrowser), "o", [.command, .shift]),
      item("Show Server Log", #selector(showLog)),
      .separator(),
      item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]),
    ])
    let windowMenu = submenu("Window", [
      item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
      item("Zoom", #selector(NSWindow.performZoom(_:))),
      item("Close", #selector(NSWindow.performClose(_:)), "w"),
      .separator(),
      item("Bring All to Front", #selector(NSApplication.arrangeInFront(_:))),
    ])
    NSApp.mainMenu = main
    NSApp.windowsMenu = windowMenu
  }

  @objc func reload() {
    if uiURL == nil || webView.url?.scheme != "http" { connect() } else { webView.reload() }
  }
  @objc func zoomReset() { setZoom(1) }
  @objc func zoomIn() { setZoom(min(webView.pageZoom + 0.1, 3)) }
  @objc func zoomOut() { setZoom(max(webView.pageZoom - 0.1, 0.5)) }
  func setZoom(_ value: Double) {
    webView.pageZoom = value
    UserDefaults.standard.set(value, forKey: "pageZoom")
  }
  @objc func openInBrowser() {
    if let url = webView.url, url.scheme == "http" { NSWorkspace.shared.open(url) } else if let uiURL { NSWorkspace.shared.open(uiURL) }
  }
  @objc func showLog() {
    guard let config else { return }
    let path = expandHome(config.logFile)
    if FileManager.default.fileExists(atPath: path) { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
  }

  // MARK: Start-up

  func reachable(_ address: String) async -> Bool {
    guard let url = URL(string: address) else { return false }
    var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 2)
    request.httpMethod = "GET"
    guard let (_, response) = try? await probe.data(for: request), let http = response as? HTTPURLResponse else { return false }
    return http.statusCode < 500
  }

  func pause(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }

  func connect() {
    guard let config, !connecting else { return }
    connecting = true
    Task { @MainActor in
      defer { connecting = false }
      showLoading("Connecting to AI Space…")
      var started = false
      if !(await reachable(config.serverUrl)) {
        showLoading("Starting the AI Space server…")
        do { try startServer(config) } catch {
          showError("Could not start the server: \(error.localizedDescription)")
          return
        }
        started = true
        startedServer = true
        let deadline = Date().addingTimeInterval(config.startTimeoutSeconds ?? 120)
        while !(await reachable(config.serverUrl)) {
          if Date() > deadline {
            showError("The server did not start within \(Int(config.startTimeoutSeconds ?? 120)) seconds.")
            return
          }
          await pause(0.5)
        }
      }
      showLoading("Opening AI Space…")
      guard let address = await pickUI(config, waitForFirst: started ? 30 : 0), let url = URL(string: address) else {
        showError("The server is up, but the AI Space page did not answer at \(config.uiUrls.joined(separator: " or ")).")
        return
      }
      uiURL = url
      webView.load(URLRequest(url: url))
    }
  }

  /// The first UI URL wins; after `waitForFirst` seconds any other one that answers is used.
  func pickUI(_ config: DesktopConfig, waitForFirst: Double) async -> String? {
    guard let first = config.uiUrls.first else { return nil }
    let deadline = Date().addingTimeInterval(waitForFirst)
    while true {
      if await reachable(first) { return first }
      if Date() >= deadline {
        for other in config.uiUrls.dropFirst() where await reachable(other) { return other }
        return nil
      }
      await pause(0.5)
    }
  }

  func startServer(_ config: DesktopConfig) throws {
    let log = expandHome(config.logFile)
    try FileManager.default.createDirectory(
      at: URL(fileURLWithPath: log).deletingLastPathComponent(), withIntermediateDirectories: true)
    var script = ""
    if let nodeBin = config.nodeBin, !nodeBin.isEmpty { script += "export PATH=\(shellQuote(nodeBin)):\"$PATH\"; " }
    script += "cd \(shellQuote(expandHome(config.repo ?? "~"))) || exit 1; "
    script += "echo \"[$(date)] AI Space app started the server: \"\(shellQuote(config.startCommand)) >> \(shellQuote(log)); "
    // Detached and disowned: quitting the app leaves the server and its sessions running.
    script += "nohup /bin/zsh -c \(shellQuote(config.startCommand)) >> \(shellQuote(log)) 2>&1 < /dev/null &!"

    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/zsh")
    process.arguments = (config.loginShell ?? true) ? ["-l", "-i", "-c", script] : ["-c", script]
    var environment = ProcessInfo.processInfo.environment
    for (key, value) in config.env ?? [:] { environment[key] = value }
    process.environment = environment
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
  }

  // MARK: Local pages

  func page(_ body: String) -> String {
    """
    <!doctype html><html><head><meta charset="utf-8"><style>
    html,body{margin:0;height:100%;background:#0b0e14;color:#e6e8ee;font:14px -apple-system,system-ui,sans-serif}
    main{height:100%;display:flex;flex-direction:column;align-items:center;justify-content:center;gap:14px;padding:24px;box-sizing:border-box;text-align:center}
    .hex{font-size:56px;color:#818cf8;line-height:1} .muted{color:#8b93a7;font-size:12px}
    .spin{width:22px;height:22px;border:2px solid #2a3142;border-top-color:#818cf8;border-radius:50%;animation:s 0.9s linear infinite}
    @keyframes s{to{transform:rotate(360deg)}}
    pre{max-width:900px;max-height:40vh;overflow:auto;text-align:left;background:#121722;border:1px solid #2a3142;border-radius:8px;padding:10px;font-size:11px;color:#c3c8d4;white-space:pre-wrap}
    a.button{color:#fff;background:#4f46e5;border-radius:6px;padding:7px 14px;text-decoration:none;margin:0 4px} a.plain{color:#a5b4fc}
    </style></head><body><main>\(body)</main></body></html>
    """
  }

  func showLoading(_ message: String) {
    webView.loadHTMLString(page("<div class=\"hex\">⬡</div><div class=\"spin\"></div><div id=\"status\">\(htmlEscape(message))</div>"), baseURL: nil)
  }

  func logTail() -> String {
    guard let config, let text = try? String(contentsOfFile: expandHome(config.logFile), encoding: .utf8) else { return "" }
    return text.split(separator: "\n", omittingEmptySubsequences: false).suffix(25).joined(separator: "\n")
  }

  func showError(_ message: String) {
    let tail = logTail()
    let logPath = config.map { expandHome($0.logFile) } ?? ""
    var body = "<div class=\"hex\">⬡</div><div><b>AI Space is not available</b></div><div>\(htmlEscape(message))</div>"
    if !tail.isEmpty { body += "<div class=\"muted\">Last lines of \(htmlEscape(logPath))</div><pre>\(htmlEscape(tail))</pre>" }
    body += "<div><a class=\"button\" href=\"aispace://retry\">Try again</a>"
    if !logPath.isEmpty { body += "<a class=\"plain\" href=\"aispace://log\">Open the log</a>" }
    body += "</div>"
    webView.loadHTMLString(page(body), baseURL: nil)
    if hooks.reportPath != nil { writeReport(["error": message, "startedServer": startedServer]) }
  }

  // MARK: Navigation

  func isAppURL(_ url: URL) -> Bool {
    guard let config, let host = url.host, ["http", "ws"].contains(url.scheme ?? "") else { return false }
    let known = ([config.serverUrl] + config.uiUrls).compactMap(URL.init(string:))
    let loopback = ["localhost", "127.0.0.1", "::1", "[::1]"]
    return known.contains { $0.port == url.port && ($0.host == host || (loopback.contains($0.host ?? "") && loopback.contains(host))) }
  }

  func openExternally(_ url: URL) {
    if hooks.auto { hooks.external.append(url.absoluteString) } else { NSWorkspace.shared.open(url) }
  }

  func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
    guard let url = action.request.url else { return decisionHandler(.cancel) }
    if url.scheme == "aispace" {
      if url.host == "retry" { connect() } else if url.host == "log" { showLog() }
      return decisionHandler(.cancel)
    }
    if action.shouldPerformDownload { return decisionHandler(.download) }
    if url.scheme == "about" || url.scheme == "data" || url.scheme == "blob" || isAppURL(url) { return decisionHandler(.allow) }
    if action.targetFrame?.isMainFrame == false { return decisionHandler(.allow) }
    if ["http", "https", "mailto", "vscode", "file"].contains(url.scheme ?? "") { openExternally(url) }
    decisionHandler(.cancel)
  }

  func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
    decisionHandler(response.canShowMIMEType ? .allow : .download)
  }

  func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) { download.delegate = self }
  func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) { download.delegate = self }

  func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
    let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
    var target = folder.appendingPathComponent(suggestedFilename)
    var count = 1
    let base = (suggestedFilename as NSString).deletingPathExtension
    let ext = (suggestedFilename as NSString).pathExtension
    while FileManager.default.fileExists(atPath: target.path) {
      count += 1
      target = folder.appendingPathComponent(ext.isEmpty ? "\(base) \(count)" : "\(base) \(count).\(ext)")
    }
    completionHandler(target)
  }

  func downloadDidFinish(_ download: WKDownload) {}

  /// target="_blank" and window.open go to the default browser.
  func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
    if let url = action.request.url, url.scheme != "about" { openExternally(url) }
    return nil
  }

  func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
    let code = (error as NSError).code
    if code == NSURLErrorCancelled || code == 102 { return } // 102: frame load interrupted (download or cancelled policy)
    if uiURL != nil { showError("Could not open AI Space: \(error.localizedDescription)") }
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    guard hooks.reportPath != nil, !reported, let url = webView.url, url.scheme == "http" else { return }
    reported = true
    Task { @MainActor in await runReport() }
  }

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { webView.reload() }

  // MARK: Dialogs

  func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
    if hooks.auto { hooks.dialogs.append(["kind": "alert", "message": message]); return completionHandler() }
    let alert = NSAlert()
    alert.messageText = message
    alert.addButton(withTitle: "OK")
    alert.beginSheetModal(for: window) { _ in completionHandler() }
  }

  func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
    if hooks.auto { hooks.dialogs.append(["kind": "confirm", "message": message]); return completionHandler(true) }
    let alert = NSAlert()
    alert.messageText = message
    alert.addButton(withTitle: "OK")
    alert.addButton(withTitle: "Cancel")
    alert.beginSheetModal(for: window) { completionHandler($0 == .alertFirstButtonReturn) }
  }

  func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
    if hooks.auto {
      hooks.dialogs.append(["kind": "prompt", "message": prompt])
      return completionHandler((defaultText ?? "") + " (auto)")
    }
    let alert = NSAlert()
    alert.messageText = prompt
    let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
    field.stringValue = defaultText ?? ""
    alert.accessoryView = field
    alert.addButton(withTitle: "OK")
    alert.addButton(withTitle: "Cancel")
    alert.window.initialFirstResponder = field
    alert.beginSheetModal(for: window) { completionHandler($0 == .alertFirstButtonReturn ? field.stringValue : nil) }
  }

  func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
    let panel = NSOpenPanel()
    panel.allowsMultipleSelection = parameters.allowsMultipleSelection
    panel.canChooseDirectories = parameters.allowsDirectories
    panel.canChooseFiles = true
    panel.beginSheetModal(for: window) { completionHandler($0 == .OK ? panel.urls : nil) }
  }

  // MARK: Test report

  func evaluate(_ script: String) async -> Any? {
    await withCheckedContinuation { continuation in
      webView.evaluateJavaScript(script) { value, error in continuation.resume(returning: error == nil ? value : nil) }
    }
  }

  func runReport() async {
    let deadline = Date().addingTimeInterval(45)
    while Date() < deadline {
      if (await evaluate("!!document.querySelector('button[aria-label=\"Releases\"]')")) as? Bool == true { break }
      await pause(0.5)
    }
    await pause(1.5)
    var report: [String: Any] = ["startedServer": startedServer, "uiUrl": uiURL?.absoluteString ?? ""]
    report["title"] = await evaluate("document.title") ?? ""
    report["toolbar"] = await evaluate("!!document.querySelector('button[aria-label=\"Releases\"]')") ?? false
    report["text"] = await evaluate("document.body.innerText.slice(0, 600)") ?? ""
    report["userAgent"] = await evaluate("navigator.userAgent") ?? ""
    if hooks.auto {
      report["prompt"] = await evaluate("window.prompt('Name for the copied project', 'Copy')") ?? NSNull()
      report["confirm"] = await evaluate("window.confirm('Discard unsaved document edits?')") ?? NSNull()
      _ = await evaluate("window.alert('Hello'); true")
      _ = await evaluate("window.open('https://example.com/open', '_blank'); true")
      _ = await evaluate("location.assign('https://example.com/nav'); true")
      await pause(1)
      report["urlAfterExternal"] = webView.url?.absoluteString ?? ""
      report["dialogs"] = hooks.dialogs
      report["external"] = hooks.external
    }
    if let path = hooks.reportPath {
      let image: NSImage? = await withCheckedContinuation { continuation in
        webView.takeSnapshot(with: nil) { image, _ in continuation.resume(returning: image) }
      }
      if let tiff = image?.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) {
        try? png.write(to: URL(fileURLWithPath: path + ".png"))
      }
    }
    writeReport(report)
  }

  func writeReport(_ report: [String: Any]) {
    guard let path = hooks.reportPath else { return }
    reported = true
    var full = report
    full["pid"] = ProcessInfo.processInfo.processIdentifier
    if let data = try? JSONSerialization.data(withJSONObject: full, options: [.prettyPrinted, .sortedKeys]) {
      try? data.write(to: URL(fileURLWithPath: path))
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { NSApp.terminate(nil) }
  }
}

// MARK: - Icon

/// `AISpace --render-icon out.png` draws the 1024px app icon (used by build.sh).
func renderIcon(to path: String) -> Bool {
  let size = 1024.0
  guard let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8, samplesPerPixel: 4,
    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
    let context = NSGraphicsContext(bitmapImageRep: rep) else { return false }
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = context
  let tile = NSRect(x: 100, y: 100, width: 824, height: 824)
  let shape = NSBezierPath(roundedRect: tile, xRadius: 185, yRadius: 185)
  NSGradient(colors: [
    NSColor(srgbRed: 0.31, green: 0.27, blue: 0.90, alpha: 1),
    NSColor(srgbRed: 0.07, green: 0.08, blue: 0.16, alpha: 1),
  ])!.draw(in: shape, angle: -90)
  let center = NSPoint(x: size / 2, y: size / 2)
  let radius = 270.0
  let corners = (0..<6).map { index -> NSPoint in
    let angle = Double(index) * .pi / 3 + .pi / 2
    return NSPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
  }
  let hexagon = NSBezierPath()
  hexagon.move(to: corners[0])
  corners.dropFirst().forEach(hexagon.line(to:))
  hexagon.close()
  hexagon.lineWidth = 34
  hexagon.lineJoinStyle = .round
  NSColor(srgbRed: 0.65, green: 0.71, blue: 0.99, alpha: 1).setStroke()
  hexagon.stroke()
  let links = NSBezierPath()
  for index in stride(from: 0, to: 6, by: 2) { links.move(to: center); links.line(to: corners[index]) }
  links.lineWidth = 22
  links.lineCapStyle = .round
  NSColor(srgbRed: 0.65, green: 0.71, blue: 0.99, alpha: 0.7).setStroke()
  links.stroke()
  for (index, point) in corners.enumerated() {
    let dot = index % 2 == 0 ? 62.0 : 40.0
    NSColor.white.setFill()
    NSBezierPath(ovalIn: NSRect(x: point.x - dot, y: point.y - dot, width: dot * 2, height: dot * 2)).fill()
  }
  NSColor(srgbRed: 0.98, green: 0.62, blue: 0.24, alpha: 1).setFill()
  NSBezierPath(ovalIn: NSRect(x: center.x - 74, y: center.y - 74, width: 148, height: 148)).fill()
  NSGraphicsContext.restoreGraphicsState()
  guard let png = rep.representation(using: .png, properties: [:]) else { return false }
  return (try? png.write(to: URL(fileURLWithPath: path))) != nil
}

// MARK: - Main

let arguments = CommandLine.arguments
if arguments.count >= 3 && arguments[1] == "--render-icon" {
  exit(renderIcon(to: arguments[2]) ? 0 : 1)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
