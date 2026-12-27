import AppKit
import Foundation
import SQLite3

// MARK: - Data Model

struct PlanConfig {
    let name: String        // "Max" or "Team" (Pro is retired)
    let key: String         // "max" or "team"
    let cliCommand: String  // shell command to trigger refresh
}

/// Shell-quotes a path or argument for the zsh commands launched below.
func shellQuote(_ value: String) -> String {
    "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
}

/// Resolves the checkout that owns the scripts and `.data/` directory.
///
/// Priority:
/// 1. `SHOW_LLM_USAGE_HOME` (explicit override, `~` expanded).
/// 2. The directory of the running binary, or its nearest ancestor containing
///    `refresh-usage.sh` (covers `.build/show-llm-usage` and a `.app` bundle
///    placed inside the checkout).
/// 3. The historical `$HOME/cc/tool/show-llm-usage` location.
func resolveAppRoot() -> String {
    let environment = ProcessInfo.processInfo.environment
    if let override = environment["SHOW_LLM_USAGE_HOME"], !override.isEmpty {
        return (override as NSString).expandingTildeInPath
    }

    let fileManager = FileManager.default
    let executable = Bundle.main.executableURL
        ?? URL(fileURLWithPath: CommandLine.arguments.first ?? "")
    var directory = executable.resolvingSymlinksInPath().deletingLastPathComponent()
    for _ in 0..<4 {
        if fileManager.fileExists(atPath: directory.appendingPathComponent("refresh-usage.sh").path),
           fileManager.fileExists(atPath: directory.appendingPathComponent("_lib.sh").path) {
            return directory.path
        }
        let parent = directory.deletingLastPathComponent()
        if parent.path == directory.path { break }
        directory = parent
    }

    return "\(NSHomeDirectory())/cc/tool/show-llm-usage"
}

let appRoot = resolveAppRoot()

// refresh-usage.sh runs CLI in tmux interactive mode to trigger statusline
let refreshScript = "\(appRoot)/refresh-usage.sh"

let plans: [PlanConfig] = [
    PlanConfig(name: "Max", key: "max", cliCommand: "\(shellQuote(refreshScript)) max"),
    PlanConfig(name: "Team", key: "team", cliCommand: "\(shellQuote(refreshScript)) team"),
]

// MARK: - Service Configuration (non-Claude services)

struct ServiceConfig {
    let key: String                   // refresh-set key, e.g. "copilot"
    let displayName: String           // header label, e.g. "Copilot"
    let color: NSColor                // header color
    let fetchScriptName: String       // e.g. "fetch-copilot-usage.sh"
    let dataFileName: String          // e.g. "copilot-usage.json"
    let refreshDuration: TimeInterval // expected seconds for spinner

    var fetchScriptPath: String { "\(appRoot)/\(fetchScriptName)" }
    var dataFilePath: String { "\(appRoot)/.data/\(dataFileName)" }
}

let services: [ServiceConfig] = [
    ServiceConfig(key: "copilot", displayName: "Copilot",
                  color: NSColor(calibratedRed: 0.3, green: 0.85, blue: 0.7, alpha: 1.0),
                  fetchScriptName: "fetch-copilot-usage.sh",
                  dataFileName: "copilot-usage.json", refreshDuration: 12),
    ServiceConfig(key: "codex", displayName: "Codex",
                  color: NSColor(calibratedRed: 0.9, green: 0.5, blue: 0.9, alpha: 1.0),
                  fetchScriptName: "fetch-codex-usage.sh",
                  dataFileName: "codex-usage.json", refreshDuration: 12),
    ServiceConfig(key: "zai", displayName: "Z.ai",
                  color: NSColor(calibratedRed: 0.4, green: 0.7, blue: 1.0, alpha: 1.0),
                  fetchScriptName: "fetch-zai-usage.sh",
                  dataFileName: "zai-usage.json", refreshDuration: 4),
    ServiceConfig(key: "kimi", displayName: "Kimi",
                  color: NSColor(calibratedRed: 0.5, green: 0.85, blue: 0.5, alpha: 1.0),
                  fetchScriptName: "fetch-kimi-usage.sh",
                  dataFileName: "kimi-usage.json", refreshDuration: 12),
    ServiceConfig(key: "gemini", displayName: "Antigravity",
                  color: NSColor(calibratedRed: 0.3, green: 0.6, blue: 1.0, alpha: 1.0),
                  fetchScriptName: "fetch-gemini-usage.sh",
                  dataFileName: "gemini-usage.json", refreshDuration: 4),
    ServiceConfig(key: "opencode", displayName: "OpenCode",
                  color: NSColor(calibratedRed: 0.95, green: 0.75, blue: 0.25, alpha: 1.0),
                  fetchScriptName: "fetch-opencode-usage.sh",
                  dataFileName: "opencode-usage.json", refreshDuration: 12),
    ServiceConfig(key: "ollama", displayName: "Ollama",
                  color: NSColor(calibratedRed: 0.72, green: 0.76, blue: 0.82, alpha: 1.0),
                  fetchScriptName: "fetch-ollama-usage.sh",
                  dataFileName: "ollama-usage.json", refreshDuration: 12),
    ServiceConfig(key: "grok", displayName: "Grok",
                  color: NSColor(calibratedRed: 0.62, green: 0.56, blue: 0.97, alpha: 1.0),
                  fetchScriptName: "fetch-grok-usage.sh",
                  dataFileName: "grok-usage.json", refreshDuration: 12),
    ServiceConfig(key: "amp", displayName: "Amp",
                  color: NSColor(calibratedRed: 0.95, green: 0.35, blue: 0.5, alpha: 1.0),
                  fetchScriptName: "fetch-amp-usage.sh",
                  dataFileName: "amp-usage.json", refreshDuration: 12),
    ServiceConfig(key: "arlai", displayName: "ArliAI",
                  color: NSColor(calibratedRed: 0.55, green: 0.85, blue: 0.45, alpha: 1.0),
                  fetchScriptName: "fetch-arlai-usage.sh",
                  dataFileName: "arlai-usage.json", refreshDuration: 12),
    ServiceConfig(key: "devin", displayName: "Devin",
                  color: NSColor(calibratedRed: 0.25, green: 0.45, blue: 0.95, alpha: 1.0),
                  fetchScriptName: "fetch-devin-usage.sh",
                  dataFileName: "devin-usage.json", refreshDuration: 12),
]

func serviceDashboardURL(_ key: String) -> String? {
    switch key {
    case "copilot":
        return "https://github.com/settings/billing/ai_usage"
    case "codex":
        return "https://chatgpt.com/#settings/Usage"
    case "zai":
        return "https://www.z.ai"
    case "kimi":
        return "https://www.kimi.com/code/console"
    case "gemini":
        return "https://antigravity.google"
    case "opencode":
        return "https://opencode.ai/workspace"
    case "ollama":
        return "https://ollama.com/settings"
    case "grok":
        return "https://grok.com/?_s=usage"
    case "amp":
        return "https://ampcode.com/settings"
    case "arlai":
        return "https://www.arliai.com/account?lang=en"
    case "devin":
        return "https://app.devin.ai/settings/usage"
    default:
        return nil
    }
}

func serviceIndex(_ key: String) -> Int { services.firstIndex { $0.key == key } ?? 0 }

let autoRefreshDefaultsKey = "showLLMUsage.autoRefreshMinutes"
let randomAutoRefreshTag = -1
let autoRefreshMinuteOptions = [0, 3, 5, 10, 15, randomAutoRefreshTag]

func normalizedAutoRefreshMinutes(_ minutes: Int) -> Int {
    return autoRefreshMinuteOptions.contains(minutes) ? minutes : 15
}

func autoRefreshTitle(for minutes: Int) -> String {
    if minutes == randomAutoRefreshTag { return "Auto 16-26m" }
    return minutes == 0 ? "Auto Off" : "Auto \(minutes)m"
}

func autoRefreshInterval(for minutes: Int) -> TimeInterval? {
    if minutes == randomAutoRefreshTag {
        return TimeInterval.random(in: 960...1560)
    }
    return minutes > 0 ? TimeInterval(minutes * 60) : nil
}

struct RateLimitData {
    let plan: String
    let fiveHourUsed: Double
    let fiveHourResetsAt: TimeInterval
    let sevenDayUsed: Double
    let sevenDayResetsAt: TimeInterval
    let model: String
    let contextPct: Double
    let updatedAt: String
}

struct CopilotUsage {
    let used: Int
    let total: Int
    let remaining: Int
    let usedPercentage: Int
    let resetDays: Int
    let resetDate: String
    let updatedAt: String
}

// MARK: - Data Loading

func loadRateLimits(for planKey: String) -> RateLimitData? {
    let path = "\(appRoot)/.data/claude-rate-limits-\(planKey).json"
    guard let json = jsonCache.load(path) else { return nil }

    let fiveHour = json["five_hour"] as? [String: Any]
    let sevenDay = json["seven_day"] as? [String: Any]

    return RateLimitData(
        plan: json["plan"] as? String ?? planKey,
        fiveHourUsed: fiveHour?["used_percentage"] as? Double ?? 0,
        fiveHourResetsAt: fiveHour?["resets_at"] as? TimeInterval ?? 0,
        sevenDayUsed: sevenDay?["used_percentage"] as? Double ?? 0,
        sevenDayResetsAt: sevenDay?["resets_at"] as? TimeInterval ?? 0,
        model: json["model"] as? String ?? "Unknown",
        contextPct: json["context_pct"] as? Double ?? 0,
        updatedAt: json["updated_at"] as? String ?? ""
    )
}

func hasData(_ planKey: String) -> Bool {
    let path = "\(appRoot)/.data/claude-rate-limits-\(planKey).json"
    return FileManager.default.fileExists(atPath: path)
}

func isDataStale(_ planKey: String, maxAge: TimeInterval = 300) -> Bool {
    let path = "\(appRoot)/.data/claude-rate-limits-\(planKey).json"
    guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
          let modDate = attrs[.modificationDate] as? Date else {
        return false // no file = never had data, don't treat as stale
    }
    return Date().timeIntervalSince(modDate) > maxAge
}

// MARK: - JSON file cache (mtime-based)

/// Caches parsed JSON dictionaries keyed by file path. Reparses only when the
/// file's modification time changes — eliminates ~140 redundant parses/min.
final class JSONFileCache {
    private struct Entry {
        let mtime: TimeInterval
        let json: [String: Any]
    }
    private var entries: [String: Entry] = [:]
    private let lock = NSLock()

    func load(_ path: String) -> [String: Any]? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 else {
            return nil
        }
        lock.lock()
        if let cached = entries[path], cached.mtime == mtime {
            let json = cached.json
            lock.unlock()
            return json
        }
        lock.unlock()

        guard let data = FileManager.default.contents(atPath: path),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        lock.lock()
        entries[path] = Entry(mtime: mtime, json: json)
        lock.unlock()
        return json
    }
}

let jsonCache = JSONFileCache()

// MARK: - Error Loading

func loadError(from path: String) -> String? {
    return jsonCache.load(path)?["error"] as? String
}

func compactFetchError(_ error: String) -> String {
    let lower = error.lowercased()
    if lower.contains("busy") { return "⚠ fetch busy" }
    if lower.contains("usage card") { return "⚠ page not ready" }
    if lower.contains("extract") || lower.contains("layout") { return "⚠ extraction failed" }
    if lower.contains("login") || lower.contains("auth") { return "⚠ sign-in required" }
    return "⚠ fetch failed"
}

// MARK: - SQLite History Fallback

let usageDbPath = "\(appRoot)/.data/usage-history.db"

