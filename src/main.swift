import AppKit
import SwiftUI

// MARK: - Models

struct Win { var used: Double; var minutes: Int?; var resetsAt: Date? }

struct CodexUsage { var primary: Win?; var secondary: Win?; var plan: String? }

struct ClaudeUsage {
    var fiveHour: Win?
    var sevenDay: Win?
    var creditUsed: Double?
    var creditLimit: Double?
    var creditPercent: Double?
}

enum Load<T> { case loading; case ok(T); case fail(String) }

// MARK: - Codex (ChatGPT)

func findCodex() -> String? {
    let paths = [
        "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
        "/opt/homebrew/bin/codex", "/usr/local/bin/codex", NSHomeDirectory() + "/.local/bin/codex",
    ]
    return paths.first { FileManager.default.isExecutableFile(atPath: $0) }
}

func fetchCodex() -> Load<CodexUsage> {
    guard let path = findCodex() else { return .fail("Codex not found") }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = ["app-server"]
    let inPipe = Pipe(), outPipe = Pipe()
    p.standardInput = inPipe; p.standardOutput = outPipe; p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return .fail("Can't start Codex") }
    defer { p.terminate() }

    func send(_ s: String) { inPipe.fileHandleForWriting.write((s + "\n").data(using: .utf8)!) }
    send(#"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"local_ai_usage","version":"0.3.0"}}}"#)
    send(#"{"id":2,"method":"account/rateLimits/read"}"#)

    var buf = Data()
    let deadline = Date().addingTimeInterval(12)
    let fd = outPipe.fileHandleForReading
    while Date() < deadline {
        let chunk = fd.availableData
        if chunk.isEmpty { break }
        buf.append(chunk)
        for line in String(decoding: buf, as: UTF8.self).split(separator: "\n") {
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  (obj["id"] as? Int) == 2 else { continue }
            guard let res = obj["result"] as? [String: Any],
                  let rl = res["rateLimits"] as? [String: Any] else { return .fail("Check your Codex sign-in") }
            codexDiag = "codex rate limits response shape: " + describeShape(res)
            func win(_ k: String) -> Win? {
                guard let w = rl[k] as? [String: Any], let u = num(w["usedPercent"]) else { return nil }
                return Win(used: u, minutes: w["windowDurationMins"] as? Int,
                           resetsAt: num(w["resetsAt"]).map { Date(timeIntervalSince1970: $0) })
            }
            return .ok(CodexUsage(primary: win("primary"), secondary: win("secondary"), plan: rl["planType"] as? String))
        }
    }
    return .fail("Codex timed out")
}

// MARK: - Claude

func num(_ v: Any?) -> Double? {
    if let d = v as? Double { return d }
    if let i = v as? Int { return Double(i) }
    if let s = v as? String { return Double(s) }
    return nil
}

func isoDate(_ v: Any?) -> Date? {
    guard let s = v as? String else { return nil }
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let d = f.date(from: s) { return d }
    f.formatOptions = [.withInternetDateTime]
    return f.date(from: s)
}

struct Creds { var token: String; var expiresAt: Date? }

func readCreds() -> Creds? {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
    p.arguments = ["find-generic-password", "-s", "Claude Code-credentials", "-w"]
    let out = Pipe()
    p.standardOutput = out; p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return nil }
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    guard p.terminationStatus == 0,
          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let oauth = obj["claudeAiOauth"] as? [String: Any],
          let tok = oauth["accessToken"] as? String else { return nil }
    let exp = num(oauth["expiresAt"]).map { Date(timeIntervalSince1970: $0 / 1000) }
    return Creds(token: tok, expiresAt: exp)
}

