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
}

enum UsageAPI {
    static func readToken() -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        p.arguments = ["find-generic-password", "-s", "Claude Code-credentials", "-w"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = Pipe()
        do { try p.run() } catch { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let oauth = json["claudeAiOauth"] as? [String: Any],
              let token = oauth["accessToken"] as? String else { return nil }
        return token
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

    /// Calls back with nil if Claude isn't running or the limits can't be fetched.
    static func fetch(completion: @escaping (Usage?) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            guard ClaudeProcess.isRunning(), let token = readToken() else { completion(nil); return }
            var req = URLRequest(url: URL(string: "https://api.anthropic.com/api/oauth/usage")!)
            req.timeoutInterval = 15
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            req.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
            req.setValue("ClaudeStrip/1.0", forHTTPHeaderField: "User-Agent")
            URLSession.shared.dataTask(with: req) { data, resp, _ in
                guard (resp as? HTTPURLResponse)?.statusCode == 200, let data,
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let s = parseLimit(json["five_hour"]), let w = parseLimit(json["seven_day"]) else {
                    completion(nil); return
                }
                completion(Usage(session: s, week: w))
            }.resume()
        }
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

        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.refresh() }
        timer?.tolerance = 5
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(self, selector: #selector(refresh), name: NSWorkspace.didWakeNotification, object: nil)
        nc.addObserver(self, selector: #selector(refresh), name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        nc.addObserver(self, selector: #selector(refresh), name: NSWorkspace.didTerminateApplicationNotification, object: nil)
    }

    /// Registers the app as a login item, once it lives outside a mounted disk image.
    private func enableLaunchAtLogin() {
        guard !Bundle.main.bundlePath.hasPrefix("/Volumes/") else { return }
        let service = SMAppService.mainApp
        if service.status != .enabled { try? service.register() }
    }

    @objc func refresh() {
        UsageAPI.fetch { [weak self] u in
            DispatchQueue.main.async { self?.apply(u) }
        }
    }

    private func apply(_ u: Usage?) {
        if let u {
            usage = u
            lastSuccess = Date()
        } else if !ClaudeProcess.isRunning() || Date().timeIntervalSince(lastSuccess) > 5 * 60 {
            // Claude closed, or limits unavailable for a while: hide the button.
            usage = nil
        }
        // (A single failed request keeps the last values for a few minutes.)

        if let usage {
            trayButton.image = compactImage(usage)
            updateDetailLabels()
        }
        let shouldShow = usage != nil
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
        refresh()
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