// SQLite requires a destructor hint when binding transient strings so it
// copies the buffer before the Swift String goes out of scope.
let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Lazily-opened, long-lived read-only connection to the usage history DB.
/// SQLite handles concurrent writes from the fetch scripts via file locking.
let usageDb: OpaquePointer? = {
    var db: OpaquePointer?
    if sqlite3_open_v2(usageDbPath, &db, SQLITE_OPEN_READONLY, nil) != SQLITE_OK {
        return nil
    }
    return db
}()

func loadLastGoodSnapshot(service: String) -> (json: [String: Any], fetchedAt: String)? {
    guard let db = usageDb else { return nil }

    let query = "SELECT raw_json, fetched_at FROM usage_log WHERE service = ? ORDER BY fetched_at DESC LIMIT 5"
    var stmt: OpaquePointer?
    guard sqlite3_prepare_v2(db, query, -1, &stmt, nil) == SQLITE_OK else { return nil }
    defer { sqlite3_finalize(stmt) }
    sqlite3_bind_text(stmt, 1, service, -1, SQLITE_TRANSIENT)

    while sqlite3_step(stmt) == SQLITE_ROW {
        guard let rawPtr = sqlite3_column_text(stmt, 0),
              let atPtr = sqlite3_column_text(stmt, 1) else { continue }
        let rawJson = String(cString: rawPtr)
        let fetchedAt = String(cString: atPtr)
        guard let jsonData = rawJson.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else { continue }
        if json["error"] != nil { continue }
        return (json, fetchedAt)
    }
    return nil
}

func parseISODate(_ str: String) -> Date? {
    let df = ISO8601DateFormatter()
    df.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let d = df.date(from: str) { return d }
    df.formatOptions = [.withInternetDateTime]
    return df.date(from: str)
}