// The Claude login token only lives a few hours. Claude Code refreshes it whenever it runs, so when it
// has expired we run one tiny Claude Code request in the background and then read the Keychain again.
func findClaudeCLI() -> String? {
    let home = NSHomeDirectory()
    for p in ["\(home)/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude",
              "\(home)/.claude/local/claude", "\(home)/.npm-global/bin/claude"]
    where FileManager.default.isExecutableFile(atPath: p) { return p }
    // Fall back to the user's login shell PATH.
    let sh = Process(); sh.executableURL = URL(fileURLWithPath: "/bin/zsh")
    sh.arguments = ["-lc", "command -v claude"]
    let out = Pipe(); sh.standardOutput = out; sh.standardError = FileHandle.nullDevice
    guard (try? sh.run()) != nil else { return nil }
    let d = out.fileHandleForReading.readDataToEndOfFile(); sh.waitUntilExit()
    let path = (String(data: d, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    return !path.isEmpty && FileManager.default.isExecutableFile(atPath: path) ? path : nil
}

var lastRenewAttempt = Date.distantPast
var renewNote = "renew: not needed yet"

/// Runs `claude -p hi` once (cheapest model) so Claude Code refreshes the Keychain token. Returns true if it exited cleanly.
func renewClaudeLogin() -> Bool {
    guard let cli = findClaudeCLI() else { renewNote = "renew: claude command not found"; return false }
    let p = Process(); p.executableURL = URL(fileURLWithPath: cli)
    p.arguments = ["-p", "hi", "--model", "haiku"]
    p.currentDirectoryURL = URL(fileURLWithPath: NSTemporaryDirectory())
    p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
    var env = ProcessInfo.processInfo.environment
    env["PATH"] = (env["PATH"] ?? "") + ":/usr/local/bin:/opt/homebrew/bin:" + NSHomeDirectory() + "/.local/bin"
    p.environment = env
    guard (try? p.run()) != nil else { renewNote = "renew: could not start claude"; return false }
    let deadline = Date().addingTimeInterval(60)
    while p.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.2) }
    if p.isRunning { p.terminate(); renewNote = "renew: claude timed out"; return false }
    renewNote = "renew: claude exited with status \(p.terminationStatus)"
    return p.terminationStatus == 0
}

func ago(_ d: Date) -> String {
    let s = Int(-d.timeIntervalSinceNow)
    return s >= 3600 ? "\(s / 3600)h ago" : "\(max(s / 60, 1))m ago"
}

var claudeDiag = "claude: no response yet"
var codexDiag = "codex: no response yet"
func allDiag() -> String { codexDiag + "\n" + claudeDiag + "\n" + renewNote }

// Describes the *shape* of a JSON response (field names and types only, never values).
func describeShape(_ v: Any, depth: Int = 0) -> String {
    if let d = v as? [String: Any] {
        if depth >= 4 { return "{…}" }
        return "{" + d.keys.sorted().map { "\($0): \(describeShape(d[$0]!, depth: depth + 1))" }.joined(separator: ", ") + "}"
    }
    if v is NSNull { return "null" }
    if let n = v as? NSNumber {
        // JSON numbers 0 and 1 also bridge to Bool, so check the real CoreFoundation type.
        return CFGetTypeID(n) == CFBooleanGetTypeID() ? "bool" : "number"
    }
    if v is String { return "string" }
    if v is [Any] { return "array" }
    return "other"
}

func fetchClaude() -> Load<ClaudeUsage> {
    guard var c = readCreds() else { return .fail("Allow Keychain access, or sign in to Claude Code") }
    if let e = c.expiresAt, e < Date() {
        // Expired: try to renew via Claude Code (at most once per 10 minutes, and only if the setting is on).
        let auto = UserDefaults.standard.object(forKey: "autoRenew") as? Bool ?? true
        if auto, Date().timeIntervalSince(lastRenewAttempt) > 600 {
            lastRenewAttempt = Date()
            _ = renewClaudeLogin()
            if let n = readCreds() { c = n }
        }
        if let e2 = c.expiresAt, e2 < Date() {
            return .fail("Claude's login expired \(ago(e2)) and couldn't be renewed automatically. In Terminal run: claude -p hi   then press refresh.")
        }
    }
    var req = URLRequest(url: URL(string: "https://api.anthropic.com/api/oauth/usage")!)
    req.timeoutInterval = 15
    req.setValue("Bearer \(c.token)", forHTTPHeaderField: "Authorization")
    req.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
    req.setValue("claude-code/2.1.0", forHTTPHeaderField: "User-Agent")

    let sem = DispatchSemaphore(value: 0)
    var data: Data?; var status = 0; var err: Error?
    URLSession.shared.dataTask(with: req) { d, r, e in
        data = d; status = (r as? HTTPURLResponse)?.statusCode ?? 0; err = e; sem.signal()
    }.resume()
    sem.wait()
    if err != nil { return .fail("Claude: offline") }
    guard status == 200, let d = data, let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else {
        var msg = ""
        if let d = data, let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
           let e = o["error"] as? [String: Any], let m = e["message"] as? String { msg = " – \(m)" }
        return .fail("Claude: HTTP \(status)\(msg)")
    }

    claudeDiag = "claude usage response shape: " + describeShape(obj)
    func win(_ k: String, _ mins: Int) -> Win? {
        guard let w = obj[k] as? [String: Any], let u = num(w["utilization"]) else { return nil }
        return Win(used: u, minutes: mins, resetsAt: isoDate(w["resets_at"]))
    }
    var out = ClaudeUsage(fiveHour: win("five_hour", 300), sevenDay: win("seven_day", 10080))
    if let e = obj["extra_usage"] as? [String: Any], (e["is_enabled"] as? Bool) != false {
        if let l = num(e["monthly_limit"]) { out.creditLimit = l / 100 }   // reported in cents
        if let u = num(e["used_credits"]) { out.creditUsed = u / 100 }
        out.creditPercent = num(e["utilization"])
        if out.creditPercent == nil, let u = out.creditUsed, let l = out.creditLimit, l > 0 { out.creditPercent = u / l * 100 }
    }
    return .ok(out)
}

