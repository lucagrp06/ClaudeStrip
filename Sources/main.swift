// ClaudeStrip – shows your Claude session and weekly limit as a tiny button
// in the Touch Bar Control Strip (next to volume, brightness, screenshot …).
//
// Data source: https://api.anthropic.com/api/oauth/usage, authenticated with the
// login Claude Code already keeps in the macOS keychain. Nothing is stored or sent elsewhere.

import AppKit
import Darwin
import ServiceManagement

// MARK: - Private Touch Bar API (DFRFoundation)

private let dfr = dlopen("/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation", RTLD_NOW)

private func dfrSetControlStripPresence(_ id: String, _ visible: Bool) {
    typealias Fn = @convention(c) (CFString, Bool) -> Void
    guard let sym = dlsym(dfr, "DFRElementSetControlStripPresenceForIdentifier") else { return }
    unsafeBitCast(sym, to: Fn.self)(id as CFString, visible)
}

private func dfrShowCloseBox(_ show: Bool) {
    typealias Fn = @convention(c) (Bool) -> Void
    guard let sym = dlsym(dfr, "DFRSystemModalShowsCloseBoxWhenFrontMost") else { return }
    unsafeBitCast(sym, to: Fn.self)(show)
}

extension NSTouchBarItem {
    static func addSystemTray(_ item: NSTouchBarItem) {
        let sel = NSSelectorFromString("addSystemTrayItem:")
        if NSTouchBarItem.responds(to: sel) { NSTouchBarItem.perform(sel, with: item) }
    }
}

extension NSTouchBar {
    func presentSystemModal(trayID: String) {
        let cls: AnyObject = NSTouchBar.self
        for name in ["presentSystemModalTouchBar:systemTrayItemIdentifier:",
                     "presentSystemModalFunctionBar:systemTrayItemIdentifier:"] {
            let sel = NSSelectorFromString(name)
            if cls.responds(to: sel) { _ = cls.perform(sel, with: self, with: trayID); return }
        }
    }
    func dismissSystemModal() {
        let cls: AnyObject = NSTouchBar.self
        for name in ["dismissSystemModalTouchBar:", "dismissSystemModalFunctionBar:"] {
            let sel = NSSelectorFromString(name)
            if cls.responds(to: sel) { _ = cls.perform(sel, with: self); return }
        }
    }
}

// MARK: - Language (follows the system language)

enum L {
    static var isGerman: Bool { (Locale.preferredLanguages.first ?? "en").hasPrefix("de") }
    static var session: String { isGerman ? "Session" : "Session" }
    static var week: String { isGerman ? "Woche" : "Week" }
    static var sessionShort: String { "S" }
    static var weekShort: String { "W" }
    static var resetIn: String { isGerman ? "Reset in" : "Resets in" }
    static var dayUnit: String { isGerman ? "T" : "d" }
    static var locale: Locale { Locale(identifier: isGerman ? "de_DE" : "en_US") }
}

// MARK: - Is Claude running?

enum ClaudeProcess {
    /// True if the Claude desktop app or the Claude Code CLI is running.
    static func isRunning() -> Bool {
        if NSWorkspace.shared.runningApplications.contains(where: { $0.bundleIdentifier == "com.anthropic.claudefordesktop" }) {
            return true
        }
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return false }
        var pids = [pid_t](repeating: 0, count: Int(count) * 2)
        let n = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        var name = [CChar](repeating: 0, count: 256)
        for pid in pids.prefix(Int(max(n, 0))) where pid > 0 {
            if proc_name(pid, &name, UInt32(name.count)) > 0, String(cString: name) == "claude" { return true }
        }
        return false
    }
}

// MARK: - Data

struct Limit {
    var percent: Double
    var resetsAt: Date?
}

struct Usage {
    var session: Limit
    var week: Limit

    /// The last numbers are kept in UserDefaults so the button can show them right after a restart.
    func save(at date: Date) {
        UserDefaults.standard.set([session.percent, session.resetsAt?.timeIntervalSince1970 ?? 0,
                                   week.percent, week.resetsAt?.timeIntervalSince1970 ?? 0,
                                   date.timeIntervalSince1970], forKey: "lastUsage")
    }
    static func load() -> (Usage, Date)? {
        guard let a = UserDefaults.standard.array(forKey: "lastUsage") as? [Double], a.count == 5 else { return nil }
        func d(_ t: Double) -> Date? { t > 0 ? Date(timeIntervalSince1970: t) : nil }
        return (Usage(session: Limit(percent: a[0], resetsAt: d(a[1])), week: Limit(percent: a[2], resetsAt: d(a[3]))),
                Date(timeIntervalSince1970: a[4]))
    }
}