func parseIntValue(_ value: Any?) -> Int? {
    guard let v = value else { return nil }
    switch v {
    case let n as Int:
        return n
    case let n as Int8:
        return Int(n)
    case let n as Int16:
        return Int(n)
    case let n as Int32:
        return Int(n)
    case let n as Int64:
        return Int(n)
    case let n as UInt:
        return Int(n)
    case let n as UInt8:
        return Int(n)
    case let n as UInt16:
        return Int(n)
    case let n as UInt32:
        return Int(n)
    case let n as UInt64:
        return Int(n)
    case let n as Double:
        return Int(n)
    case let n as Float:
        return Int(n)
    case let n as NSNumber:
        return n.intValue
    case let s as String:
        let compact = s
            .filter { !$0.isWhitespace }
            .replacingOccurrences(of: "%", with: "")
            .replacingOccurrences(of: "％", with: "")
            .replacingOccurrences(of: ",", with: "")
        if compact.isEmpty { return nil }
        if let n = Double(compact) { return Int(n) }
        if let range = compact.range(of: #"(-?\d+(?:\.\d+)?)"#, options: .regularExpression),
           let n = Double(compact[range]) {
            return Int(n)
        }
        return nil
    default:
        return nil
    }
}

func parsePercent(_ value: Any?) -> Int {
    guard let n = parseIntValue(value) else { return 0 }
    if n < 0 { return 0 }
    if n > 100 { return 100 }
    return n
}

func formatStaleTime(_ isoString: String) -> String {
    guard let d = parseISODate(isoString) else { return isoString.prefix(16).description }
    let secs = Int(Date().timeIntervalSince(d))
    if secs < 60 { return "<1m ago" }
    if secs < 3600 { return "\(secs / 60)m ago" }
    if secs < 86400 { return "\(secs / 3600)h\((secs % 3600) / 60)m ago" }
    return "\(secs / 86400)d ago"
}

/// Returns age string if data is older than threshold (default 30 min), nil if fresh
func dataAgeString(_ updatedAt: String?, threshold: Int = 1800) -> String? {
    guard let str = updatedAt, let d = parseISODate(str) else { return nil }
    let secs = Int(Date().timeIntervalSince(d))
    if secs < threshold { return nil }
    return formatStaleTime(str)
}

/// Derive service name from filename: "codex-usage.json" → "codex"
func serviceFromFile(_ file: String) -> String {
    return file.replacingOccurrences(of: "-usage.json", with: "")
}

// MARK: - Codex Data Loading

struct CodexItem {
    let label: String
    let remaining: Int
    let resetsAt: String?
}

let codexDataPath = "\(appRoot)/.data/codex-usage.json"
let codexFetchScript = "\(appRoot)/fetch-codex-usage.sh"

func parseCodexItems(from items: [[String: Any]]) -> [CodexItem] {
    return items.map { item in
        // Support both schemas: "remaining"/"resets_at" and "used_percentage"/"resets_info"
        let remaining: Int
        if let r = parseIntValue(item["remaining"]) {
            remaining = max(0, r)
        } else if let u = parseIntValue(item["used_percentage"]) {
            remaining = min(100, max(0, 100 - u))
        } else {
            remaining = 0
        }
        let resetsAt = (item["resets_at"] as? String) ?? (item["resets_info"] as? String)
        return CodexItem(
            label: item["label"] as? String ?? "?",
            remaining: remaining,
            resetsAt: resetsAt
        )
    }
}

/// Returns (items, ageString). ageString is non-nil when data is stale or from SQLite fallback.
func loadCodexUsage() -> (items: [CodexItem], age: String?)? {
    // Try file first
    if let json = jsonCache.load(codexDataPath),
       let rawItems = json["items"] as? [[String: Any]], !rawItems.isEmpty {
        let age = dataAgeString(json["updated_at"] as? String)
        return (parseCodexItems(from: rawItems), age)
    }
    // SQLite fallback
    if let (json, fetchedAt) = loadLastGoodSnapshot(service: "codex"),
       let rawItems = json["items"] as? [[String: Any]], !rawItems.isEmpty {
        return (parseCodexItems(from: rawItems), formatStaleTime(fetchedAt))
    }
    return nil
}

/// Run a shell command in a detached zsh process, suppressing all output.
/// Used by every refresh path (Claude plans + service scripts).
func runScriptAsync(_ command: String) {
    DispatchQueue.global(qos: .utility).async {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-l", "-c", "\(command) 2>/dev/null"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
        process.waitUntilExit()
    }
}

/// Exported ahead of every fetch script the app launches.
///
/// `_lib.sh` keeps the Chrome relaunch opt-in so that merely sourcing it — from
/// a test with a stubbed `opencli`, or a manual CLI run — can never quit the
/// user's browser as a side effect. The app is the unattended path, so this is
/// where the opt-in belongs: nobody is watching to un-wedge opencli by hand.
let opencliRecoveryEnv = "export OPENCLI_ALLOW_CHROME_RESTART=1"

func triggerServiceRefresh(_ service: ServiceConfig) {
    runScriptAsync("\(opencliRecoveryEnv)\n'\(service.fetchScriptPath.replacingOccurrences(of: "'", with: "'\\''"))'")
}

// Shorten Codex labels for compact display
func shortCodexLabel(_ label: String) -> String {
    let is5h = label.contains("5 小時") || label.contains("5-hour") || label.contains("5 hour")
    if label.contains("積分") || label.lowercased().contains("credit") { return "Credits" }
    if label.contains("Spark") && is5h { return "Spark 5h" }
    if label.contains("Spark") { return "Spark wk" }
    if is5h { return "5h" }
    if label.contains("每週") || label.lowercased().contains("week") { return "Weekly" }
    if label.contains("審查") || label.lowercased().contains("review") { return "Review" }
    return String(label.prefix(10))
}

// MARK: - Copilot Data Loading

let copilotDataPath = "\(appRoot)/.data/copilot-usage.json"
let copilotFetchScript = "\(appRoot)/fetch-copilot-usage.sh"

func parseCopilotUsage(from json: [String: Any]) -> CopilotUsage? {
    guard json["used"] != nil || json["total"] != nil else { return nil }
    return CopilotUsage(
        used: parseIntValue(json["used"]) ?? 0,
        total: parseIntValue(json["total"]) ?? 0,
        remaining: parseIntValue(json["remaining"]) ?? 0,
        usedPercentage: parsePercent(json["used_percentage"]),
        resetDays: parseIntValue(json["reset_days"]) ?? 0,
        resetDate: json["reset_date"] as? String ?? "",
        updatedAt: json["updated_at"] as? String ?? ""
    )
}

func loadCopilotUsage() -> (data: CopilotUsage, age: String?)? {
    // Try file first
    if let json = jsonCache.load(copilotDataPath),
       let cp = parseCopilotUsage(from: json) {
        return (cp, dataAgeString(json["updated_at"] as? String))
    }
    // SQLite fallback
    if let (json, fetchedAt) = loadLastGoodSnapshot(service: "copilot"),
       let cp = parseCopilotUsage(from: json) {
        return (cp, formatStaleTime(fetchedAt))
    }
    return nil
}


// MARK: - Generic JSON Item Loading (Z.ai, Kimi use same "items" format)

let dataDir = "\(appRoot)/.data"

struct UsageItem {
    let label: String
    let remaining: Int       // percentage remaining (0-100)
    let usedPct: Int         // percentage used (0-100)
    let resetsInfo: String?  // human-readable reset info
    let resetsSec: Int       // seconds until reset (0 = unknown, sorts last)
}

/// Parses absolute reset-date strings (e.g. "Jul 12", "7/19", "2026年7月12日 下午9:39")
/// into epoch seconds. Recent year-less dates remain in the current year so an
/// overdue reset is not misreported as being a year away.
func parseResetEpoch(from info: String,
                     now: Date = Date(),
                     calendar: Calendar = .current) -> TimeInterval? {
    let cleaned = info
        .replacingOccurrences(of: "Resets", with: "", options: .caseInsensitive, range: nil)
        .replacingOccurrences(of: "重設於", with: "", options: .caseInsensitive, range: nil)
        .replacingOccurrences(of: "重置於", with: "", options: .caseInsensitive, range: nil)
        .trimmingCharacters(in: .whitespacesAndNewlines)
    if cleaned.isEmpty { return nil }

    let cal = calendar
    let currentYear = cal.component(.year, from: now)

    var normalized = cleaned
        .replacingOccurrences(of: "AM", with: "am", options: .caseInsensitive)
        .replacingOccurrences(of: "PM", with: "pm", options: .caseInsensitive)
        .replacingOccurrences(of: "上午", with: "am")
        .replacingOccurrences(of: "下午", with: "pm")
        .replacingOccurrences(of: "晚上", with: "pm")
        .replacingOccurrences(of: "凌晨", with: "am")

    if normalized.range(of: ":") == nil {
        // Keep slash and chinese month-day formats parseable at midnight as fallback.
        normalized = normalized.replacingOccurrences(of: "／", with: "/")
    }

    func epochFrom(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> TimeInterval? {
        var comps = DateComponents()
        comps.year = year
        comps.month = month
        comps.day = day
        comps.hour = hour
        comps.minute = minute
        return cal.date(from: comps)?.timeIntervalSince1970
    }

    func yearlessEpoch(month: Int, day: Int, hour: Int, minute: Int,
                       explicitTime: Bool) -> TimeInterval? {
        let sameDay = cal.component(.month, from: now) == month
            && cal.component(.day, from: now) == day
        let resolvedHour = !explicitTime && sameDay ? 23 : hour
        let resolvedMinute = !explicitTime && sameDay ? 59 : minute
        guard let current = epochFrom(currentYear, month, day, resolvedHour, resolvedMinute) else {
            return nil
        }

        // A Jan reset viewed in late December belongs to the next year. A date
        // that only recently passed is stale and must remain stale.
        let rolloverThreshold: TimeInterval = 183 * 24 * 60 * 60
        if current < now.timeIntervalSince1970 - rolloverThreshold {
            return epochFrom(currentYear + 1, month, day, resolvedHour, resolvedMinute)
        }
        return current
    }

    // "7月12日 下午9:39" / "7月12日"
    if let re = try? NSRegularExpression(pattern: "^(\\d{4})年(\\d{1,2})月(\\d{1,2})日(?:\\s*(am|pm)?\\s*(\\d{1,2})(?:[:：](\\d{1,2}))?)?$", options: .caseInsensitive),
       let m = re.firstMatch(in: normalized, range: NSRange(location: 0, length: (normalized as NSString).length)),
       m.numberOfRanges >= 6 {
        let y = Int((normalized as NSString).substring(with: m.range(at: 1))) ?? currentYear
        let month = Int((normalized as NSString).substring(with: m.range(at: 2))) ?? 0
        let day = Int((normalized as NSString).substring(with: m.range(at: 3))) ?? 0
        let ap = m.range(at: 4).location == NSNotFound ? "" : (normalized as NSString).substring(with: m.range(at: 4)).lowercased()
        let hour = m.range(at: 5).location == NSNotFound ? 0 : Int((normalized as NSString).substring(with: m.range(at: 5))) ?? 0
        let minute = m.range(at: 6).location == NSNotFound ? 0 : Int((normalized as NSString).substring(with: m.range(at: 6))) ?? 0
        var hh = hour
        if ap == "pm", hh < 12 { hh += 12 }
        if ap == "am", hh == 12 { hh = 0 }
        if month > 0, day > 0 {
            let explicitTime = m.range(at: 5).location != NSNotFound
            let (adjHour, adjMinute): (Int, Int) = {
                let isSameDay = explicitTime == false && y == currentYear
                    && cal.component(.month, from: now) == month
                    && cal.component(.day, from: now) == day
                if isSameDay {
                    return (23, 59)
                }
                return (hh, minute)
            }()
            if let epoch = epochFrom(y, month, day, adjHour, adjMinute) {
                return epoch
            }
        }
    }

    // "7月12日" / "7月12日 am12:10"
    if let re = try? NSRegularExpression(pattern: "^(\\d{1,2})月(\\d{1,2})日(?:\\s*(am|pm)?\\s*(\\d{1,2})(?:[:：](\\d{1,2}))?)?$", options: .caseInsensitive),
       let m = re.firstMatch(in: normalized, range: NSRange(location: 0, length: (normalized as NSString).length)),
       m.numberOfRanges >= 6 {
        let month = Int((normalized as NSString).substring(with: m.range(at: 1))) ?? 0
        let day = Int((normalized as NSString).substring(with: m.range(at: 2))) ?? 0
        let ap = m.range(at: 3).location == NSNotFound ? "" : (normalized as NSString).substring(with: m.range(at: 3)).lowercased()
        let hour = m.range(at: 4).location == NSNotFound ? 0 : Int((normalized as NSString).substring(with: m.range(at: 4))) ?? 0
        let minute = m.range(at: 5).location == NSNotFound ? 0 : Int((normalized as NSString).substring(with: m.range(at: 5))) ?? 0
        if month > 0, day > 0 {
            var hh = hour
            if ap == "pm", hh < 12 { hh += 12 }
            if ap == "am", hh == 12 { hh = 0 }
            let explicitTime = m.range(at: 4).location != NSNotFound
            return yearlessEpoch(month: month, day: day, hour: hh, minute: minute,
                                 explicitTime: explicitTime)
        }
    }

    // "5/12" / "5/12 20:05"
    if let re = try? NSRegularExpression(pattern: "^(\\d{1,2})/(\\d{1,2})(?:\\s+(\\d{1,2})(?:[:：](\\d{1,2}))?)?$", options: .caseInsensitive),
       let m = re.firstMatch(in: normalized, range: NSRange(location: 0, length: (normalized as NSString).length)),
       m.numberOfRanges >= 5 {
        let month = Int((normalized as NSString).substring(with: m.range(at: 1))) ?? 0
        let day = Int((normalized as NSString).substring(with: m.range(at: 2))) ?? 0
        let hour = m.range(at: 3).location == NSNotFound ? 0 : Int((normalized as NSString).substring(with: m.range(at: 3))) ?? 0
        let minute = m.range(at: 4).location == NSNotFound ? 0 : Int((normalized as NSString).substring(with: m.range(at: 4))) ?? 0
        if month > 0, day > 0 {
            let explicitTime = m.range(at: 3).location != NSNotFound
            return yearlessEpoch(month: month, day: day, hour: hour, minute: minute,
                                 explicitTime: explicitTime)
        }
    }

    // "Jul 12" / "Jul 12 2026" / "Jul 12 14:05" / "Jul 12, 2026"
    let monthMap: [String: Int] = [
        "jan": 1, "january": 1,
        "feb": 2, "february": 2,
        "mar": 3, "march": 3,
        "apr": 4, "april": 4,
        "may": 5,
        "jun": 6, "june": 6,
        "jul": 7, "july": 7,
        "aug": 8, "august": 8,
        "sep": 9, "sept": 9, "september": 9,
        "oct": 10, "october": 10,
        "nov": 11, "november": 11,
        "dec": 12, "december": 12,
    ]
    if let re = try? NSRegularExpression(pattern: "(?i)^(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec|january|february|march|april|june|july|august|september|october|november|december)\\s+(\\d{1,2})(?:\\s*,?\\s*(\\d{4}))?(?:\\s*(\\d{1,2})(?:[:：](\\d{1,2}))?(?:\\s*(am|pm))?)?$", options: []),
       let m = re.firstMatch(in: normalized, range: NSRange(location: 0, length: (normalized as NSString).length)),
       m.numberOfRanges >= 7 {
        let monthName = (normalized as NSString).substring(with: m.range(at: 1)).lowercased()
        let month = monthMap[monthName] ?? 0
        let day = Int((normalized as NSString).substring(with: m.range(at: 2))) ?? 0
        let year = m.range(at: 3).location == NSNotFound ? currentYear : Int((normalized as NSString).substring(with: m.range(at: 3))) ?? currentYear
        let hour = m.range(at: 4).location == NSNotFound ? 0 : Int((normalized as NSString).substring(with: m.range(at: 4))) ?? 0
        let minute = m.range(at: 5).location == NSNotFound ? 0 : Int((normalized as NSString).substring(with: m.range(at: 5))) ?? 0
        let ap = m.range(at: 6).location == NSNotFound ? "" : (normalized as NSString).substring(with: m.range(at: 6)).lowercased()
        if month > 0, day > 0 {
            var hh = hour
            if ap == "pm", hh < 12 { hh += 12 }
            if ap == "am", hh == 12 { hh = 0 }
            let explicitTime = m.range(at: 4).location != NSNotFound
            if m.range(at: 3).location == NSNotFound {
                return yearlessEpoch(month: month, day: day, hour: hh, minute: minute,
                                     explicitTime: explicitTime)
            }
            if let epoch = epochFrom(year, month, day, hh, minute) {
                return epoch
            }
        }
    }

    // ISO-ish fallbacks for scripts that already provide complete formats.
    let fmt = DateFormatter()
    fmt.locale = Locale(identifier: "en_US_POSIX")
    fmt.timeZone = cal.timeZone
    for pattern in ["yyyy/MM/dd HH:mm", "yyyy/MM/dd"] {
        fmt.dateFormat = pattern
        if let date = fmt.date(from: normalized) { return date.timeIntervalSince1970 }
    }

    return nil
}

func parseResetDurationSeconds(from info: String) -> Int? {
    let patterns: [(String, Int)] = [
        ("(\\d+)\\s*(?:天|day|days|d\\b)", 86400),
        ("(\\d+)\\s*(?:小时|小時|hour|hours|hr|h\\b)", 3600),
        ("(\\d+)\\s*(?:分钟|分鐘|minute|minutes|min|m\\b)", 60),
    ]
    var total = 0
    let ns = info as NSString
    for (pat, unit) in patterns {
        guard let re = try? NSRegularExpression(pattern: pat, options: .caseInsensitive) else { continue }
        if let m = re.firstMatch(in: info, range: NSRange(location: 0, length: ns.length)),
           m.numberOfRanges >= 2 {
            let n = Int(ns.substring(with: m.range(at: 1))) ?? 0
            total += n * unit
        }
    }
    return total > 0 ? total : nil
}

/// Resolves a reset string to seconds relative to `now`. Relative strings are
/// anchored to the snapshot's fetch time so repeated UI redraws do not move the reset.
/// Negative means overdue; zero means unknown.
func parseResetSeconds(from info: String,
                       referenceDate: Date? = nil,
                       now: Date = Date(),
                       calendar: Calendar = .current) -> Int {
    if let epoch = parseResetEpoch(from: info, now: now, calendar: calendar) {
        return Int(epoch - now.timeIntervalSince1970)
    }
    guard let duration = parseResetDurationSeconds(from: info) else { return 0 }
    let origin = referenceDate ?? now
    return Int(origin.timeIntervalSince(now)) + duration
}

func sortedResetKeys(_ candidates: [(key: String, resetEpoch: TimeInterval?)],
                     now: Date = Date()) -> [String] {
    let nowEpoch = now.timeIntervalSince1970
    return candidates.sorted { lhs, rhs in
        let left = lhs.resetEpoch.flatMap { $0 >= nowEpoch ? $0 : nil }
            ?? Double.greatestFiniteMagnitude
        let right = rhs.resetEpoch.flatMap { $0 >= nowEpoch ? $0 : nil }
            ?? Double.greatestFiniteMagnitude
        if left == right { return lhs.key < rhs.key }
        return left < right
    }.map(\.key)
}

func parseGenericItems(from json: [String: Any], now: Date = Date()) -> (plan: String?, items: [UsageItem])? {
    let plan = json["plan"] as? String
    guard let items = json["items"] as? [[String: Any]], !items.isEmpty else { return nil }
    let fetchedAt = (json["updated_at"] as? String).flatMap(parseISODate)
    let normLabelRegex = try? NSRegularExpression(pattern: "\\s*\\(#[0-9]+\\)$")

    var parsed: [UsageItem] = []
    var labelCounts: [String: Int] = [:]
    var shortTermBuckets: [String: UsageItem] = [:]

    func dedupeLabel(_ rawLabel: String) -> String {
        let next = (labelCounts[rawLabel] ?? 0) + 1
        labelCounts[rawLabel] = next
        return next == 1 ? rawLabel : "\(rawLabel) (\(next))"
    }

    func normalizedLabel(_ rawLabel: String) -> String {
        let trimmed = rawLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        let ns = trimmed as NSString
        guard let re = normLabelRegex else { return trimmed }
        let range = NSRange(location: 0, length: ns.length)
        return re.stringByReplacingMatches(
            in: trimmed,
            range: range,
            withTemplate: ""
        ).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func isShortTermToken(_ label: String) -> Bool {
        label.range(
            of: #"(5h|hour|小時|token)"#,
            options: [.regularExpression, .caseInsensitive]
        ) != nil
    }

    // Z.ai format: items[] with percentage_used and resets_at_epoch (ms)
    if items.first?["percentage_used"] != nil {
        for item in items {
            let pctUsed = parsePercent(item["percentage_used"])
            var resetStr: String? = nil
            var secs = 0
            if let epochMs = item["resets_at_epoch"] as? Double, epochMs > 0 {
                secs = Int(epochMs / 1000 - now.timeIntervalSince1970)
                resetStr = fmtCountdown(secs)
            }
            let rawLabel = normalizedLabel(item["label"] as? String ?? "?")
            let itemObj = UsageItem(
                label: rawLabel,
                remaining: max(0, 100 - pctUsed),
                usedPct: pctUsed,
                resetsInfo: resetStr,
                resetsSec: secs
            )

            if isShortTermToken(rawLabel) {
                if let existing = shortTermBuckets[rawLabel] {
                    let e = existing.resetsSec > 0 ? existing.resetsSec : Int.max
                    let n = itemObj.resetsSec > 0 ? itemObj.resetsSec : Int.max
                    if n < e {
                        shortTermBuckets[rawLabel] = itemObj
                    }
                } else {
                    shortTermBuckets[rawLabel] = itemObj
                }
                continue
            }

            parsed.append(
                UsageItem(
                    label: dedupeLabel(rawLabel),
                    remaining: max(0, 100 - pctUsed),
                    usedPct: pctUsed,
                    resetsInfo: resetStr,
                    resetsSec: secs
                )
            )
        }
        for item in shortTermBuckets.values.sorted(by: { $0.resetsSec < $1.resetsSec }) {
            parsed.append(
                UsageItem(
                    label: item.label,
                    remaining: item.remaining,
                    usedPct: item.usedPct,
                    resetsInfo: item.resetsInfo,
                    resetsSec: item.resetsSec
                )
            )
        }
    }
    // Kimi format: items[] with used_percentage
    else if items.first?["used_percentage"] != nil {
        parsed = items.map { item in
            let pctUsed = parsePercent(item["used_percentage"])
            let info = item["resets_info"] as? String
            let secs = info.map {
                parseResetSeconds(from: $0, referenceDate: fetchedAt, now: now)
            } ?? 0
            return UsageItem(
                label: dedupeLabel(item["label"] as? String ?? "?"),
                remaining: max(0, 100 - pctUsed),
                usedPct: pctUsed,
                resetsInfo: info,
                resetsSec: secs
            )
        }
    } else {
        return nil
    }

    // Sort by reset time ascending; unknown (0) sinks to the bottom so the
    // shortest-lived windows (e.g. 5h, 3h) appear before monthly/weekly quotas.
    parsed.sort { a, b in
        let ka = a.resetsSec <= 0 ? Int.max : a.resetsSec
        let kb = b.resetsSec <= 0 ? Int.max : b.resetsSec
        return ka < kb
    }
    return (plan, parsed)
}

func loadGenericUsage(file: String) -> (plan: String?, items: [UsageItem], age: String?)? {
    let path = "\(dataDir)/\(file)"
    // Try file first
    if let json = jsonCache.load(path),
       let result = parseGenericItems(from: json) {
        let age = dataAgeString(json["updated_at"] as? String)
        return (result.plan, result.items, age)
    }
    // SQLite fallback
    let service = serviceFromFile(file)
    if let (json, fetchedAt) = loadLastGoodSnapshot(service: service),
       let result = parseGenericItems(from: json) {
        return (result.plan, result.items, formatStaleTime(fetchedAt))
    }
    return nil
}

func sortValueForPlan(_ plan: PlanConfig, now: Date = Date()) -> TimeInterval? {
    if let data = loadRateLimits(for: plan.key),
       data.sevenDayResetsAt >= now.timeIntervalSince1970 {
        return data.sevenDayResetsAt
    }
    return nil
}

func sortValueForCodex(now: Date = Date()) -> TimeInterval? {
    guard loadError(from: codexDataPath) == nil,
          let result = loadCodexUsage() else { return nil }
    let candidates = result.items.compactMap { item -> TimeInterval? in
        guard let raw = item.resetsAt else { return nil }
        if let epoch = parseResetEpoch(from: raw, now: now),
           epoch >= now.timeIntervalSince1970 {
            return epoch
        }
        let secs = parseResetSeconds(from: raw, now: now)
        return secs > 0 ? now.timeIntervalSince1970 + TimeInterval(secs) : nil
    }
    return candidates.min()
}

func sortValueForGenericService(_ service: ServiceConfig, now: Date = Date()) -> TimeInterval? {
    guard loadError(from: service.dataFilePath) == nil,
          let result = loadGenericUsage(file: service.dataFileName), !result.items.isEmpty else {
        return nil
    }
    let candidates = result.items.compactMap { item in
        item.resetsSec > 0 ? now.timeIntervalSince1970 + TimeInterval(item.resetsSec) : nil
    }
    return candidates.min()
}

func sortValueForCopilot(now: Date = Date()) -> TimeInterval? {
    guard loadError(from: copilotDataPath) == nil,
          let cp = loadCopilotUsage(),
          let reset = parseCopilotResetDate(cp.data.resetDate),
          reset >= now else { return nil }
    return reset.timeIntervalSince1970
}

func sortValueForService(_ service: ServiceConfig, now: Date = Date()) -> TimeInterval? {
    switch service.key {
    case "copilot":
        return sortValueForCopilot(now: now)
    case "codex":
        return sortValueForCodex(now: now)
    default:
        return sortValueForGenericService(service, now: now)
    }
}

// MARK: - Refresh

func triggerRefresh(for plan: PlanConfig) {
    runScriptAsync(plan.cliCommand)
}

func triggerAllRefreshes() {
    for plan in plans { triggerRefresh(for: plan) }
}

func triggerAllServiceRefreshes() {
    let command = services
        .map { shellQuote($0.fetchScriptPath) }
        .joined(separator: "\n")
    runScriptAsync("\(opencliRecoveryEnv)\n\(command)")
}

// MARK: - Formatting

func fmtCountdown(_ seconds: Int) -> String {
    if seconds <= 0 { return "now" }
    let h = seconds / 3600
    let m = (seconds % 3600) / 60
    if h > 0 { return "\(h)h \(m)m" }
    return "\(m)m"
}

func fmtTime(_ epoch: TimeInterval) -> String {
    guard epoch > 0 else { return "--:--" }
    let date = Date(timeIntervalSince1970: epoch)
    let df = DateFormatter()
    df.dateFormat = "HH:mm"
    return df.string(from: date)
}

/// Wall-clock reset time as "MM/DD HH:mm" (zero-padded, mono-aligned).
func fmtResetWallClock(_ epoch: TimeInterval) -> String {
    guard epoch > 0 else { return "" }
    let date = Date(timeIntervalSince1970: epoch)
    let df = DateFormatter()
    df.dateFormat = "MM/dd HH:mm"
    return df.string(from: date)
}

/// Convenience for services exposing only "seconds until reset".
func fmtResetWallClockFromSec(_ secs: Int) -> String {
    guard secs > 0 else { return "" }
    return fmtResetWallClock(Date().timeIntervalSince1970 + Double(secs))
}

/// Parse Codex page reset strings into a wall-clock "MM/dd HH:mm" string.
/// Handles relative days ("今天 17:30", "明天 09:00", "週一 00:00"), Chinese
/// full dates ("2026年5月24日 下午10:57"), year-less dates ("5月24日 上午5:50",
/// "5/3 17:30") and bare times ("下午12:06" → nearest future occurrence).
/// Codex renders a 12-hour clock, so 上午/下午 (AM/PM) is folded to 24-hour.
/// Returns the original string when no recognised pattern matches.
func fmtCodexResetWallClock(_ raw: String) -> String {
    let s = raw.trimmingCharacters(in: .whitespaces)
    guard !s.isEmpty else { return "" }

    let cal = Calendar.current
    let now = Date()
    let lower = s.lowercased()

    // Pull a HH:mm out of anywhere in the string. hadTime stays false when no
    // clock component is present, so we never fabricate a 00:00 reset.
    var hour = 0, minute = 0, hadTime = false
    if let re = try? NSRegularExpression(pattern: "(\\d{1,2}):(\\d{2})"),
       let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
       m.numberOfRanges >= 3,
       let hr = Range(m.range(at: 1), in: s),
       let mr = Range(m.range(at: 2), in: s) {
        hour = Int(s[hr]) ?? 0
        minute = Int(s[mr]) ?? 0
        hadTime = true
    }

    // Codex renders a 12-hour clock — fold 上午/下午 (or AM/PM) into 24-hour.
    // 下午12:xx stays 12 (noon); 上午12:xx becomes 0 (midnight).
    if s.contains("下午") || s.contains("晚上") || lower.contains("pm") {
        if hour < 12 { hour += 12 }
    } else if s.contains("上午") || s.contains("凌晨") || lower.contains("am") {
        if hour == 12 { hour = 0 }
    }

    // Assemble "MM/dd HH:mm" for an explicit calendar date.
    func wall(year: Int, month: Int, day: Int) -> String? {
        var comps = DateComponents()
        comps.year = year; comps.month = month; comps.day = day
        comps.hour = hour; comps.minute = minute
        return cal.date(from: comps).map { fmtResetWallClock($0.timeIntervalSince1970) }
    }

    // Relative day: 今天 / 明天 / 後天 / weekday name.
    var dayOffset: Int? = nil
    if s.contains("今") || lower.contains("today") {
        dayOffset = 0
    } else if s.contains("明") || lower.contains("tomorrow") {
        dayOffset = 1
    } else if s.contains("後天") || s.contains("后天") {
        dayOffset = 2
    } else {
        let weekdays: [(String, Int)] = [
            ("週日", 1), ("周日", 1), ("Sun", 1),
            ("週一", 2), ("周一", 2), ("Mon", 2),
            ("週二", 3), ("周二", 3), ("Tue", 3),
            ("週三", 4), ("周三", 4), ("Wed", 4),
            ("週四", 5), ("周四", 5), ("Thu", 5),
            ("週五", 6), ("周五", 6), ("Fri", 6),
            ("週六", 7), ("周六", 7), ("Sat", 7),
        ]
        for (kw, target) in weekdays where s.contains(kw) {
            let today = cal.component(.weekday, from: now)
            var delta = target - today
            if delta <= 0 { delta += 7 }
            dayOffset = delta
            break
        }
    }
    if let off = dayOffset,
       let day = cal.date(byAdding: .day, value: off, to: now) {
        let c = cal.dateComponents([.year, .month, .day], from: day)
        if let y = c.year, let mo = c.month, let d = c.day,
           let out = wall(year: y, month: mo, day: d) {
            return out
        }
    }

    // Chinese full date: "2026年5月24日".
    if let re = try? NSRegularExpression(pattern: "(\\d{4})年(\\d{1,2})月(\\d{1,2})日"),
       let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
       m.numberOfRanges >= 4,
       let yr = Range(m.range(at: 1), in: s),
       let mr = Range(m.range(at: 2), in: s),
       let dr = Range(m.range(at: 3), in: s),
       let out = wall(year: Int(s[yr]) ?? 0, month: Int(s[mr]) ?? 0, day: Int(s[dr]) ?? 0) {
        return out
    }

    // Year-less date — Chinese "5月24日" or slash "5/3". Use the current year,
    // or next year when that date has already passed.
    var ymonth: Int? = nil, yday: Int? = nil
    if let re = try? NSRegularExpression(pattern: "(\\d{1,2})月(\\d{1,2})日"),
       let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
       m.numberOfRanges >= 3,
       let mr = Range(m.range(at: 1), in: s),
       let dr = Range(m.range(at: 2), in: s) {
        ymonth = Int(s[mr]); yday = Int(s[dr])
    } else if let re = try? NSRegularExpression(pattern: "(\\d{1,2})/(\\d{1,2})"),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
              m.numberOfRanges >= 3,
              let mr = Range(m.range(at: 1), in: s),
              let dr = Range(m.range(at: 2), in: s) {
        ymonth = Int(s[mr]); yday = Int(s[dr])
    }
    if let mo = ymonth, let dd = yday {
        let curYear = cal.component(.year, from: now)
        for yearOffset in [0, 1] {
            var comps = DateComponents()
            comps.year = curYear + yearOffset
            comps.month = mo; comps.day = dd
            comps.hour = hour; comps.minute = minute
            if let d = cal.date(from: comps), d >= now {
                return fmtResetWallClock(d.timeIntervalSince1970)
            }
        }
    }

    // Bare time, no date (e.g. 5h tier "下午12:06") — nearest future occurrence.
    if hadTime {
        var c = cal.dateComponents([.year, .month, .day], from: now)
        c.hour = hour; c.minute = minute
        if let today = cal.date(from: c) {
            let target = today >= now
                ? today
                : (cal.date(byAdding: .day, value: 1, to: today) ?? today)
            return fmtResetWallClock(target.timeIntervalSince1970)
        }
    }

    return s
}

/// GitHub billing resets at midnight Pacific Time (America/Los_Angeles).
func parseCopilotResetDate(_ resetDate: String) -> Date? {
    let s = resetDate.trimmingCharacters(in: .whitespaces)
    guard !s.isEmpty else { return nil }
    let inFmt = DateFormatter()
    inFmt.locale = Locale(identifier: "en_US_POSIX")
    inFmt.timeZone = TimeZone(identifier: "America/Los_Angeles")
    inFmt.isLenient = false
    for pat in ["MMM d, yyyy", "MMM dd, yyyy", "MMMM d, yyyy"] {
        inFmt.dateFormat = pat
        if let d = inFmt.date(from: s) { return d }
    }
    return nil
}

/// Parse Copilot's "May 12, 2026" reset_date into local "MM/dd HH:mm".
func fmtCopilotResetWallClock(_ resetDate: String) -> String {
    guard let date = parseCopilotResetDate(resetDate) else { return resetDate }
    return fmtResetWallClock(date.timeIntervalSince1970)
}

func copilotResetDays(_ resetDate: String, now: Date = Date(), fallback: Int) -> Int {
    guard let date = parseCopilotResetDate(resetDate), date >= now else { return fallback }
    return Int(date.timeIntervalSince(now) / 86400)
}

// MARK: - Color Helpers

func colorForRemaining(_ pct: Double) -> NSColor {
    if pct <= 20 { return NSColor(calibratedRed: 1.0, green: 0.35, blue: 0.35, alpha: 1.0) }
    if pct <= 50 { return NSColor(calibratedRed: 1.0, green: 0.75, blue: 0.3, alpha: 1.0) }
    return NSColor(calibratedRed: 0.3, green: 0.9, blue: 0.5, alpha: 1.0)
}

func colorForUsed(_ pct: Double) -> NSColor {
    if pct >= 80 { return NSColor(calibratedRed: 1.0, green: 0.35, blue: 0.35, alpha: 1.0) }
    if pct >= 50 { return NSColor(calibratedRed: 1.0, green: 0.75, blue: 0.3, alpha: 1.0) }
    return NSColor(calibratedRed: 0.3, green: 0.9, blue: 0.5, alpha: 1.0)
}

let planColors: [String: NSColor] = [
    "max":  NSColor(calibratedRed: 0.55, green: 0.78, blue: 1.0, alpha: 1.0),
    "pro":  NSColor(calibratedRed: 0.7, green: 0.55, blue: 1.0, alpha: 1.0),
    "team": NSColor(calibratedRed: 1.0, green: 0.7, blue: 0.4, alpha: 1.0),
]

// MARK: - Progress Bar

func drawProgressBar(in parent: NSView, frame: NSRect, percentage: Double, barColor: NSColor) {
    let track = NSView(frame: frame)
    track.wantsLayer = true
    track.layer?.backgroundColor = NSColor(white: 0.2, alpha: 1).cgColor
    track.layer?.cornerRadius = frame.height / 2
    parent.addSubview(track)

    let fillWidth = max(0, min(frame.width, frame.width * CGFloat(percentage / 100.0)))
    if fillWidth > 0 {
        let fill = NSView(frame: NSRect(x: frame.origin.x, y: frame.origin.y, width: fillWidth, height: frame.height))
        fill.wantsLayer = true
        fill.layer?.backgroundColor = barColor.cgColor
        fill.layer?.cornerRadius = frame.height / 2
        parent.addSubview(fill)
    }
}

// MARK: - Hover Button

class HoverButton: NSButton {
    private var trackingArea: NSTrackingArea?

    override var mouseDownCanMoveWindow: Bool { false }

    // Accept clicks even when app/window is not active (critical for .accessory policy)
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = frame.height / 2
        isBordered = false
        bezelStyle = .inline
    }

    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = trackingArea { removeTrackingArea(t) }
        trackingArea = NSTrackingArea(rect: bounds,
                                      options: [.mouseEnteredAndExited, .activeAlways],
                                      owner: self, userInfo: nil)
        addTrackingArea(trackingArea!)
    }

    override func mouseDown(with event: NSEvent) {
        NSLog("HoverButton mouseDown: \(title)")
        layer?.backgroundColor = NSColor(white: 0.5, alpha: 0.7).cgColor
        super.mouseDown(with: event)
        NSLog("HoverButton mouseDown finished: \(title)")
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    override func mouseEntered(with event: NSEvent) {
        NSCursor.pointingHand.push()
        layer?.backgroundColor = NSColor(white: 0.35, alpha: 0.6).cgColor
        contentTintColor = .white
    }

    override func mouseExited(with event: NSEvent) {
        NSCursor.pop()
        layer?.backgroundColor = NSColor.clear.cgColor
        contentTintColor = NSColor(white: 0.45, alpha: 1)
    }
}

// MARK: - Value Link Button

class UsageLinkButton: NSButton {
    var destinationURL: String?

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        isBordered = false
        bezelStyle = .inline
        setButtonType(.momentaryPushIn)
        alignment = .left
        imagePosition = .noImage
        focusRingType = .none
        font = NSFont.systemFont(ofSize: 12)
        lineBreakMode = .byTruncatingTail
        isContinuous = true
        target = nil
        toolTip = nil
        isEnabled = true
        resetCursorRects()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }
}

// MARK: - Draggable Window

class DraggableWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func mouseUp(with event: NSEvent) {
        let loc = event.locationInWindow
        let hitView = self.contentView?.hitTest(loc)

        let delegate = NSApp.delegate as? AppDelegate
        if delegate?.isCollapsed == true {
            delegate?.toggleCollapse()
            return
        }
        // Click on empty background collapses the window. The background is the
        // scroll document view (delegate.contentView) — the window's own
        // contentView is now the NSScrollView, which hit-testing never returns.
        if let docView = delegate?.contentView, hitView === docView {
            delegate?.toggleCollapse()
            return
        }
        super.mouseUp(with: event)
    }
}