// MARK: - Store

final class Store: ObservableObject {
    @Published var codex: Load<CodexUsage> = .loading
    @Published var claude: Load<ClaudeUsage> = .loading
    @Published var updated: Date?
    var onChange: (() -> Void)?
    // 0 = icon only, 1 = compact (48% · $15), 2 = full (48% · $15.38)
    @Published var mode: Int = UserDefaults.standard.object(forKey: "barMode") as? Int ?? 1 {
        didSet { UserDefaults.standard.set(mode, forKey: "barMode"); onChange?() }
    }

    var nextClaudeAllowed = Date.distantPast
    var onDockChange: (() -> Void)?
    // Which number the Dock icon shows: 0 = ChatGPT 5 hours, 1 = ChatGPT weekly, 2 = Claude monthly $
    @Published var dockMetric: Int = UserDefaults.standard.object(forKey: "dockMetric") as? Int ?? 0 {
        didSet { UserDefaults.standard.set(dockMetric, forKey: "dockMetric"); onDockChange?() }
    }
    @Published var autoRenew: Bool = UserDefaults.standard.object(forKey: "autoRenew") as? Bool ?? true {
        didSet { UserDefaults.standard.set(autoRenew, forKey: "autoRenew") }
    }
    @Published var showDock: Bool = UserDefaults.standard.object(forKey: "showDock") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showDock, forKey: "showDock"); onDockChange?() }
    }

    // Claude's server rate-limits, so hover/click only reuse cached data.
    // Real requests: at most every 5 min automatically, every 60 s on manual refresh,
    // and a 10 min pause after any HTTP 429.
    func refresh(manual: Bool = false) {
        let askClaude = Date() >= nextClaudeAllowed
        if askClaude { nextClaudeAllowed = Date().addingTimeInterval(manual ? 60 : 300) }
        DispatchQueue.global().async {
            let c = fetchCodex()
            let a: Load<ClaudeUsage>? = askClaude ? fetchClaude() : nil
            DispatchQueue.main.async {
                self.codex = c
                if let a = a {
                    if case .fail(let e) = a, e.contains("429") {
                        self.nextClaudeAllowed = Date().addingTimeInterval(600)
                        if case .ok = self.claude { /* keep last good numbers */ } else { self.claude = .fail("Claude is busy (rate limited). Will retry in a few minutes.") }
                    } else { self.claude = a }
                }
                self.updated = Date(); self.onChange?()
            }
        }
    }
}

// MARK: - Views

func resetText(_ d: Date?) -> String {
    guard let d = d else { return "" }
    let s = Int(d.timeIntervalSinceNow)
    if s <= 0 { return "Resetting" }
    let h = s / 3600, m = (s % 3600) / 60
    if h >= 24 { return "Resets in \(h / 24)d \(h % 24)h" }
    return h > 0 ? "Resets in \(h)h \(m)m" : "Resets in \(m)m"
}

struct Bar: View {
    var fraction: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.10))
                Capsule().fill(Color.primary.opacity(0.38))
                    .frame(width: max(8, g.size.width * min(max(fraction, 0), 1)))
            }
        }.frame(height: 8)
    }
}

struct UsageRow: View {
    var name: String; var text: String; var fraction: Double
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack { Text(name).fontWeight(.semibold); Spacer(); Text(text).foregroundColor(.secondary) }
            Bar(fraction: fraction)
        }
    }
}

struct Section: View {
    var title: String
    var content: AnyView
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline).foregroundColor(.secondary)
            content
        }
    }
}

func windowRow(_ name: String, _ w: Win?) -> some View {
    Group {
        if let w = w {
            UsageRow(name: name,
                     text: "\(Int(w.used.rounded()))% used" + (w.resetsAt == nil ? "" : " (\(resetText(w.resetsAt)))"),
                     fraction: w.used / 100)
        }
    }
}