enum UsageAPI {
    struct Credentials {
        var token: String
        var expiresAt: Date?
        var isExpired: Bool { expiresAt.map { $0 < Date().addingTimeInterval(60) } ?? false }
    }

    /// Reads the login that Claude Code keeps in the keychain.
    static func readCredentials() -> Credentials? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        p.arguments = ["find-generic-password", "-s", "Claude Code-credentials", "-w"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let oauth = json["claudeAiOauth"] as? [String: Any],
              let token = oauth["accessToken"] as? String else { return nil }
        let exp = (oauth["expiresAt"] as? Double).map { Date(timeIntervalSince1970: $0 / 1000) }
        return Credentials(token: token, expiresAt: exp)
    }

    /// The Claude Code command line tool (standalone install or the copy inside the Claude app).
    static func claudeBinary() -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var candidates = ["\(home)/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude",
                          "\(home)/.claude/local/claude"]
        let support = "\(home)/Library/Application Support/Claude"
        if let dirs = try? FileManager.default.contentsOfDirectory(atPath: support) {
            for d in dirs where d.hasPrefix("claude-code") {
                if let subs = try? FileManager.default.contentsOfDirectory(atPath: "\(support)/\(d)") {
                    candidates += subs.map { "\(support)/\(d)/\($0)/claude.app/Contents/MacOS/claude" }
                }
            }
        }
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private static var lastRefreshAttempt = Date.distantPast

    /// Claude Code only renews its login when it is used. Its local `/usage` command renews
    /// an expired login the proper way (and writes it back to the keychain) without
    /// sending anything to the model. Runs at most every 10 minutes.
    @discardableResult
    static func refreshLogin() -> Bool {
        guard Date().timeIntervalSince(lastRefreshAttempt) > 10 * 60, let bin = claudeBinary() else { return false }
        lastRefreshAttempt = Date()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: bin)
        p.arguments = ["-p", "/usage"]
        p.currentDirectoryURL = FileManager.default.temporaryDirectory
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return false }
        let deadline = Date().addingTimeInterval(90)
        while p.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.5) }
        if p.isRunning { p.terminate(); return false }
        NSLog("ClaudeStrip: renewed Claude Code login (exit %d)", p.terminationStatus)
        return p.terminationStatus == 0
    }

    static func parseDate(_ s: Any?) -> Date? {
        guard let s = s as? String else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }

    static func parseLimit(_ obj: Any?) -> Limit? {
        guard let o = obj as? [String: Any],
              let pct = (o["utilization_precise"] as? Double) ?? (o["utilization"] as? Double) else { return nil }
        return Limit(percent: pct, resetsAt: parseDate(o["resets_at"]))
    }

    enum Result {
        case ok(Usage)
        case rateLimited(retryAfter: TimeInterval)
        case loginExpired
        case failed
    }

    static func fetch(completion: @escaping (Result) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            guard var creds = readCredentials() else { completion(.failed); return }
            if creds.isExpired {
                refreshLogin()
                guard let fresh = readCredentials(), !fresh.isExpired else { completion(.loginExpired); return }
                creds = fresh
            }
            var status = 0
            var result = request(token: creds.token, status: &status)
            if status == 401, refreshLogin(), let fresh = readCredentials(), fresh.token != creds.token {
                result = request(token: fresh.token, status: &status)
            }
            if status == 401 { result = .loginExpired }
            completion(result)
        }
    }

    private static func request(token: String, status: inout Int) -> Result {
        var req = URLRequest(url: URL(string: "https://api.anthropic.com/api/oauth/usage")!)
        req.timeoutInterval = 15
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        req.setValue("ClaudeStrip/1.2", forHTTPHeaderField: "User-Agent")
        var data: Data?, resp: URLResponse?
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: req) { d, r, _ in data = d; resp = r; done.signal() }.resume()
        done.wait()
        let http = resp as? HTTPURLResponse
        status = http?.statusCode ?? -1
        NSLog("ClaudeStrip: usage request -> HTTP %d", status)
        if status == 429 {
            let wait = (http?.value(forHTTPHeaderField: "Retry-After")).flatMap(Double.init) ?? 120
            return .rateLimited(retryAfter: wait)
        }
        guard status == 200, let data,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let s = parseLimit(json["five_hour"]), let w = parseLimit(json["seven_day"]) else { return .failed }
        return .ok(Usage(session: s, week: w))
    }
}

// MARK: - Drawing