// MARK: - App Delegate

class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var window: DraggableWindow!
    var scrollView: NSScrollView!     // window.contentView; clips + scrolls
    var contentView: NSView!          // scrollView.documentView; all drawing lands here
    var refreshTimer: Timer?
    var dataRefreshTimer: Timer?
    var keepAliveTimer: Timer?
    var isRefreshing = false
    var isCollapsed = false
    var refreshingServices: Set<String> = []
    var autoRefreshMinutes = normalizedAutoRefreshMinutes(
        UserDefaults.standard.object(forKey: autoRefreshDefaultsKey) as? Int ?? 15
    )
    var windowWidth: CGFloat = 720
    var windowHeight: CGFloat = 540   // visible window — capped at the screen
    var contentHeight: CGFloat = 540  // full document height — may exceed the window
    var didInitialScroll = false
    let collapsedSize: CGFloat = 44
    let minWindowWidth: CGFloat = 560
    let maxWindowWidth: CGFloat = 900
    var layoutDepth = 0

    // MARK: - Smart-rebuild state
    //
    // rebuildUI() runs on a 3s timer but most ticks have nothing new to show:
    // JSON files change on the configurable Auto schedule, and countdowns advance by the
    // minute. We gate rebuilds on a data signature + a countdown tick interval.
    //
    // TODO (human): pick a cadence for countdown refresh when data is unchanged.
    //   Trade-off: smaller = smoother visuals, larger = less CPU / longer battery.
    //   Reasonable values: 3 (current), 15 (recommended), 30, 60.
    let countdownTickInterval: TimeInterval = 300
    var lastDataSignature: Int = 0
    var lastRebuildAt: Date = .distantPast
    let isPreviewMode = ProcessInfo.processInfo.environment["SHOW_LLM_USAGE_PREVIEW"] == "1"

    func applicationDidFinishLaunching(_ notification: Notification) {
        let screenFrame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let originX = screenFrame.maxX - windowWidth - 20
        let originY = screenFrame.maxY - windowHeight - 20
        let frame = NSRect(x: originX, y: originY, width: windowWidth, height: windowHeight)

        window = DraggableWindow(
            contentRect: frame,
            styleMask: [.borderless, .resizable],
            backing: .buffered,
            defer: false
        )
        window.level = .floating
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.isMovableByWindowBackground = true
        window.minSize = NSSize(width: minWindowWidth, height: 200)
        window.maxSize = NSSize(width: maxWindowWidth, height: 2000)
        window.delegate = self

        // contentView is the scroll document — sized to the full content height,
        // which may exceed the (screen-capped) window. The scroll view clips it.
        contentView = NSView(frame: NSRect(x: 0, y: 0, width: windowWidth, height: windowHeight))
        contentView.wantsLayer = true
        contentView.layer?.backgroundColor = NSColor(white: 0.08, alpha: 0.92).cgColor

        scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: windowWidth, height: windowHeight))
        scrollView.wantsLayer = true
        scrollView.layer?.cornerRadius = 14
        scrollView.layer?.masksToBounds = true
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.scrollerStyle = .overlay        // does not steal content width
        scrollView.autohidesScrollers = true
        scrollView.documentView = contentView

        window.contentView = scrollView
        rebuildUI()
        window.makeKeyAndOrderFront(nil)
        if isPreviewMode {
            window.setFrameOrigin(NSPoint(x: 40, y: 80))
            NSApp.activate(ignoringOtherApps: true)
        }

        // Tick every 3 seconds, but only rebuild when data changed or countdown stale
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
            self?.maybeRebuildUI()
        }

        if !isPreviewMode {
            // On startup: refresh all services
            triggerAllRefreshes()
            triggerAllServiceRefreshes()

            // User-selectable automatic refresh cadence.
            scheduleNextDataRefresh()

            // Keep-alive pinger: defeats the opencli extension's ~30s idle-close so
            // auto-refresh cycles reuse the existing automation window (no pop).
            keepAliveTimer = Timer.scheduledTimer(withTimeInterval: 20.0, repeats: true) { _ in
                // Every opencli call here is timeout-bounded. When the browser
                // channel wedges these commands block forever, and an unbounded
                // ping would sit on the shared lock past the 60s stale-reclaim
                // window — long enough for a fetcher to take the lock and for
                // this script's EXIT trap to then delete *the fetcher's* lock.
                runScriptAsync("""
                  LOCK=/tmp/opencli-fetch.lock.d
                  mkdir "$LOCK" 2>/dev/null || exit 0
                  trap 'rmdir "$LOCK" 2>/dev/null' EXIT
                  T=$(command -v timeout || command -v gtimeout || true)
                  if [ -n "$T" ]; then oc() { "$T" 10 opencli "$@"; }
                  else oc() { opencli "$@"; }; fi
                  url=$(oc browser default get url 2>/dev/null | head -1 | tr -d '[:space:]')
                  case "$url" in http*) oc browser default eval '1' >/dev/null 2>&1 ;; esac
                """)
            }
        }
    }

    func scheduleNextDataRefresh() {
        dataRefreshTimer?.invalidate()
        dataRefreshTimer = nil
        guard let interval = autoRefreshInterval(for: autoRefreshMinutes) else { return }

        dataRefreshTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            self?.triggerDataRefresh()
            self?.scheduleNextDataRefresh()
        }
    }

    @objc func autoRefreshChanged(_ sender: NSPopUpButton) {
        let selected = normalizedAutoRefreshMinutes(sender.selectedItem?.tag ?? 15)
        guard selected != autoRefreshMinutes else { return }
        autoRefreshMinutes = selected
        UserDefaults.standard.set(selected, forKey: autoRefreshDefaultsKey)
        scheduleNextDataRefresh()
        rebuildUI()
    }

    /// Hash of all watched JSON file mtimes plus volatile UI state.
    /// Used to skip rebuilds when nothing has actually changed.
    func currentDataSignature() -> Int {
        var hasher = Hasher()
        for plan in plans {
            let path = "\(appRoot)/.data/claude-rate-limits-\(plan.key).json"
            if let attrs = try? FileManager.default.attributesOfItem(atPath: path),
               let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 {
                hasher.combine(mtime)
            }
        }
        for service in services {
            if let attrs = try? FileManager.default.attributesOfItem(atPath: service.dataFilePath),
               let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 {
                hasher.combine(mtime)
            }
        }
        hasher.combine(refreshingServices)
        hasher.combine(isRefreshing)
        hasher.combine(isCollapsed)
        return hasher.finalize()
    }

    /// Skip rebuild when nothing changed AND last rebuild is fresh enough.
    /// Forces rebuild every `countdownTickInterval` seconds so countdowns advance.
    func maybeRebuildUI() {
        let sig = currentDataSignature()
        let elapsed = Date().timeIntervalSince(lastRebuildAt)
        if sig != lastDataSignature || elapsed >= countdownTickInterval {
            lastDataSignature = sig
            lastRebuildAt = Date()
            rebuildUI()
        }
    }

    func beginRefresh(duration: TimeInterval, perform: () -> Void) {
        guard !isRefreshing else { return }
        isRefreshing = true
        rebuildUI()

        perform()

        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            self?.isRefreshing = false
            self?.rebuildUI()
        }
    }

    func flashAllPlans() {
        for plan in plans {
            flashRefreshing(key: plan.key, duration: 6)
        }
    }

    func flashAllServices() {
        for service in services {
            flashRefreshing(key: service.key, duration: service.refreshDuration)
        }
    }

    func triggerDataRefresh() {
        beginRefresh(duration: 30) {
            triggerAllRefreshes()
            triggerAllServiceRefreshes()
            flashAllPlans()
            flashAllServices()
        }
    }

    @objc func closeApp() {
        NSLog("closeApp triggered")
        NSApp.terminate(nil)
    }
    @objc func refreshNow() {
        NSLog("refreshNow triggered")
        triggerDataRefresh()
    }

    @objc func refreshPlansNow() {
        NSLog("refreshPlansNow triggered")
        beginRefresh(duration: 10) {
            triggerAllRefreshes()
            flashAllPlans()
        }
    }

    @objc func refreshServicesNow() {
        NSLog("refreshServicesNow triggered")
        beginRefresh(duration: 30) {
            triggerAllServiceRefreshes()
            flashAllServices()
        }
    }

    // MARK: - Per-service refresh actions
    //
    // Spinner durations are approximate UI hints: Claude plans wait for a
    // tmux CLI roundtrip, opencli-based services take longer due to browser
    // automation, and direct API services usually finish faster.

    @objc func refreshPlanAction(_ sender: NSButton) {
        let plan = plans[sender.tag]
        triggerRefresh(for: plan)
        flashRefreshing(key: plan.key, duration: 6)
    }

    @objc func refreshServiceAction(_ sender: NSButton) {
        let service = services[sender.tag]
        triggerServiceRefresh(service)
        flashRefreshing(key: service.key, duration: service.refreshDuration)
    }

    @objc func openUsageDashboard(_ sender: UsageLinkButton) {
        guard let raw = sender.destinationURL,
              let url = URL(string: raw) else { return }
        NSWorkspace.shared.open(url)
    }

    func toggleCollapse() {
        isCollapsed.toggle()
        let frame = window.frame

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.25
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)

            if isCollapsed {
                // Collapse: anchor top-right corner
                let newFrame = NSRect(
                    x: frame.maxX - collapsedSize,
                    y: frame.maxY - collapsedSize,
                    width: collapsedSize,
                    height: collapsedSize
                )
                window.animator().setFrame(newFrame, display: true)
            } else {
                // Expand: anchor top-right corner, re-show the document top
                didInitialScroll = false
                let newFrame = NSRect(
                    x: frame.maxX - windowWidth,
                    y: frame.maxY - windowHeight,
                    width: windowWidth,
                    height: windowHeight
                )
                window.animator().setFrame(newFrame, display: true)
            }
        }, completionHandler: {
            self.rebuildUI()
        })
    }

    func buildCollapsedUI() {
        for sub in contentView.subviews { sub.removeFromSuperview() }

        // Document matches the clip exactly — no scrolling in the collapsed dot.
        contentView.frame = NSRect(x: 0, y: 0, width: collapsedSize, height: collapsedSize)
        scrollView.layer?.cornerRadius = collapsedSize / 2

        // Find worst usage across all services for color indicator
        var worstRemain = 100.0
        for plan in plans {
            if let d = loadRateLimits(for: plan.key) {
                worstRemain = min(worstRemain, max(0, 100 - d.fiveHourUsed))
                worstRemain = min(worstRemain, max(0, 100 - d.sevenDayUsed))
            }
        }

        let dotSize: CGFloat = 20
        let dotOrigin = (collapsedSize - dotSize) / 2
        let dot = NSView(frame: NSRect(x: dotOrigin, y: dotOrigin, width: dotSize, height: dotSize))
        dot.wantsLayer = true
        dot.layer?.cornerRadius = dotSize / 2
        dot.layer?.backgroundColor = colorForRemaining(worstRemain).cgColor
        contentView.addSubview(dot)
    }

    func label(_ text: String, size: CGFloat, bold: Bool = false, mono: Bool = false,
               color: NSColor = .white, frame: NSRect) -> NSTextField {
        let l = NSTextField(frame: frame)
        l.stringValue = text
        l.isEditable = false
        l.isBordered = false
        l.drawsBackground = false
        l.textColor = color
        if mono {
            l.font = NSFont.monospacedSystemFont(ofSize: size, weight: bold ? .bold : .regular)
        } else {
            l.font = bold ? NSFont.systemFont(ofSize: size, weight: .semibold)
                          : NSFont.systemFont(ofSize: size, weight: .regular)
        }
        l.lineBreakMode = .byTruncatingTail
        return l
    }

    @discardableResult
    func valueLine(_ text: String, size: CGFloat, bold: Bool = false, mono: Bool = false,
                  color: NSColor = .white, frame: NSRect,
                  link: String?) -> NSView {
        guard let linkStr = link, let _ = URL(string: linkStr) else {
            return label(text, size: size, bold: bold, mono: mono, color: color, frame: frame)
        }

        let btn = UsageLinkButton(frame: frame)
        btn.destinationURL = linkStr
        btn.target = self
        btn.action = #selector(openUsageDashboard(_:))
        btn.toolTip = linkStr

        let font: NSFont
        if mono {
            font = NSFont.monospacedSystemFont(ofSize: size, weight: bold ? .bold : .regular)
        } else {
            font = bold ? NSFont.systemFont(ofSize: size, weight: .semibold)
                        : NSFont.systemFont(ofSize: size, weight: .regular)
        }
        btn.font = font

        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .underlineColor: color,
        ]
        btn.attributedTitle = NSAttributedString(string: text, attributes: attrs)
        return btn
    }

    func separator(at y: CGFloat, x: CGFloat = 16, width: CGFloat = -1) {
        let w = width > 0 ? width : (windowWidth - 32)
        let line = NSView(frame: NSRect(x: x, y: y, width: w, height: 1))
        line.wantsLayer = true
        line.layer?.backgroundColor = NSColor(white: 0.25, alpha: 0.5).cgColor
        contentView.addSubview(line)
    }

    // MARK: - Per-service refresh button

    func headerTextWidth(_ text: String, size: CGFloat, bold: Bool) -> CGFloat {
        let font: NSFont = bold
            ? NSFont.systemFont(ofSize: size, weight: .semibold)
            : NSFont.systemFont(ofSize: size, weight: .regular)
        return NSAttributedString(string: text, attributes: [.font: font]).size().width
    }

    @discardableResult
    func addTopRefreshButton(title: String, frame: NSRect,
                             action: Selector, toolTip: String) -> HoverButton {
        let btn = HoverButton(frame: frame)
        btn.title = title
        btn.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        btn.contentTintColor = NSColor(white: isRefreshing ? 0.32 : 0.45, alpha: 1)
        btn.isEnabled = !isRefreshing
        btn.target = self
        btn.action = action
        btn.toolTip = toolTip
        contentView.addSubview(btn)
        return btn
    }

    func addAutoRefreshPopup(frame: NSRect) {
        let popup = NSPopUpButton(frame: frame, pullsDown: false)
        popup.controlSize = .small
        popup.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        popup.bezelStyle = .rounded
        popup.addItems(withTitles: autoRefreshMinuteOptions.map { autoRefreshTitle(for: $0) })
        for (idx, minutes) in autoRefreshMinuteOptions.enumerated() {
            popup.item(at: idx)?.tag = minutes
        }
        popup.selectItem(withTag: autoRefreshMinutes)
        popup.target = self
        popup.action = #selector(autoRefreshChanged(_:))
        popup.toolTip = "Automatic refresh interval"
        contentView.addSubview(popup)
    }

    @discardableResult
    func addServiceRefreshButton(afterName name: String, headerY y: CGFloat,
                                 pad: CGFloat, key: String,
                                 tag: Int, action: Selector) -> HoverButton {
        let textW = headerTextWidth(name, size: 13, bold: true)
        let btnSize: CGFloat = 18
        let x = pad + textW + 6
        let btn = HoverButton(frame: NSRect(x: x, y: y - 1, width: btnSize, height: btnSize))
        let busy = refreshingServices.contains(key)
        btn.title = busy ? "\u{00B7}\u{00B7}\u{00B7}" : "\u{21BB}"
        btn.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        btn.contentTintColor = NSColor(white: busy ? 0.65 : 0.45, alpha: 1)
        btn.isEnabled = !busy
        btn.target = self
        btn.tag = tag
        btn.action = action
        contentView.addSubview(btn)
        return btn
    }

    func flashRefreshing(key: String, duration: TimeInterval) {
        guard !refreshingServices.contains(key) else { return }
        refreshingServices.insert(key)
        rebuildUI()
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            self?.refreshingServices.remove(key)
            self?.rebuildUI()
        }
    }

    // MARK: - Draw service sections, returns new Y position

    func drawCopilotSection(startY: CGFloat, pad: CGFloat, w: CGFloat) -> CGFloat {
        var y = startY
        let fetchError = loadError(from: copilotDataPath)

        let copilotColor = NSColor(calibratedRed: 0.3, green: 0.85, blue: 0.7, alpha: 1.0)
        let copilotHeader = label("Copilot", size: 13, bold: true, color: copilotColor,
                                  frame: NSRect(x: pad, y: y, width: w * 0.4, height: 17))
        contentView.addSubview(copilotHeader)

        addServiceRefreshButton(afterName: "Copilot", headerY: y, pad: pad,
                                key: "copilot", tag: serviceIndex("copilot"),
                                action: #selector(refreshServiceAction(_:)))

        if let err = fetchError {
            let errLbl = label(compactFetchError(err), size: 9, color: NSColor(calibratedRed: 1.0, green: 0.6, blue: 0.3, alpha: 0.9),
                               frame: NSRect(x: pad + w * 0.4, y: y + 1, width: w * 0.6, height: 15))
            errLbl.alignment = .right
            errLbl.toolTip = err
            contentView.addSubview(errLbl)
        }

        if let result = loadCopilotUsage() {
            let cp = result.data
            let ageStr = result.age != nil ? "Pro+ · \(result.age!)" : "Pro+"
            if fetchError == nil {
                let proPlus = label(ageStr, size: 10, color: NSColor(white: 0.5, alpha: 1),
                                    frame: NSRect(x: pad + w * 0.4, y: y + 1, width: w * 0.6, height: 15))
                proPlus.alignment = .right
                contentView.addSubview(proPlus)
            }
            y -= 24

            let remain = max(0, 100 - cp.usedPercentage)
            let pctColor = colorForRemaining(Double(remain))

            let copilotWall = fmtCopilotResetWallClock(cp.resetDate)
            let resetDays = copilotResetDays(cp.resetDate, fallback: cp.resetDays)
            let usageLine = valueLine(
                String(format: "PRU  %d/%d used  ↻%dd  %@", cp.used, cp.total, resetDays, copilotWall),
                size: 10, mono: true, color: pctColor,
                frame: NSRect(x: pad, y: y, width: w, height: 14),
                link: serviceDashboardURL("copilot"))
            contentView.addSubview(usageLine)
            y -= 7

            drawProgressBar(in: contentView,
                            frame: NSRect(x: pad, y: y, width: w, height: 4),
                            percentage: Double(cp.usedPercentage),
                            barColor: colorForUsed(Double(cp.usedPercentage)))
            y -= 14
        } else {
            if fetchError == nil {
                let noData = label("no data", size: 10, color: NSColor(white: 0.5, alpha: 1),
                                   frame: NSRect(x: pad + w * 0.4, y: y + 1, width: w * 0.6, height: 15))
                noData.alignment = .right
                contentView.addSubview(noData)
            }
            y -= 22
        }
        return y
    }

    func drawCodexSection(startY: CGFloat, pad: CGFloat, w: CGFloat) -> CGFloat {
        var y = startY
        let fetchError = loadError(from: codexDataPath)

        let codexColor = NSColor(calibratedRed: 0.9, green: 0.5, blue: 0.9, alpha: 1.0)
        let codexHeader = label("Codex", size: 13, bold: true, color: codexColor,
                                frame: NSRect(x: pad, y: y, width: w * 0.4, height: 17))
        contentView.addSubview(codexHeader)

        addServiceRefreshButton(afterName: "Codex", headerY: y, pad: pad,
                                key: "codex", tag: serviceIndex("codex"),
                                action: #selector(refreshServiceAction(_:)))

        if let err = fetchError {
            let errLbl = label(compactFetchError(err), size: 9, color: NSColor(calibratedRed: 1.0, green: 0.6, blue: 0.3, alpha: 0.9),
                               frame: NSRect(x: pad + w * 0.4, y: y + 1, width: w * 0.6, height: 15))
            errLbl.alignment = .right
            errLbl.toolTip = err
            contentView.addSubview(errLbl)
        }

        if let result = loadCodexUsage(), !result.items.isEmpty {
            let items = result.items
            let ageStr = result.age != nil ? "Pro · \(result.age!)" : "Pro"
            if fetchError == nil {
                let proLabel = label(ageStr, size: 10, color: NSColor(white: 0.5, alpha: 1),
                                     frame: NSRect(x: pad + w * 0.4, y: y + 1, width: w * 0.6, height: 15))
                proLabel.alignment = .right
                contentView.addSubview(proLabel)
            }
            y -= 22

            // Rate-limit rows (5h / weekly / Spark). Credits + review are compact extras.
            // OpenAI Pro agentic pool may omit 5h (secondary_window=null) — only show what API returns.
            func isCodexCredit(_ label: String) -> Bool {
                label.contains("積分") || label.lowercased().contains("credit")
            }
            func isCodexReview(_ label: String) -> Bool {
                label.contains("審查") || label.lowercased().contains("review")
            }
            let mainItems = items.filter { !isCodexCredit($0.label) && !isCodexReview($0.label) }
            let creditItems = items.filter { isCodexCredit($0.label) }
            let extraItems = items.filter { isCodexReview($0.label) }

            for item in mainItems {
                let pctColor = colorForRemaining(Double(item.remaining))
                let resetStr = (item.resetsAt ?? "").isEmpty
                    ? ""
                    : fmtCodexResetWallClock(item.resetsAt ?? "")
                let line = valueLine(
                    String(format: "%@  %d%% left  ↻%@", shortCodexLabel(item.label), item.remaining, resetStr),
                    size: 10, mono: true, color: pctColor,
                    frame: NSRect(x: pad, y: y, width: w, height: 14),
                    link: serviceDashboardURL("codex"))
                contentView.addSubview(line)
                y -= 7
                drawProgressBar(in: contentView,
                                frame: NSRect(x: pad, y: y, width: w, height: 4),
                                percentage: Double(100 - item.remaining),
                                barColor: colorForUsed(Double(100 - item.remaining)))
                y -= 16
            }

            // Credits balance (absolute points, not a % quota window)
            if !creditItems.isEmpty {
                // Prefer top-level credits from JSON when present; else remaining field.
                var creditText = creditItems.map { "Credits \($0.remaining)" }.joined(separator: "  ")
                if let json = jsonCache.load(codexDataPath),
                   let bal = json["credits"] as? Double {
                    creditText = String(format: "Credits  %.0f", bal)
                } else if let json = jsonCache.load(codexDataPath),
                          let bal = json["credits"] as? Int {
                    creditText = "Credits  \(bal)"
                }
                let creditLine = valueLine(creditText, size: 9, mono: true,
                                          color: NSColor(white: 0.55, alpha: 1),
                                          frame: NSRect(x: pad, y: y, width: w, height: 12),
                                          link: serviceDashboardURL("codex"))
                contentView.addSubview(creditLine)
                y -= 14
            }

            // Compact line for Review (if any)
            if !extraItems.isEmpty {
                let extraStr = extraItems.map { "\(shortCodexLabel($0.label)):\($0.remaining)%" }.joined(separator: "  ")
                let extraLine = valueLine(extraStr, size: 9, mono: true,
                                         color: NSColor(white: 0.5, alpha: 1),
                                         frame: NSRect(x: pad, y: y, width: w, height: 12),
                                         link: serviceDashboardURL("codex"))
                contentView.addSubview(extraLine)
                y -= 14
            }
        } else {
            if fetchError == nil {
                let noData = label("no data", size: 10, color: NSColor(white: 0.5, alpha: 1),
                                   frame: NSRect(x: pad + w * 0.4, y: y + 1, width: w * 0.6, height: 15))
                noData.alignment = .right
                contentView.addSubview(noData)
            }
            y -= 22
        }
        return y
    }

    // MARK: - Draw one plan section, returns new Y position

    func drawPlan(_ plan: PlanConfig, data: RateLimitData?, startY: CGFloat, pad: CGFloat, w: CGFloat) -> CGFloat {
        var y = startY
        let nameColor = planColors[plan.key] ?? .white
        let dimColor = NSColor(white: 0.5, alpha: 1)
        let now = Date().timeIntervalSince1970

        // Plan header
        let header = label(plan.name, size: 13, bold: true, color: nameColor,
                           frame: NSRect(x: pad, y: y, width: w * 0.4, height: 17))
        contentView.addSubview(header)

        let planTag = plans.firstIndex { $0.key == plan.key } ?? 0
        addServiceRefreshButton(afterName: plan.name, headerY: y, pad: pad,
                                key: plan.key, tag: planTag,
                                action: #selector(refreshPlanAction(_:)))

        guard let d = data, d.fiveHourResetsAt > 0 else {
            let noData = label("no data", size: 10, color: dimColor,
                               frame: NSRect(x: pad + w * 0.4, y: y + 1, width: w * 0.6, height: 15))
            noData.alignment = .right
            contentView.addSubview(noData)
            y -= 22
            return y
        }

        // Model name (right aligned on header line). Flag when 5h reset is
        // already past — snapshot is stuck (common after team hard-limit:
        // statusline omits rate_limits so the file never unsticks from 100%).
        var shortModel = d.model
        if let range = shortModel.range(of: " (") {
            shortModel = String(shortModel[shortModel.startIndex..<range.lowerBound])
        }
        let fiveHourPast = d.fiveHourResetsAt > 0 && d.fiveHourResetsAt < now - 60
        let headerRight: String
        if fiveHourPast {
            headerRight = "⚠ stale · refresh"
        } else {
            headerRight = shortModel
        }
        let headerRightColor = fiveHourPast
            ? NSColor(calibratedRed: 1.0, green: 0.55, blue: 0.3, alpha: 0.95)
            : dimColor
        let modelLbl = label(headerRight, size: 10, color: headerRightColor,
                             frame: NSRect(x: pad + w * 0.4, y: y + 1, width: w * 0.6, height: 15))
        modelLbl.alignment = .right
        contentView.addSubview(modelLbl)
        y -= 24

        // 5-hour block
        let remain5h = max(0, 100 - d.fiveHourUsed)
        let secs5h = max(0, Int(d.fiveHourResetsAt - now))
        // Past-reset + 100% used is misleading — treat as unknown until refresh.
        let color5h = fiveHourPast
            ? NSColor(calibratedRed: 1.0, green: 0.55, blue: 0.3, alpha: 0.95)
            : colorForRemaining(remain5h)

        // AppKit: y is bottom edge, elements extend upward.
        // gap = y_prev - (y_next + h_next)
        // text(h=14) → bar(h=4): want 3px gap → y -= 7
        // bar(h=4) → text(h=14): want 10px gap → y -= 24

        let line5hText: String
        if fiveHourPast {
            line5hText = String(format: "5h  stale (was %.0f%%)  ↻ overdue", d.fiveHourUsed)
        } else {
            line5hText = String(format: "5h  %.0f%% left  ↻%@  %@", remain5h, fmtCountdown(secs5h), fmtResetWallClock(d.fiveHourResetsAt))
        }
        let line5h = valueLine(line5hText, size: 10, mono: true, color: color5h,
                               frame: NSRect(x: pad, y: y, width: w, height: 14),
                               link: nil)
        contentView.addSubview(line5h)
        y -= 7   // 3px visual gap before bar

        drawProgressBar(in: contentView,
                        frame: NSRect(x: pad, y: y, width: w, height: 4),
                        percentage: fiveHourPast ? 0 : d.fiveHourUsed,
                        barColor: fiveHourPast
                            ? NSColor(calibratedRed: 1.0, green: 0.55, blue: 0.3, alpha: 0.7)
                            : colorForUsed(d.fiveHourUsed))
        y -= 24  // 10px visual gap before next text

        // 7-day window
        let remain7d = max(0, 100 - d.sevenDayUsed)
        let secs7d = max(0, Int(d.sevenDayResetsAt - now))
        let color7d = colorForRemaining(remain7d)

        let line7d = valueLine(
            String(format: "7d  %.0f%% left  ↻%@  %@", remain7d, fmtCountdown(secs7d), fmtResetWallClock(d.sevenDayResetsAt)),
            size: 10, mono: true, color: color7d,
            frame: NSRect(x: pad, y: y, width: w, height: 14),
            link: nil)
        contentView.addSubview(line7d)
        y -= 7   // 3px visual gap before bar

        drawProgressBar(in: contentView,
                        frame: NSRect(x: pad, y: y, width: w, height: 4),
                        percentage: d.sevenDayUsed,
                        barColor: colorForUsed(d.sevenDayUsed))
        y -= 14  // 10px visual gap before separator

        return y
    }

    // MARK: - Draw generic service (Z.ai, Kimi)

    func drawSimpleService(_ service: ServiceConfig,
                           startY: CGFloat, pad: CGFloat, w: CGFloat) -> CGFloat {
        var y = startY
        let fetchError = loadError(from: service.dataFilePath)
        let dimColor = NSColor(white: 0.5, alpha: 1)
        let warnColor = NSColor(calibratedRed: 1.0, green: 0.6, blue: 0.3, alpha: 0.9)

        let header = label(service.displayName, size: 13, bold: true, color: service.color,
                           frame: NSRect(x: pad, y: y, width: w * 0.4, height: 17))
        contentView.addSubview(header)

        addServiceRefreshButton(afterName: service.displayName, headerY: y, pad: pad,
                                key: service.key, tag: serviceIndex(service.key),
                                action: #selector(refreshServiceAction(_:)))

        if let err = fetchError {
            let errLbl = label(compactFetchError(err), size: 9, color: warnColor,
                               frame: NSRect(x: pad + w * 0.4, y: y + 1, width: w * 0.6, height: 15))
            errLbl.alignment = .right
            errLbl.toolTip = err
            contentView.addSubview(errLbl)
        }

        guard let result = loadGenericUsage(file: service.dataFileName), !result.items.isEmpty else {
            if fetchError == nil {
                let noData = label("no data", size: 10, color: dimColor,
                                   frame: NSRect(x: pad + w * 0.4, y: y + 1, width: w * 0.6, height: 15))
                noData.alignment = .right
                contentView.addSubview(noData)
            }
            y -= 22
            return y
        }
        let (plan, items, age) = result
        let canShowOverdue = (fetchError == nil && age == nil)

        let planStr = [plan, age].compactMap { $0 }.joined(separator: " · ")
        if fetchError == nil && !planStr.isEmpty {
            let planLbl = label(planStr, size: 10, color: dimColor,
                                frame: NSRect(x: pad + w * 0.4, y: y + 1, width: w * 0.6, height: 15))
            planLbl.alignment = .right
            contentView.addSubview(planLbl)
        }
        y -= 22

        for item in items {
            let pctColor = colorForRemaining(Double(item.remaining))
                .withAlphaComponent(age == nil ? 1 : 0.65)
            let resetStr = item.resetsInfo ?? ""
            let wallClock = fmtResetWallClockFromSec(item.resetsSec)
            let shortLabel = shortGenericLabel(item.label)
            // Prefer wall-clock; fall back to relative reset string (e.g. "35 小时后")
            let resetPart: String
            if canShowOverdue && item.resetsSec < 0 {
                resetPart = "  ⚠ overdue"
            } else if !wallClock.isEmpty {
                resetPart = "  ↻\(wallClock)"
            } else if !resetStr.isEmpty {
                resetPart = "  ↻\(shortResetInfo(resetStr))"
            } else {
                resetPart = ""
            }
            let stalePart = age == nil ? "" : "  ⚠ stale"
            let lineText = String(format: "%@  %d%% left%@%@", shortLabel, item.remaining, resetPart, stalePart)
            let line = valueLine(lineText, size: 10, mono: true, color: pctColor,
                                frame: NSRect(x: pad, y: y, width: w, height: 14),
                                link: serviceDashboardURL(service.key))
            contentView.addSubview(line)
            y -= 7
            drawProgressBar(in: contentView,
                            frame: NSRect(x: pad, y: y, width: w, height: 4),
                            percentage: Double(item.usedPct),
                            barColor: colorForUsed(Double(item.usedPct)))
            y -= 16
        }
        return y
    }

    /// Compact labels for generic services (Kimi / Z.ai / Grok / …).
    func shortGenericLabel(_ raw: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespaces)
        if s.contains("本周") || s.contains("本週") || s.lowercased().contains("week") { return "Weekly" }
        if s.contains("频限") || s.contains("頻限") || s.contains("小时") || s.contains("小時")
            || s.lowercased().contains("rate") || s.lowercased().contains("hour") { return "Rate" }
        if s.contains("更多额度") || s.contains("更多額度") { return "Extra" }
        if s.count > 12 { return String(s.prefix(12)) }
        return s
    }

    /// Shorten verbose Chinese reset strings for the mono line.
    func shortResetInfo(_ raw: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespaces)
        // "35 小时后重置" → "35h"; "46 分钟后重置" → "46m"
        if let re = try? NSRegularExpression(pattern: "(\\d+)\\s*小[时時]"),
           let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
           let r = Range(m.range(at: 1), in: s) {
            return "\(s[r])h"
        }
        if let re = try? NSRegularExpression(pattern: "(\\d+)\\s*分[钟鐘]"),
           let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
           let r = Range(m.range(at: 1), in: s) {
            return "\(s[r])m"
        }
        return s.count > 16 ? String(s.prefix(16)) : s
    }

    // MARK: - Rebuild UI

    func rebuildUI() {
        if isCollapsed {
            buildCollapsedUI()
            return
        }

        // Scroll offset to restore after the rebuild. On the recursive
        // (resized) layout pass this may be stale, but setBoundsOrigin clamps
        // it into the new document bounds, so an out-of-range value is safe.
        let savedScroll = scrollView.contentView.bounds.origin
        for sub in contentView.subviews { sub.removeFromSuperview() }

        scrollView.layer?.cornerRadius = 14
        contentView.frame = NSRect(x: 0, y: 0, width: windowWidth, height: contentHeight)

        let pad: CGFloat = 16
        let gap: CGFloat = 14
        let fullW = windowWidth - pad * 2
        let colW = (fullW - gap) / 2
        let leftX = pad
        let rightX = pad + colW + gap
        var y = contentHeight - 12
        let topButtonSize: CGFloat = 28
        let topControlGap: CGFloat = 6
        let autoPopupW: CGFloat = 112
        let allButtonW: CGFloat = 38
        let plansButtonW: CGFloat = 52
        let servicesButtonW: CGFloat = 38
        let topControlsW = (
            topButtonSize + autoPopupW + allButtonW + plansButtonW
            + servicesButtonW + (topControlGap * 4)
        )
        let controlsLeftX = windowWidth - 8 - topControlsW

        // Title (narrower to leave room for buttons) — spans full width
        y -= 20
        let titleW = max(120, controlsLeftX - pad - 8)
        let title = label("Claude Usage", size: 14, bold: true,
                          frame: NSRect(x: pad, y: y, width: titleW, height: 18))
        contentView.addSubview(title)

        y -= 6
        separator(at: y, x: pad, width: fullW)
        y -= 12

        // All visible blocks share one reset-time order. Each next block goes
        // into the currently shorter column so the nearest valid reset stays up front.
        var yLeft = y
        var yRight = y
        let sortNow = Date()
        let resetCandidates = plans.map {
            (key: $0.key, resetEpoch: sortValueForPlan($0, now: sortNow))
        } + services.map {
            (key: $0.key, resetEpoch: sortValueForService($0, now: sortNow))
        }
        let orderedKeys = sortedResetKeys(resetCandidates, now: sortNow)

        for key in orderedKeys {
            let useLeft = yLeft >= yRight
            let startY = useLeft ? yLeft : yRight
            let columnX = useLeft ? leftX : rightX
            let nextY: CGFloat

            if let plan = plans.first(where: { $0.key == key }) {
                nextY = drawPlan(plan, data: loadRateLimits(for: key),
                                 startY: startY, pad: columnX, w: colW)
            } else if let service = services.first(where: { $0.key == key }) {
                switch key {
                case "copilot":
                    nextY = drawCopilotSection(startY: startY, pad: columnX, w: colW)
                case "codex":
                    nextY = drawCodexSection(startY: startY, pad: columnX, w: colW)
                default:
                    nextY = drawSimpleService(service, startY: startY, pad: columnX, w: colW)
                }
            } else {
                continue
            }

            separator(at: nextY, x: columnX, width: colW)
            if useLeft {
                yLeft = nextY - 12
            } else {
                yRight = nextY - 12
            }
        }

        // Bottom of the longer column drives the document height.
        // AppKit y grows upward; smaller y = lower on screen = longer column.
        let bottomY = min(yLeft, yRight)

        // Size the document to its full content, then cap the window at the
        // screen — the scroll view handles any overflow.
        let screenHeight = NSScreen.main?.visibleFrame.height ?? 900
        let measuredContent = max(200, contentHeight - bottomY + 24)
        let cappedWindow = min(screenHeight - 40, measuredContent)
        if layoutDepth == 0 && (abs(measuredContent - contentHeight) > 5
                                || abs(cappedWindow - windowHeight) > 5) {
            layoutDepth += 1
            contentHeight = measuredContent
            windowHeight = cappedWindow
            let f = window.frame
            window.setFrame(NSRect(x: f.maxX - windowWidth, y: f.maxY - cappedWindow,
                                   width: windowWidth, height: cappedWindow), display: false)
            rebuildUI()
            layoutDepth = 0
            return
        }
        layoutDepth = 0

        // Keep documentView frame in sync so nothing is clipped after measure.
        contentView.frame = NSRect(x: 0, y: 0, width: windowWidth, height: contentHeight)
        if abs(scrollView.frame.height - window.frame.height) > 0.5
            || abs(scrollView.frame.width - window.frame.width) > 0.5 {
            scrollView.frame = NSRect(x: 0, y: 0, width: window.frame.width, height: window.frame.height)
        }
        if scrollView.documentView !== contentView {
            scrollView.documentView = contentView
        }

        // Status line at bottom
        let timeFmt = DateFormatter()
        timeFmt.dateFormat = "HH:mm:ss"
        let statusText = isRefreshing ? "Refreshing..." : "Updated \(timeFmt.string(from: Date()))"
        let statusColor = isRefreshing ? NSColor(calibratedRed: 0.5, green: 0.7, blue: 1.0, alpha: 0.8)
                                       : NSColor(white: 0.35, alpha: 1)
        let updLbl = label(statusText, size: 9, color: statusColor,
                           frame: NSRect(x: pad, y: 6, width: fullW, height: 12))
        contentView.addSubview(updLbl)

        // Buttons added LAST so they're always on top of all other subviews
        let btnY = contentHeight - 12
        let topControlY = btnY - topButtonSize + 6
        let closeX = windowWidth - topButtonSize - 8
        let closeBtn = HoverButton(frame: NSRect(x: closeX, y: topControlY,
                                                 width: topButtonSize, height: topButtonSize))
        closeBtn.title = "\u{00D7}"
        closeBtn.font = NSFont.systemFont(ofSize: 16, weight: .semibold)
        closeBtn.contentTintColor = NSColor(white: 0.45, alpha: 1)
        closeBtn.target = self
        closeBtn.action = #selector(closeApp)
        contentView.addSubview(closeBtn)

        let popupX = closeX - topControlGap - autoPopupW
        addAutoRefreshPopup(frame: NSRect(x: popupX, y: topControlY + 2,
                                          width: autoPopupW, height: topButtonSize - 4))

        let allX = popupX - topControlGap - allButtonW
        addTopRefreshButton(title: "All",
                            frame: NSRect(x: allX, y: topControlY,
                                          width: allButtonW, height: topButtonSize),
                            action: #selector(refreshNow),
                            toolTip: "Refresh all plans and services now")

        let plansX = allX - topControlGap - plansButtonW
        addTopRefreshButton(title: "Plans",
                            frame: NSRect(x: plansX, y: topControlY,
                                          width: plansButtonW, height: topButtonSize),
                            action: #selector(refreshPlansNow),
                            toolTip: "Refresh Claude plans now")

        let servicesX = plansX - topControlGap - servicesButtonW
        addTopRefreshButton(title: "Svc",
                            frame: NSRect(x: servicesX, y: topControlY,
                                          width: servicesButtonW, height: topButtonSize),
                            action: #selector(refreshServicesNow),
                            toolTip: "Refresh non-Claude services now")

        // Keep the document where the user left it across rebuilds; on the
        // first layout, start at the top (Claude plans) instead of the origin.
        let clip = scrollView.contentView
        let topOrigin = NSPoint(x: 0, y: max(0, contentHeight - windowHeight))
        clip.setBoundsOrigin(didInitialScroll ? savedScroll : topOrigin)
        scrollView.reflectScrolledClipView(clip)
        didInitialScroll = true
    }

    // MARK: - NSWindowDelegate

    func windowDidResize(_ notification: Notification) {
        guard !isCollapsed else { return }
        let newWidth = window.frame.width
        if abs(newWidth - windowWidth) > 1 {
            windowWidth = newWidth
            rebuildUI()
        }
    }
}

// MARK: - Main

// Diagnostics for launchers, symlinked checkouts, and CI; never opens a window.
if CommandLine.arguments.dropFirst().contains("--print-app-root") {
    print(appRoot)
    exit(0)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