struct PopoverView: View {
    @ObservedObject var store: Store
    var openWindow: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            // ChatGPT
            VStack(alignment: .leading, spacing: 12) {
                Text("Codex / ChatGPT" + planSuffix).font(.headline).foregroundColor(.secondary)
                switch store.codex {
                case .loading: Text("Loading Codex usage…").foregroundColor(.secondary)
                case .fail(let e): Text(e).foregroundColor(.secondary)
                case .ok(let u): windowRow("5 hours", u.primary); windowRow("Weekly", u.secondary)
                }
            }
            Divider()
            // Claude
            VStack(alignment: .leading, spacing: 12) {
                Text("Claude").font(.headline).foregroundColor(.secondary)
                switch store.claude {
                case .loading: Text("Loading Claude usage…").foregroundColor(.secondary)
                case .fail(let e): Text(e).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                case .ok(let c):
                    if let u = c.creditUsed, let l = c.creditLimit {
                        UsageRow(name: "Monthly credit",
                                 text: String(format: "$%.2f of $%.0f", u, l),
                                 fraction: (c.creditPercent ?? 0) / 100)
                    }
                    windowRow("5 hours", c.fiveHour)
                    windowRow("Weekly", c.sevenDay)
                }
            }
            Divider()
            HStack {
                Text(store.updated.map { "Updated " + $0.formatted(date: .omitted, time: .shortened) } ?? "")
                    .font(.caption).foregroundColor(.secondary)
                Spacer()
                Button(action: { store.refresh(manual: true) }) { Image(systemName: "arrow.clockwise") }.buttonStyle(.borderless)
                Menu {
                    Button("Open window", action: openWindow)
                    Button("Copy diagnostics") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(allDiag(), forType: .string)
                    }
                    Divider()
                    Button((store.mode == 0 ? "✓ " : "") + "Menu bar: icon only") { store.mode = 0 }
                    Button((store.mode == 1 ? "✓ " : "") + "Menu bar: compact") { store.mode = 1 }
                    Button((store.mode == 2 ? "✓ " : "") + "Menu bar: full") { store.mode = 2 }
                    Divider()
                    Button((store.showDock ? "✓ " : "") + "Show in Dock") { store.showDock.toggle() }
                    Button((store.dockMetric == 0 ? "✓ " : "") + "Dock number: ChatGPT 5 hours") { store.dockMetric = 0 }
                    Button((store.dockMetric == 1 ? "✓ " : "") + "Dock number: ChatGPT weekly") { store.dockMetric = 1 }
                    Button((store.dockMetric == 2 ? "✓ " : "") + "Dock number: Claude monthly") { store.dockMetric = 2 }
                    Divider()
                    Button((store.autoRenew ? "✓ " : "") + "Auto-renew Claude login") { store.autoRenew.toggle() }
                    Divider()
                    Button("Quit") { NSApp.terminate(nil) }
                } label: { Image(systemName: "gearshape") }
                    .menuStyle(.borderlessButton).frame(width: 34)
            }
        }
        .font(.system(size: 13))
        .padding(18)
        .frame(width: 380)
    }
    var planSuffix: String {
        if case .ok(let u) = store.codex, let p = u.plan { return " (\(p))" }
        return ""
    }
}

// Water-fill gauge tile for the big window
struct Wave: Shape {
    var phase: Double
    var level: Double   // 0...1 filled
    var animatableData: Double { get { phase } set { phase = newValue } }
    func path(in r: CGRect) -> Path {
        var p = Path()
        let top = r.height * (1 - level)
        p.move(to: CGPoint(x: 0, y: r.height))
        p.addLine(to: CGPoint(x: 0, y: top))
        for x in stride(from: 0.0, through: r.width, by: 2) {
            p.addLine(to: CGPoint(x: x, y: top + sin(x / r.width * 2 * .pi + phase) * 5))
        }
        p.addLine(to: CGPoint(x: r.width, y: r.height))
        p.closeSubpath()
        return p
    }
}

// Fine matte grain, generated once and tiled.
let grainImage: NSImage = {
    let n = 160
    var px = [UInt8](repeating: 0, count: n * n * 4)
    for k in 0..<(n * n) {
        let v = UInt8.random(in: 0...255)
        px[k * 4] = v; px[k * 4 + 1] = v; px[k * 4 + 2] = v; px[k * 4 + 3] = 255
    }
    let cs = CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: cs,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    return NSImage(cgImage: ctx.makeImage()!, size: NSSize(width: n, height: n))
}()

struct Grain: View {
    var opacity = 0.10
    var body: some View {
        Image(nsImage: grainImage).resizable(resizingMode: .tile)
            .blendMode(.overlay).opacity(opacity).allowsHitTesting(false)
    }
}