func color(for pct: Double) -> NSColor {
    switch pct {
    case ..<70: return NSColor(calibratedRed: 0.36, green: 0.78, blue: 0.47, alpha: 1)
    case ..<90: return NSColor(calibratedRed: 1.0, green: 0.66, blue: 0.2, alpha: 1)
    default:    return NSColor(calibratedRed: 1.0, green: 0.35, blue: 0.32, alpha: 1)
    }
}

/// Two-row image for the Control Strip button: session on top, week below.
func compactImage(_ u: Usage) -> NSImage {
    let size = NSSize(width: 50, height: 26)
    return NSImage(size: size, flipped: true) { _ in
        let rows: [(String, Limit)] = [(L.sessionShort, u.session), (L.weekShort, u.week)]
        let labelFont = NSFont.systemFont(ofSize: 8, weight: .semibold)
        let numFont = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold)
        for (i, row) in rows.enumerated() {
            let y = CGFloat(i) * 13
            let pct = row.1.percent
            (row.0 as NSString).draw(at: NSPoint(x: 0, y: y + 1.5),
                                     withAttributes: [.font: labelFont, .foregroundColor: NSColor.secondaryLabelColor])
            let track = NSRect(x: 9, y: y + 5, width: 14, height: 3.5)
            NSColor.white.withAlphaComponent(0.18).setFill()
            NSBezierPath(roundedRect: track, xRadius: 1.75, yRadius: 1.75).fill()
            var fill = track
            fill.size.width = max(2, track.width * CGFloat(min(pct, 100) / 100))
            color(for: pct).setFill()
            NSBezierPath(roundedRect: fill, xRadius: 1.75, yRadius: 1.75).fill()
            let text = String(format: "%.0f", pct.rounded())
            let attrs: [NSAttributedString.Key: Any] = [.font: numFont, .foregroundColor: NSColor.white]
            let w = (text as NSString).size(withAttributes: attrs).width
            (text as NSString).draw(at: NSPoint(x: size.width - w, y: y - 0.5), withAttributes: attrs)
        }
        return true
    }
}

