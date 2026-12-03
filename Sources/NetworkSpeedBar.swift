// Network Speed Bar — a tiny menu bar network speed monitor for macOS.
// Build with ./build.sh (needs Xcode Command Line Tools: `xcode-select --install`).

import AppKit
import Darwin
import ServiceManagement

// MARK: - Reading interface byte counters

struct NetCounters {
    var rx: UInt64
    var tx: UInt64
}

enum NetStats {
    /// Sums 64-bit byte counters for physical interfaces (Wi-Fi / Ethernet / cellular).
    /// VPN tunnels (utun*) are skipped so their traffic isn't counted twice.
    static func read() -> NetCounters {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var len = 0
        guard sysctl(&mib, UInt32(mib.count), nil, &len, nil, 0) == 0, len > 0 else {
            return NetCounters(rx: 0, tx: 0)
        }
        len += 512 // headroom in case interfaces appear between the two calls
        var buffer = [UInt8](repeating: 0, count: len)
        let ok = buffer.withUnsafeMutableBytes { raw in
            sysctl(&mib, UInt32(mib.count), raw.baseAddress, &len, nil, 0) == 0
        }
        guard ok else { return NetCounters(rx: 0, tx: 0) }

        var rx: UInt64 = 0
        var tx: UInt64 = 0
        buffer.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var offset = 0
            while offset + MemoryLayout<if_msghdr>.size <= len {
                let ptr = base + offset
                let hdr = ptr.loadUnaligned(as: if_msghdr.self)
                if hdr.ifm_msglen == 0 { break }
                if Int32(hdr.ifm_type) == RTM_IFINFO2,
                   offset + MemoryLayout<if_msghdr2>.size <= len {
                    let h2 = ptr.loadUnaligned(as: if_msghdr2.self)
                    if isCounted(interfaceName(h2.ifm_index)) {
                        rx &+= h2.ifm_data.ifi_ibytes
                        tx &+= h2.ifm_data.ifi_obytes
                    }
                }
                offset += Int(hdr.ifm_msglen)
            }
        }
        return NetCounters(rx: rx, tx: tx)
    }

    private static func interfaceName(_ index: UInt16) -> String {
        var buf = [CChar](repeating: 0, count: Int(IF_NAMESIZE) + 1)
        guard if_indextoname(UInt32(index), &buf) != nil else { return "" }
        return String(cString: buf)
    }

    private static func isCounted(_ name: String) -> Bool {
        name.hasPrefix("en") || name.hasPrefix("pdp_ip")
    }
}

// MARK: - Settings

enum DisplayMode: String, CaseIterable {
    case both, downloadOnly, uploadOnly, singleLine
    var title: String {
        switch self {
        case .both: return "Upload & Download (two lines)"
        case .singleLine: return "Upload & Download (one line)"
        case .downloadOnly: return "Download Only"
        case .uploadOnly: return "Upload Only"
        }
    }
}

enum UnitMode: String, CaseIterable {
    case bytes, bits
    var title: String {
        switch self {
        case .bytes: return "Bytes (KB/s, MB/s)"
        case .bits: return "Bits (Kb/s, Mb/s)"
        }
    }
}

enum Settings {
    private static let d = UserDefaults.standard
    static let intervals: [Double] = [1, 2, 5]

    static var display: DisplayMode {
        get { DisplayMode(rawValue: d.string(forKey: "display") ?? "") ?? .both }
        set { d.set(newValue.rawValue, forKey: "display") }
    }
    static var units: UnitMode {
        get { UnitMode(rawValue: d.string(forKey: "units") ?? "") ?? .bytes }
        set { d.set(newValue.rawValue, forKey: "units") }
    }
    static var interval: Double {
        get { let v = d.double(forKey: "interval"); return v > 0 ? v : 1 }
        set { d.set(newValue, forKey: "interval") }
    }
    /// Average readings over ~3 seconds so bursty traffic doesn't flicker.
    static var smoothing: Bool {
        get { d.object(forKey: "smoothing") as? Bool ?? true }
        set { d.set(newValue, forKey: "smoothing") }
    }
}

// MARK: - Formatting