// True only while the popover or window is actually on screen, so the waves stop animating (and stop using CPU) otherwise.
final class Activity: ObservableObject {
    static let shared = Activity()
    @Published var active = false
}

struct Tile: View {
    var title: String; var remaining: Double; var footer: String
    var big: String?
    var logo: NSImage? = nil
    var accent: Color = .blue
    @ObservedObject private var activity = Activity.shared
    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 8) {
                if let l = logo {
                    Image(nsImage: l).resizable().interpolation(.high).frame(width: 30, height: 30)
                        .shadow(color: .black.opacity(0.18), radius: 3, y: 1)
                }
                Text(title).font(.system(size: 20, weight: .semibold, design: .rounded))
            }
            ZStack {
                RoundedRectangle(cornerRadius: 28).fill(Color.white.opacity(0.10))
                TimelineView(.animation(minimumInterval: 1.0 / 12, paused: !activity.active)) { ctx in
                    Wave(phase: (ctx.date.timeIntervalSinceReferenceDate / 3).truncatingRemainder(dividingBy: 1) * 2 * .pi,
                         level: min(max(remaining / 100, 0.05), 1))
                        .fill(LinearGradient(colors: [accent.opacity(0.55), accent.opacity(0.85)], startPoint: .top, endPoint: .bottom))
                        .clipShape(RoundedRectangle(cornerRadius: 28))
                }
                // glass highlight
                RoundedRectangle(cornerRadius: 28)
                    .fill(LinearGradient(colors: [Color.white.opacity(0.42), Color.white.opacity(0.0)], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.55)))
                    .padding(3).allowsHitTesting(false)
                RoundedRectangle(cornerRadius: 28).fill(.ultraThinMaterial).opacity(0.25)
                Grain(opacity: 0.12).clipShape(RoundedRectangle(cornerRadius: 28))
                RoundedRectangle(cornerRadius: 28)
                    .stroke(LinearGradient(colors: [Color.white.opacity(0.85), Color.white.opacity(0.10), Color.white.opacity(0.35)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.5)
                VStack(spacing: 2) {
                    Text(big ?? "\(Int(remaining.rounded()))%")
                        .font(.system(size: 38, weight: .bold, design: .rounded))
                        .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
                    Text("Remaining").font(.system(size: 13, weight: .medium)).opacity(0.7)
                }
            }
            .frame(width: 150, height: 150)
            .shadow(color: accent.opacity(0.30), radius: 14, y: 8)
            Text(footer).font(.callout).foregroundColor(.secondary).frame(height: 18)
        }
        .padding(16).frame(width: 196)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 30).fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 30).fill(LinearGradient(colors: [Color.white.opacity(0.18), Color.white.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                RoundedRectangle(cornerRadius: 30)
                    .stroke(LinearGradient(colors: [Color.white.opacity(0.65), Color.white.opacity(0.08)], startPoint: .top, endPoint: .bottom), lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.14), radius: 16, y: 8)
        )
    }
}

func appIcon(_ path: String) -> NSImage? {
    FileManager.default.fileExists(atPath: path) ? NSWorkspace.shared.icon(forFile: path) : nil
}

struct BigView: View {
    @ObservedObject var store: Store
    let gpt = appIcon("/Applications/ChatGPT.app")
    let claudeLogo = appIcon("/Applications/Claude.app")
    @State private var showSettings = false