func resetText(_ d: Date?) -> String {
    guard let d else { return "" }
    let mins = max(0, Int(d.timeIntervalSinceNow / 60))
    let rel: String
    if mins >= 24 * 60 { rel = "\(mins / 1440)\(L.dayUnit) \(mins % 1440 / 60)h" }
    else if mins >= 60 { rel = "\(mins / 60)h \(mins % 60)m" }
    else { rel = "\(mins)m" }
    let f = DateFormatter()
    f.locale = L.locale
    f.dateFormat = Calendar.current.isDateInToday(d) ? "HH:mm" : "EE HH:mm"
    return "\(L.resetIn) \(rel) (\(f.string(from: d)))"
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSTouchBarDelegate {
    static let trayID = "io.github.claudestrip.tray"
    private let sessionID = NSTouchBarItem.Identifier("io.github.claudestrip.session")
    private let weekID = NSTouchBarItem.Identifier("io.github.claudestrip.week")

    private var trayItem: NSCustomTouchBarItem!
    private var trayButton: NSButton!
    private var detailBar: NSTouchBar!
    private let sessionLabel = NSTextField(labelWithString: "")
    private let weekLabel = NSTextField(labelWithString: "")
    private var usage: Usage?
    private var lastSuccess = Date.distantPast
    private var visible = false
    private var didAutoOpen = false
    private var timer: Timer?
    private var activity: NSObjectProtocol?
    private var fetching = false
    private var claudeRunning = false
    private var rateLimited = false
    private var nextFetch = Date.distantPast
    private static let baseInterval: TimeInterval = 60
    private static let maxInterval: TimeInterval = 300
    private var interval = baseInterval

    func applicationDidFinishLaunching(_ note: Notification) {
        enableLaunchAtLogin()

        trayButton = NSButton(title: "", target: self, action: #selector(openDetails))
        trayButton.imagePosition = .imageOnly
        trayButton.bezelColor = NSColor(white: 0.22, alpha: 1)
        trayButton.widthAnchor.constraint(equalToConstant: 64).isActive = true

        trayItem = NSCustomTouchBarItem(identifier: NSTouchBarItem.Identifier(Self.trayID))
        trayItem.view = trayButton

        detailBar = NSTouchBar()
        detailBar.delegate = self
        detailBar.defaultItemIdentifiers = [sessionID, .fixedSpaceLarge, weekID]

        dfrShowCloseBox(true)
        NSTouchBarItem.addSystemTray(trayItem)
        dfrSetControlStripPresence(Self.trayID, false)

        // Keep timers on schedule: without this, App Nap delays them for a windowless app.
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                         reason: "Live Claude usage in the Touch Bar")
        if let (u, date) = Usage.load(), Date().timeIntervalSince(date) < 30 * 60 {
            usage = u
            lastSuccess = date
            trayButton.image = compactImage(u)
        }
        tick()
        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in self?.tick() }
        timer?.tolerance = 2
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)
        nc.addObserver(self, selector: #selector(tick), name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        nc.addObserver(self, selector: #selector(tick), name: NSWorkspace.didTerminateApplicationNotification, object: nil)
    }

    /// Registers the app as a login item, once it lives outside a mounted disk image.
    private func enableLaunchAtLogin() {
        guard !Bundle.main.bundlePath.hasPrefix("/Volumes/") else { return }
        let service = SMAppService.mainApp
        if service.status != .enabled { try? service.register() }
    }

    @objc private func didWake() {
        if !rateLimited { nextFetch = .distantPast }
        tick()
    }

    /// Runs every few seconds: shows/hides the button and fetches when the next fetch is due.
    @objc func tick() {
        let running = ClaudeProcess.isRunning()
        claudeRunning = running
        updateVisibility()
        if visible { updateDetailLabels() }   // keeps the reset countdown current
        guard running, !fetching, Date() >= nextFetch else { return }
        fetching = true
        UsageAPI.fetch { [weak self] r in
            DispatchQueue.main.async { self?.apply(r) }
        }
    }

    private func apply(_ r: UsageAPI.Result) {
        fetching = false
        switch r {
        case .ok(let u):
            usage = u
            lastSuccess = Date()
            u.save(at: lastSuccess)
            rateLimited = false
            interval = max(Self.baseInterval, interval * 0.75)   // slowly back to the normal pace
            nextFetch = Date().addingTimeInterval(interval)
        case .rateLimited(let wait):
            // The server asked us to slow down: wait as long as it says and poll less often afterwards.
            rateLimited = true
            interval = min(Self.maxInterval, interval * 1.5)
            nextFetch = Date().addingTimeInterval(max(wait, interval) + 2)
        case .loginExpired:
            // Don't keep knocking with an invalid login: that gets the app blocked for an hour.
            nextFetch = Date().addingTimeInterval(10 * 60)
        case .failed:
            nextFetch = Date().addingTimeInterval(Self.baseInterval)
        }
        // Without fresh numbers for half an hour, the old ones aren't useful anymore.
        if Date().timeIntervalSince(lastSuccess) > 30 * 60 { usage = nil }
        if let usage {
            trayButton.image = compactImage(usage)
            updateDetailLabels()
        }
        updateVisibility()
    }

    private func updateVisibility() {
        let shouldShow = usage != nil && claudeRunning
        if shouldShow != visible {
            visible = shouldShow
            if !shouldShow { detailBar.dismissSystemModal() }
            dfrSetControlStripPresence(Self.trayID, shouldShow)
        }
        if shouldShow, !didAutoOpen, CommandLine.arguments.contains("--show-details") {
            didAutoOpen = true
            openDetails()
        }
    }

    private func updateDetailLabels() {
        func line(_ name: String, _ l: Limit) -> NSAttributedString {
            let s = NSMutableAttributedString(string: "\(name)  ", attributes: [
                .foregroundColor: NSColor.secondaryLabelColor, .font: NSFont.systemFont(ofSize: 13, weight: .medium)])
            s.append(NSAttributedString(string: String(format: "%.0f %%", l.percent.rounded()), attributes: [
                .foregroundColor: color(for: l.percent), .font: NSFont.monospacedDigitSystemFont(ofSize: 15, weight: .bold)]))
            s.append(NSAttributedString(string: "   " + resetText(l.resetsAt), attributes: [
                .foregroundColor: NSColor.secondaryLabelColor, .font: NSFont.systemFont(ofSize: 12)]))
            return s
        }
        guard let usage else { return }
        sessionLabel.attributedStringValue = line(L.session, usage.session)
        weekLabel.attributedStringValue = line(L.week, usage.week)
    }

    @objc private func openDetails() {
        updateDetailLabels()
        detailBar.presentSystemModal(trayID: Self.trayID)
    }

    func touchBar(_ touchBar: NSTouchBar, makeItemForIdentifier id: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        let item = NSCustomTouchBarItem(identifier: id)
        switch id {
        case sessionID: item.view = sessionLabel
        case weekID: item.view = weekLabel
        default: return nil
        }
        return item
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