@MainActor
enum Fmt {
    /// Locale-aware numbers: "12.3" in English, "12,3" in Indonesian/German.
    private static let oneDecimal: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.usesGroupingSeparator = false
        f.minimumFractionDigits = 1
        f.maximumFractionDigits = 1
        return f
    }()
    private static let noDecimal: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.usesGroupingSeparator = false
        f.maximumFractionDigits = 0
        return f
    }()
    private static let sessionTime: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .none
        f.timeStyle = .short
        return f
    }()
    private static let sessionDateTime: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        f.doesRelativeDateFormatting = true // "Yesterday, 09:14"
        return f
    }()

    /// Rate in a compact, roughly fixed-width form, e.g. "12.3 MB/s".
    static func rate(_ bytesPerSecond: Double) -> String {
        let bits = Settings.units == .bits
        var value = bits ? bytesPerSecond * 8 : bytesPerSecond
        let suffixes = bits ? ["Kb/s", "Mb/s", "Gb/s", "Tb/s"] : ["KB/s", "MB/s", "GB/s", "TB/s"]
        value /= 1000
        var i = 0
        while value >= 999.95 && i < suffixes.count - 1 {
            value /= 1000
            i += 1
        }
        let formatter = value < 99.95 ? oneDecimal : noDecimal
        let number = formatter.string(from: NSNumber(value: value)) ?? String(format: "%.1f", value)
        return "\(number) \(suffixes[i])"
    }

    static func total(_ bytes: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: bytes), countStyle: .decimal)
    }

    /// "09:14" when the session started today, otherwise with the date.
    static func sessionStart(_ date: Date) -> String {
        Calendar.current.isDateInToday(date)
            ? sessionTime.string(from: date)
            : sessionDateTime.string(from: date)
    }

    /// Widest string we expect, used to keep the menu bar item from jittering.
    static var widestRate: String {
        let number = oneDecimal.string(from: NSNumber(value: 88.8)) ?? "88.8"
        let wide = "8" + number // "888.8" / "888,8"
        return Settings.units == .bits ? "\(wide) Mb/s" : "\(wide) MB/s"
    }
}

// MARK: - Menu bar image

@MainActor
final class StatusRenderer {
    private let smallFont = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .medium)
    private let largeFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
    private var cachedWidthKey = ""
    private var cachedWidth: CGFloat = 0

    private func attributes(twoLines: Bool) -> [NSAttributedString.Key: Any] {
        let para = NSMutableParagraphStyle()
        para.alignment = .right
        return [
            .font: twoLines ? smallFont : largeFont,
            .foregroundColor: NSColor.black,
            .paragraphStyle: para,
        ]
    }

    func make(lines: [String], widthSample: [String]) -> NSImage {
        let twoLines = lines.count > 1
        let font = twoLines ? smallFont : largeFont
        let attrs = attributes(twoLines: twoLines)

        // Width only depends on the display mode, units and locale: measure once.
        let key = widthSample.joined(separator: "|")
        if key != cachedWidthKey {
            cachedWidth = ceil(widthSample.map { ($0 as NSString).size(withAttributes: attrs).width }.max() ?? 40) + 2
            cachedWidthKey = key
        }
        let width = cachedWidth
        let height = NSStatusBar.system.thickness
        let lineHeight = ceil(font.ascender - font.descender + font.leading)
        let singleSize = twoLines ? NSSize.zero : (lines[0] as NSString).size(withAttributes: attrs)

        let image = NSImage(size: NSSize(width: width, height: height), flipped: false) { _ in
            if twoLines {
                let mid = height / 2
                (lines[0] as NSString).draw(in: NSRect(x: 0, y: mid - 1, width: width, height: lineHeight), withAttributes: attrs)
                (lines[1] as NSString).draw(in: NSRect(x: 0, y: mid - lineHeight + 1, width: width, height: lineHeight), withAttributes: attrs)
            } else {
                let y = (height - singleSize.height) / 2
                (lines[0] as NSString).draw(in: NSRect(x: 0, y: y, width: width, height: singleSize.height), withAttributes: attrs)
            }
            return true
        }
        image.isTemplate = true // follows light/dark menu bar automatically
        return image
    }
}