    var settingsView: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Settings").font(.headline)
            VStack(alignment: .leading, spacing: 6) {
                Text("Menu bar text").foregroundColor(.secondary)
                Picker("", selection: $store.mode) {
                    Text("Icon only").tag(0); Text("Compact").tag(1); Text("Full").tag(2)
                }.pickerStyle(.segmented).labelsHidden()
            }
            Toggle("Show in Dock", isOn: $store.showDock).toggleStyle(.switch)
            VStack(alignment: .leading, spacing: 6) {
                Text("Dock number").foregroundColor(.secondary)
                Picker("", selection: $store.dockMetric) {
                    Text("ChatGPT 5h").tag(0); Text("ChatGPT weekly").tag(1); Text("Claude monthly").tag(2)
                }.pickerStyle(.segmented).labelsHidden().disabled(!store.showDock)
            }
            Toggle("Auto-renew Claude login", isOn: $store.autoRenew).toggleStyle(.switch)
                .help("When the Claude login expires, runs one tiny `claude -p hi` in the background (uses a negligible amount of your Claude usage) so Claude Code refreshes it.")
            Button("Copy diagnostics") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(allDiag(), forType: .string)
            }
            .help("Copies the field names the Claude usage endpoint returned for your plan (no values, no token).")
        }
        .font(.system(size: 13))
        .padding(18).frame(width: 380)
    }

    var body: some View {
        VStack(spacing: 18) {
            Text("AI Usage").font(.system(size: 30, weight: .bold))
            HStack(alignment: .top, spacing: 14) {
                if case .ok(let u) = store.codex {
                    if let w = u.primary { Tile(title: "5 hours", remaining: 100 - w.used, footer: resetText(w.resetsAt), big: nil, logo: gpt, accent: Color(red: 0.20, green: 0.72, blue: 0.62)) }
                    if let w = u.secondary { Tile(title: "Weekly", remaining: 100 - w.used, footer: resetText(w.resetsAt), big: nil, logo: gpt, accent: Color(red: 0.20, green: 0.72, blue: 0.62)) }
                } else {
                    Text("ChatGPT unavailable").foregroundColor(.secondary).frame(width: 190, height: 200)
                }
                switch store.claude {
                case .ok(let c):
                    if let u = c.creditUsed, let l = c.creditLimit {
                        Tile(title: "Monthly", remaining: 100 - (c.creditPercent ?? 0),
                             footer: String(format: "$%.2f of $%.0f used", u, l), big: String(format: "$%.2f", max(l - u, 0)), logo: claudeLogo, accent: Color(red: 0.86, green: 0.46, blue: 0.32))
                    }
                    if let w = c.fiveHour { Tile(title: "5 hours", remaining: 100 - w.used, footer: resetText(w.resetsAt), big: nil, logo: claudeLogo, accent: Color(red: 0.86, green: 0.46, blue: 0.32)) }
                    if let w = c.sevenDay { Tile(title: "Weekly", remaining: 100 - w.used, footer: resetText(w.resetsAt), big: nil, logo: claudeLogo, accent: Color(red: 0.86, green: 0.46, blue: 0.32)) }
                case .fail(let e):
                    Text(e).foregroundColor(.secondary).frame(width: 190).fixedSize(horizontal: false, vertical: true)
                case .loading: Text("Loading…").foregroundColor(.secondary).frame(width: 190)
                }
            }
            HStack {
                Text(store.updated.map { "Updated " + $0.formatted(date: .omitted, time: .shortened) } ?? "")
                    .font(.caption).foregroundColor(.secondary)
                Spacer()
                Button(action: { store.refresh(manual: true) }) { Image(systemName: "arrow.clockwise") }.buttonStyle(.borderless)
                Button(action: { showSettings.toggle() }) { Image(systemName: "gearshape") }
                    .buttonStyle(.borderless)
                    .popover(isPresented: $showSettings, arrowEdge: .top) { settingsView }
            }
        }
        .padding(26)
    }
}

// MARK: - App

// Remember the last Dock number per metric, so the next launch can draw the real icon immediately
// (with last time's level and number) instead of a placeholder, then correct it once fresh data arrives.
func saveDockCache(_ metric: Int, _ level: Double, _ text: String) {
    UserDefaults.standard.set(["level": level, "text": text], forKey: "dockCache\(metric)")
}
func loadDockCache(_ metric: Int) -> (Double, String)? {
    guard let d = UserDefaults.standard.dictionary(forKey: "dockCache\(metric)"),
          let l = d["level"] as? Double, let t = d["text"] as? String else { return nil }
    return (l, t)
}

func makeDockIcon(_ store: Store) -> NSImage {
    var level = 0.0, text = ""
    var water = NSColor(red: 0.28, green: 0.60, blue: 0.95, alpha: 0.80)   // ChatGPT: blue water on white icon
    var logoPath = "/Applications/ChatGPT.app"
    switch store.dockMetric {
    case 2:
        if case .ok(let c) = store.claude, let u = c.creditUsed, let l = c.creditLimit {
            level = max(0, min(1, 1 - (c.creditPercent ?? 0) / 100))
            text = String(format: "$%.0f", max(l - u, 0))
            saveDockCache(2, level, text)
        } else if let cached = loadDockCache(2) { (level, text) = cached } else { return makeAppIcon() }
        water = NSColor(red: 0.28, green: 0.60, blue: 0.95, alpha: 0.50)   // Claude: same blue as ChatGPT, more see-through
        logoPath = "/Applications/Claude.app"
    default:
        if case .ok(let u) = store.codex, let w = store.dockMetric == 0 ? u.primary : u.secondary {
            level = max(0, min(1, 1 - w.used / 100))
            text = "\(Int((100 - w.used).rounded()))%"
            saveDockCache(store.dockMetric, level, text)
        } else if let cached = loadDockCache(store.dockMetric) { (level, text) = cached } else { return makeAppIcon() }
    }
    return drawDockIcon(level: level, text: text, water: water, logoPath: logoPath)
}