// MARK: - App

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var timer: Timer?
    private let renderer = StatusRenderer()

    private var last = NetCounters(rx: 0, tx: 0)
    private var lastTime = Date()
    private var downRate = 0.0
    private var upRate = 0.0
    private var sessionRx: UInt64 = 0
    private var sessionTx: UInt64 = 0
    private var sessionStart = Date()

    /// Recent samples for smoothing: bytes moved and seconds elapsed.
    private var history: [(rx: UInt64, tx: UInt64, dt: Double)] = []
    /// What the menu bar currently shows, so identical frames aren't redrawn.
    private var shownLines: [String] = []
    private var displayAsleep = false
    private var menuIsOpen = false

    private let downItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let upItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let totalItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let displayMenu = NSMenu()
    private let unitsMenu = NSMenu()
    private let intervalMenu = NSMenu()
    private let smoothingItem = NSMenuItem(title: "Smooth Readings", action: nil, keyEquivalent: "")
    private let loginItem = NSMenuItem(title: "Open at Login", action: nil, keyEquivalent: "")

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.imagePosition = .imageOnly
        statusItem.menu = buildMenu()

        // Stop sampling while nobody can see the menu bar.
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(pause(_:)),
                           name: NSWorkspace.screensDidSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(pause(_:)),
                           name: NSWorkspace.willSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(resume(_:)),
                           name: NSWorkspace.screensDidWakeNotification, object: nil)
        center.addObserver(self, selector: #selector(resume(_:)),
                           name: NSWorkspace.didWakeNotification, object: nil)

        last = NetStats.read()
        lastTime = Date()
        render(force: true)
        startTimer()
    }

    // MARK: Sampling

    private func startTimer() {
        timer?.invalidate()
        let interval = Settings.interval
        let t = Timer(timeInterval: interval, target: self,
                      selector: #selector(tick), userInfo: nil, repeats: true)
        // Generous tolerance lets macOS batch our wake-ups with other work.
        t.tolerance = max(0.3, interval * 0.2)
        RunLoop.main.add(t, forMode: .common) // keeps updating while the menu is open
        timer = t
    }

    @objc private func pause(_ note: Notification) {
        displayAsleep = true
        timer?.invalidate()
        timer = nil
    }

    @objc private func resume(_ note: Notification) {
        guard displayAsleep else { return }
        displayAsleep = false
        // Keep the session totals right, but don't show a rate averaged over the pause.
        let current = NetStats.read()
        sessionRx &+= current.rx >= last.rx ? current.rx - last.rx : 0
        sessionTx &+= current.tx >= last.tx ? current.tx - last.tx : 0
        last = current
        lastTime = Date()
        history.removeAll()
        downRate = 0
        upRate = 0
        render(force: false)
        startTimer()
    }

    @objc private func tick() {
        let now = Date()
        let current = NetStats.read()
        let dt = now.timeIntervalSince(lastTime)

        // Counters can go backwards when an interface resets; treat that as zero.
        let dRx = current.rx >= last.rx ? current.rx - last.rx : 0
        let dTx = current.tx >= last.tx ? current.tx - last.tx : 0
        sessionRx &+= dRx
        sessionTx &+= dTx
        last = current
        lastTime = now

        if dt > 0 {
            history.append((rx: dRx, tx: dTx, dt: dt))
            let window = Settings.smoothing ? max(1, Int((3 / Settings.interval).rounded())) : 1
            if history.count > window { history.removeFirst(history.count - window) }
            let span = history.reduce(0) { $0 + $1.dt }
            let rxSum = history.reduce(UInt64(0)) { $0 &+ $1.rx }
            let txSum = history.reduce(UInt64(0)) { $0 &+ $1.tx }
            downRate = span > 0 ? Double(rxSum) / span : 0
            upRate = span > 0 ? Double(txSum) / span : 0
        }

        render(force: false)
        if menuIsOpen { updateInfoItems() }
    }

    private func render(force: Bool) {
        let d = Fmt.rate(downRate)
        let u = Fmt.rate(upRate)
        let w = Fmt.widestRate
        let lines: [String]
        let sample: [String]
        switch Settings.display {
        case .both:
            lines = ["↑ \(u)", "↓ \(d)"]
            sample = ["↑ \(w)", "↓ \(w)"]
        case .singleLine:
            lines = ["↓ \(d)  ↑ \(u)"]
            sample = ["↓ \(w)  ↑ \(w)"]
        case .downloadOnly:
            lines = ["↓ \(d)"]
            sample = ["↓ \(w)"]
        case .uploadOnly:
            lines = ["↑ \(u)"]
            sample = ["↑ \(w)"]
        }

        // Nothing changed (e.g. idle at 0.0 KB/s): skip the redraw entirely.
        if !force && lines == shownLines { return }
        shownLines = lines

        guard let button = statusItem.button else { return }
        let image = renderer.make(lines: lines, widthSample: sample)
        let spoken = "Network Speed Bar: download \(d), upload \(u)"
        image.accessibilityDescription = spoken
        button.image = image
        button.setAccessibilityLabel(spoken) // VoiceOver
        button.toolTip = "Download \(d) · Upload \(u)"
    }

    private func updateInfoItems() {
        downItem.title = "Download:  \(Fmt.rate(downRate))"
        upItem.title = "Upload:  \(Fmt.rate(upRate))"
        totalItem.title = "Since \(Fmt.sessionStart(sessionStart)):  ↓ \(Fmt.total(sessionRx))  ↑ \(Fmt.total(sessionTx))"
    }

    // MARK: Menu

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false

        for item in [downItem, upItem, totalItem] {
            item.isEnabled = false
            menu.addItem(item)
        }
        updateInfoItems()
        menu.addItem(.separator())

        for mode in DisplayMode.allCases {
            displayMenu.addItem(choice(mode.title, #selector(pickDisplay(_:)), mode.rawValue))
        }
        for unit in UnitMode.allCases {
            unitsMenu.addItem(choice(unit.title, #selector(pickUnits(_:)), unit.rawValue))
        }
        for secs in Settings.intervals {
            intervalMenu.addItem(choice("Every \(Int(secs)) second\(secs == 1 ? "" : "s")", #selector(pickInterval(_:)), secs))
        }
        menu.addItem(submenu("Menu Bar Shows", displayMenu))
        menu.addItem(submenu("Units", unitsMenu))
        menu.addItem(submenu("Refresh", intervalMenu))
        smoothingItem.action = #selector(toggleSmoothing)
        smoothingItem.target = self
        menu.addItem(smoothingItem)
        menu.addItem(.separator())

        menu.addItem(action("Reset Session Totals", #selector(resetTotals)))
        menu.addItem(action("Open Activity Monitor", #selector(openActivityMonitor)))
        loginItem.action = #selector(toggleLogin)
        loginItem.target = self
        menu.addItem(loginItem)
        menu.addItem(.separator())
        menu.addItem(action("About Network Speed Bar \(appVersion)", #selector(showAbout)))
        menu.addItem(action("Quit Network Speed Bar", #selector(quit), key: "q"))
        return menu
    }

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }

    private func choice(_ title: String, _ sel: Selector, _ value: Any) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: sel, keyEquivalent: "")
        item.target = self
        item.representedObject = value
        return item
    }

    private func submenu(_ title: String, _ sub: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = sub
        return item
    }

    private func action(_ title: String, _ sel: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: sel, keyEquivalent: key)
        item.target = self
        return item
    }

    func menuWillOpen(_ menu: NSMenu) {
        menuIsOpen = true
    }

    func menuDidClose(_ menu: NSMenu) {
        menuIsOpen = false
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        updateInfoItems()
        for item in displayMenu.items {
            item.state = (item.representedObject as? String) == Settings.display.rawValue ? .on : .off
        }
        for item in unitsMenu.items {
            item.state = (item.representedObject as? String) == Settings.units.rawValue ? .on : .off
        }
        for item in intervalMenu.items {
            item.state = (item.representedObject as? Double) == Settings.interval ? .on : .off
        }
        smoothingItem.state = Settings.smoothing ? .on : .off
        switch SMAppService.mainApp.status {
        case .enabled: loginItem.state = .on
        case .requiresApproval: loginItem.state = .mixed
        default: loginItem.state = .off
        }
    }

    // MARK: Actions

    @objc private func pickDisplay(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let mode = DisplayMode(rawValue: raw) {
            Settings.display = mode
            render(force: true)
        }
    }

    @objc private func pickUnits(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let unit = UnitMode(rawValue: raw) {
            Settings.units = unit
            render(force: true)
            updateInfoItems()
        }
    }

    @objc private func pickInterval(_ sender: NSMenuItem) {
        if let secs = sender.representedObject as? Double {
            Settings.interval = secs
            history.removeAll()
            if !displayAsleep { startTimer() }
        }
    }

    @objc private func toggleSmoothing() {
        Settings.smoothing.toggle()
        history.removeAll()
    }

    @objc private func resetTotals() {
        sessionRx = 0
        sessionTx = 0
        sessionStart = Date()
        updateInfoItems()
    }

    @objc private func openActivityMonitor() {
        let candidates = [
            "/System/Applications/Utilities/Activity Monitor.app",
            "/Applications/Utilities/Activity Monitor.app",
        ]
        if let path = candidates.first(where: { FileManager.default.fileExists(atPath: $0) }) {
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path),
                                               configuration: NSWorkspace.OpenConfiguration())
        }
    }

    @objc private func toggleLogin() {
        let service = SMAppService.mainApp
        do {
            switch service.status {
            case .enabled:
                try service.unregister()
            case .requiresApproval:
                SMAppService.openSystemSettingsLoginItems()
            default:
                try service.register()
            }
        } catch {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "Couldn't change Open at Login"
            alert.informativeText = "\(error.localizedDescription)\n\nMove Network Speed Bar into your Applications folder, open it from there, and try again."
            alert.runModal()
        }
    }

    @objc private func showAbout() {
        NSApp.activate(ignoringOtherApps: true)
        let credits = NSAttributedString(
            string: "A tiny menu bar network speed monitor.\nOpen source under the MIT License.",
            attributes: [
                .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                .foregroundColor: NSColor.secondaryLabelColor,
            ])
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "Network Speed Bar",
            .credits: credits,
        ])
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}

// MARK: - Entry point

@main
struct NetworkSpeedBarApp {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory) // menu bar only, no Dock icon
        withExtendedLifetime(delegate) {
            app.run()
        }
    }
}