func drawDockIcon(level: Double, text: String, water: NSColor, logoPath: String) -> NSImage {
    guard let base = appIcon(logoPath) else { return makeAppIcon() }
    return NSImage(size: NSSize(width: 512, height: 512), flipped: false) { r in
        base.draw(in: r)   // the real app icon fills the whole Dock tile
        // water only where the icon is opaque
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current?.compositingOperation = .sourceAtop
        let body = r.insetBy(dx: 50, dy: 50)
        let top = body.minY + body.height * CGFloat(level)
        let wave = NSBezierPath()
        wave.move(to: NSPoint(x: r.minX, y: r.minY))
        wave.line(to: NSPoint(x: r.minX, y: top))
        var x = r.minX
        while x <= r.maxX {
            wave.line(to: NSPoint(x: x, y: top + sin((x - r.minX) / r.width * 2 * .pi) * 9)); x += 4
        }
        wave.line(to: NSPoint(x: r.maxX, y: r.minY)); wave.close()
        NSGradient(colors: [water.withAlphaComponent(water.alphaComponent * 0.8), water])?.draw(in: wave, angle: -90)
        NSGraphicsContext.restoreGraphicsState()
        // number with a soft shadow so it reads on both water and icon
        let fontSize: CGFloat = text.count > 3 ? 112 : 136
        let f0 = NSFont.systemFont(ofSize: fontSize, weight: .bold)
        let font = f0.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: fontSize) } ?? f0
        let sh = NSShadow()
        sh.shadowColor = NSColor.black.withAlphaComponent(0.55); sh.shadowOffset = NSSize(width: 0, height: -4); sh.shadowBlurRadius = 10
        let str = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.white, .shadow: sh])
        let sz = str.size()
        str.draw(at: NSPoint(x: 256 - sz.width / 2, y: body.minY + 28))
        return true
    }
}

func makeAppIcon() -> NSImage {
    let size = NSSize(width: 512, height: 512)
    return NSImage(size: size, flipped: false) { r in
        let body = r.insetBy(dx: 40, dy: 40)
        let path = NSBezierPath(roundedRect: body, xRadius: 110, yRadius: 110)
        NSGradient(colors: [NSColor(red: 0.20, green: 0.72, blue: 0.62, alpha: 1), NSColor(red: 0.86, green: 0.46, blue: 0.32, alpha: 1)])?
            .draw(in: path, angle: -45)
        NSGradient(colors: [NSColor.white.withAlphaComponent(0.35), NSColor.white.withAlphaComponent(0)])?
            .draw(in: NSBezierPath(roundedRect: body.insetBy(dx: 8, dy: 8), xRadius: 100, yRadius: 100), angle: -90)
        if let sym = NSImage(systemSymbolName: "gauge.with.dots.needle.50percent", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 260, weight: .semibold)) {
            let tinted = NSImage(size: sym.size, flipped: false) { rr in
                sym.draw(in: rr); NSColor.white.set(); rr.fill(using: .sourceAtop); return true
            }
            let w = tinted.size.width, h = tinted.size.height
            tinted.draw(in: NSRect(x: (512 - w) / 2, y: (512 - h) / 2, width: w, height: h))
        }
        return true
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = Store()
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let popover = NSPopover()
    var window: NSWindow?
    var timer: Timer?
    var hoverTimer: Timer?
    var outsideTicks = 0

    func applicationDidFinishLaunching(_ n: Notification) {
        store.onDockChange = { [weak self] in self?.applyDock() }
        applyDock()
        if let b = item.button {
            b.image = NSImage(systemSymbolName: "gauge.with.dots.needle.50percent", accessibilityDescription: "AI Usage")
            b.imagePosition = .imageLeading
            b.action = #selector(clicked(_:)); b.target = self
        }
        popover.behavior = .applicationDefined
        popover.animates = false
        popover.contentViewController = NSHostingController(rootView: PopoverView(store: store, openWindow: { [weak self] in self?.showWindow() }))
        store.onChange = { [weak self] in self?.updateTitle() }
        store.refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 120, repeats: true) { [weak self] _ in self?.store.refresh() }
        // Hover detection by polling the mouse position (status item tracking areas are unreliable).
        hoverTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in self?.pollHover() }
    }

    func applyDock() {
        NSApp.setActivationPolicy(store.showDock ? .regular : .accessory)
        if store.showDock { NSApp.applicationIconImage = makeDockIcon(store) }
        if window?.isVisible == true { NSApp.activate(ignoringOtherApps: true) }
    }

    // Clicking the Dock icon opens the window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow(); return true
    }

    func updateTitle() {
        if store.showDock { NSApp.applicationIconImage = makeDockIcon(store) }
        var t: [String] = []
        if store.mode > 0 {
            if case .ok(let u) = store.codex, let p = u.primary { t.append("\(Int((100 - p.used).rounded()))%") }
            if case .ok(let c) = store.claude, let u = c.creditUsed, let l = c.creditLimit {
                let left = max(l - u, 0)
                t.append(store.mode == 2 ? String(format: "$%.2f", left) : String(format: "$%.0f", left))
            }
        }
        item.button?.title = t.isEmpty ? "" : " " + t.joined(separator: store.mode == 2 ? " · " : " ")
    }

    func pollHover() {
        let visible = popover.isShown || (window.map { $0.isVisible && $0.occlusionState.contains(.visible) } ?? false)
        if Activity.shared.active != visible { Activity.shared.active = visible }
        guard let bw = item.button?.window else { return }
        let m = NSEvent.mouseLocation
        let overButton = bw.frame.contains(m)
        let overPopover = popover.isShown && (popover.contentViewController?.view.window?.frame.insetBy(dx: -6, dy: -6).contains(m) ?? false)
        if overButton {
            outsideTicks = 0
            if !popover.isShown, !(window?.isKeyWindow ?? false) { present() }
        } else if popover.isShown {
            if overPopover { outsideTicks = 0 }
            else {
                outsideTicks += 1
                if outsideTicks >= 4 { popover.performClose(nil) }
            }
        }
    }

    func present() {
        guard let b = item.button else { return }
        store.refresh()
        popover.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
    }

    // Click opens the full window (like the original app).
    @objc func clicked(_ s: Any?) { showWindow() }

    func showWindow() {
        popover.performClose(nil)
        if window == nil {
            let host = NSHostingView(rootView: BigView(store: store))
            let fx = NSVisualEffectView()
            fx.material = .underWindowBackground; fx.blendingMode = .behindWindow; fx.state = .active
            host.translatesAutoresizingMaskIntoConstraints = false
            fx.addSubview(host)
            NSLayoutConstraint.activate([
                host.leadingAnchor.constraint(equalTo: fx.leadingAnchor), host.trailingAnchor.constraint(equalTo: fx.trailingAnchor),
                host.topAnchor.constraint(equalTo: fx.topAnchor), host.bottomAnchor.constraint(equalTo: fx.bottomAnchor)])
            let w = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                             styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false)
            w.titlebarAppearsTransparent = true; w.titleVisibility = .hidden
            w.isMovableByWindowBackground = true; w.isReleasedWhenClosed = false
            w.contentView = fx
            window = w
        }
        store.refresh()
        NSApp.activate(ignoringOtherApps: true)
        window?.center(); window?.makeKeyAndOrderFront(nil)
    }
}

// `AIUsage --renew-test` checks the auto-renew path from the command line (prints no secrets).
if CommandLine.arguments.contains("--renew-test") {
    func left() -> String { readCreds()?.expiresAt.map { String(format: "%.1f h", $0.timeIntervalSinceNow / 3600) } ?? "unreadable" }
    print("claude command: \(findClaudeCLI() ?? "not found")")
    print("login valid for: \(left())")
    print("renew ok: \(renewClaudeLogin()) (\(renewNote))")
    print("login valid for: \(left())")
    exit(0)
}

// `AIUsage --render-icon <dir>` writes a default water-level icon set (used by build.sh to make the
// bundle's app icon, so macOS never shows a blank icon while the app is starting).
if let i = CommandLine.arguments.firstIndex(of: "--render-icon"), i + 1 < CommandLine.arguments.count {
    let dir = CommandLine.arguments[i + 1]
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    let img = drawDockIcon(level: 0.55, text: "", water: NSColor(red: 0.28, green: 0.60, blue: 0.95, alpha: 0.80),
                           logoPath: "/Applications/ChatGPT.app")
    let sizes: [(String, Int)] = [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128),
                                  ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)]
    for (name, px) in sizes {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { continue }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        img.draw(in: NSRect(x: 0, y: 0, width: px, height: px))
        NSGraphicsContext.restoreGraphicsState()
        if let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: URL(fileURLWithPath: dir + "/icon_\(name).png"))
        }
    }
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
