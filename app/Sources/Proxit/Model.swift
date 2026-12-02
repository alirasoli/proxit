import AppKit
import Combine
import Foundation

struct ProxyConfig: Codable, Identifiable, Equatable {
    var name: String
    var url: String
    var id: String { name }
}

struct Rule: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var enabled: Bool
    var apps: [String]
    var domains: [String]
    var ports: [String]
    var action: String

    init(
        id: String = UUID().uuidString.prefix(8).lowercased(),
        name: String = "",
        enabled: Bool = true,
        apps: [String] = [],
        domains: [String] = [],
        ports: [String] = [],
        action: String = "direct"
    ) {
        self.id = id
        self.name = name
        self.enabled = enabled
        self.apps = apps
        self.domains = domains
        self.ports = ports
        self.action = action
    }
}

struct ProxitConfig: Codable, Equatable {
    var proxies: [ProxyConfig]
    var rules: [Rule]
    var defaultAction: String
    var captureSystemDNS: Bool
    var logToDisk: Bool

    enum CodingKeys: String, CodingKey {
        case proxies
        case rules
        case defaultAction = "default"
        case captureSystemDNS = "capture_system_dns"
        case logToDisk = "log_to_disk"
    }

    init(
        proxies: [ProxyConfig] = [],
        rules: [Rule] = [],
        defaultAction: String = "direct",
        captureSystemDNS: Bool = true,
        logToDisk: Bool = true
    ) {
        self.proxies = proxies
        self.rules = rules
        self.defaultAction = defaultAction
        self.captureSystemDNS = captureSystemDNS
        self.logToDisk = logToDisk
    }
}

struct Snapshot: Codable, Equatable {
    var enabled: Bool
    var version: String
    var utun: String?
    var physicalIface: String?
    var uptimeS: UInt64
    var activeFlows: UInt32
    var configPath: String
    var error: String?
    var dnsCapture: Bool
    var proxyCount: Int
    var ruleCount: Int

    enum CodingKeys: String, CodingKey {
        case enabled
        case version
        case utun
        case physicalIface = "physical_iface"
        case uptimeS = "uptime_s"
        case activeFlows = "active_flows"
        case configPath = "config_path"
        case error
        case dnsCapture = "dns_capture"
        case proxyCount = "proxy_count"
        case ruleCount = "rule_count"
    }

    init(
        enabled: Bool = false,
        version: String = "-",
        utun: String? = nil,
        physicalIface: String? = nil,
        uptimeS: UInt64 = 0,
        activeFlows: UInt32 = 0,
        configPath: String = "-",
        error: String? = nil,
        dnsCapture: Bool = false,
        proxyCount: Int = 0,
        ruleCount: Int = 0
    ) {
        self.enabled = enabled
        self.version = version
        self.utun = utun
        self.physicalIface = physicalIface
        self.uptimeS = uptimeS
        self.activeFlows = activeFlows
        self.configPath = configPath
        self.error = error
        self.dnsCapture = dnsCapture
        self.proxyCount = proxyCount
        self.ruleCount = ruleCount
    }
}

struct FlowRecord: Codable, Identifiable, Equatable {
    var id: UInt64
    var tsMs: UInt64
    var app: String?
    var bundleId: String?
    var domain: String?
    var target: String
    var port: UInt16
    var proto: String
    var rule: String?
    var action: String
    var confidence: String
    var bytesUp: UInt64
    var bytesDown: UInt64
    var durationMs: UInt64
    var error: String?

    enum CodingKeys: String, CodingKey {
        case id
        case tsMs = "ts_ms"
        case app
        case bundleId = "bundle_id"
        case domain
        case target
        case port
        case proto
        case rule
        case action
        case confidence
        case bytesUp = "bytes_up"
        case bytesDown = "bytes_down"
        case durationMs = "duration_ms"
        case error
    }

    init(
        id: UInt64 = 0,
        tsMs: UInt64 = 0,
        app: String? = nil,
        bundleId: String? = nil,
        domain: String? = nil,
        target: String = "",
        port: UInt16 = 443,
        proto: String = "tcp",
        rule: String? = nil,
        action: String = "direct",
        confidence: String = "exact",
        bytesUp: UInt64 = 0,
        bytesDown: UInt64 = 0,
        durationMs: UInt64 = 0,
        error: String? = nil
    ) {
        self.id = id
        self.tsMs = tsMs
        self.app = app
        self.bundleId = bundleId
        self.domain = domain
        self.target = target
        self.port = port
        self.proto = proto
        self.rule = rule
        self.action = action
        self.confidence = confidence
        self.bytesUp = bytesUp
        self.bytesDown = bytesDown
        self.durationMs = durationMs
        self.error = error
    }

    var isProxied: Bool { action != "direct" && action != "block" }
    var isBlocked: Bool { action == "block" }
    var isDirect: Bool { action == "direct" }
}

struct TopEntry: Codable, Equatable {
    var name: String
    var count: UInt64
}

struct Stats: Codable {
    var totalFlows: UInt64 = 0
    var proxied: UInt64 = 0
    var direct: UInt64 = 0
    var blocked: UInt64 = 0
    var bytesUp: UInt64 = 0
    var bytesDown: UInt64 = 0
    var perRule: [String: UInt64] = [:]
    var topApps: [TopEntry] = []
    var topDomains: [TopEntry] = []

    enum CodingKeys: String, CodingKey {
        case totalFlows = "total_flows"
        case proxied
        case direct
        case blocked
        case bytesUp = "bytes_up"
        case bytesDown = "bytes_down"
        case perRule = "per_rule"
        case topApps = "top_apps"
        case topDomains = "top_domains"
    }
}

struct ProbeResult: Codable, Equatable {
    var ok: Bool
    var latencyMs: UInt64
    var detail: String

    enum CodingKeys: String, CodingKey {
        case ok
        case latencyMs = "latency_ms"
        case detail
    }
}

struct CheckResult: Codable, Equatable {
    var app: String?
    var domain: String?
    var port: UInt16
    var rule: String?
    var action: String
}

enum Section: String, CaseIterable, Identifiable {
    case overview
    case rules
    case apps
    case proxies
    case activity

    var id: String { rawValue }
    var title: String {
        switch self {
        case .overview: "Overview"
        case .rules: "Rules"
        case .apps: "Apps"
        case .proxies: "Proxies"
        case .activity: "Activity"
        }
    }
    var icon: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .rules: "list.bullet.indent"
        case .apps: "app.badge"
        case .proxies: "network"
        case .activity: "waveform.path.ecg"
        }
    }
}

enum FlowFilter: String, CaseIterable, Identifiable {
    case all
    case proxied
    case direct
    case blocked

    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: "All"
        case .proxied: "Proxied"
        case .direct: "Direct"
        case .blocked: "Blocked"
        }
    }
}

struct RunningApp: Identifiable {
    var id: String
    var name: String
    var bundleId: String?
    var path: String
    var processName: String
    var icon: NSImage?
    var pid: pid_t
}

final class AppModel: ObservableObject {
    @Published var snapshot = Snapshot()
    @Published var config = ProxitConfig()
    @Published var flows: [FlowRecord] = []
    @Published var stats = Stats()
    @Published var connected = false
    @Published var section: Section = .overview {
        didSet {
            if section == .apps && !isDemo { refreshRunningApps() }
        }
    }
    var isDemo = false
    @Published var runningApps: [RunningApp] = []
    @Published var appSearch = ""
    @Published var showSystemApps = false
    @Published var toast: String?
    @Published var busy = false
    @Published var search = ""
    @Published var ruleSearch = ""
    @Published var filter: FlowFilter = .all
    @Published var paused = false
    @Published var selectedRuleId: String?
    @Published var testerApp = ""
    @Published var testerDomain = ""
    @Published var testerPort = "443"
    @Published var testerResult: CheckResult?
    @Published var probeResults: [String: ProbeResult] = [:]
    @Published var testingProxy: String?

    private let client = ProxitClient.shared
    private let decoder: JSONDecoder
    private let encoder: JSONEncoder
    private var saveWork: DispatchWorkItem?
    private var statusTimer: Timer?

    init(connect: Bool = true) {
        decoder = JSONDecoder()
        encoder = JSONEncoder()
        if !connect { return }
        client.onEvent = { [weak self] event in self?.handle(event) }
        client.onConnection = { [weak self] connected in
            guard let self else { return }
            self.connected = connected
            if connected { self.reload() }
        }
        client.connect()
        let timer = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in
            guard let self, self.connected else { return }
            self.client.call("status") { [weak self] data, _ in
                guard let self, let snapshot: Snapshot = self.decode(Snapshot.self, data) else { return }
                if snapshot != self.snapshot { self.snapshot = snapshot }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        statusTimer = timer
        let appsTimer = Timer(timeInterval: 4.0, repeats: true) { [weak self] _ in
            guard let self, self.section == .apps, !self.isDemo else { return }
            self.refreshRunningApps()
        }
        RunLoop.main.add(appsTimer, forMode: .common)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.reload()
        }
    }

    func reload() {
        client.call("status") { [weak self] data, _ in
            guard let self, let snapshot: Snapshot = self.decode(Snapshot.self, data) else { return }
            self.snapshot = snapshot
        }
        client.call("get_config") { [weak self] data, _ in
            guard let self, let config: ProxitConfig = self.decode(ProxitConfig.self, data) else { return }
            let first = self.selectedRuleId
            self.config = config
            if first == nil || !config.rules.contains(where: { $0.id == first }) {
                self.selectedRuleId = config.rules.first?.id
            }
        }
        loadHistory()
        loadStats()
    }

    private func loadHistory() {
        client.call("history", ["limit": 300]) { [weak self] data, _ in
            guard let self else { return }
            guard let rows: [FlowRecord] = self.decode([FlowRecord].self, data) else { return }
            self.flows = rows
        }
    }

    func loadStats() {
        client.call("stats") { [weak self] data, _ in
            guard let self, let stats: Stats = self.decode(Stats.self, data) else { return }
            self.stats = stats
        }
    }

    private func handle(_ event: [String: Any]) {
        guard let name = event["event"] as? String, let data = event["data"] else { return }
        switch name {
        case "state":
            if let snapshot: Snapshot = decode(Snapshot.self, data) { self.snapshot = snapshot }
        case "config":
            if let config: ProxitConfig = decode(ProxitConfig.self, data) { self.config = config }
        case "flow":
            guard !paused, let flow: FlowRecord = decode(FlowRecord.self, data) else { return }
            if let index = flows.firstIndex(where: { $0.id == flow.id }) {
                flows[index] = flow
            } else {
                flows.insert(flow, at: 0)
                if flows.count > 500 { flows.removeLast(flows.count - 500) }
            }
        case "flow_end":
            guard let flow: FlowRecord = decode(FlowRecord.self, data) else { return }
            if let index = flows.firstIndex(where: { $0.id == flow.id }) {
                flows[index] = flow
            } else if !paused {
                flows.insert(flow, at: 0)
            }
            scheduleStats()
        case "cleared":
            flows.removeAll()
        default:
            break
        }
    }

    private func scheduleStats() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in self?.loadStats() }
    }

    private func decode<T: Decodable>(_ type: T.Type, _ any: Any?) -> T? {
        guard let any, JSONSerialization.isValidJSONObject(any) else { return nil }
        guard let data = try? JSONSerialization.data(withJSONObject: any) else { return nil }
        return try? decoder.decode(T.self, from: data)
    }

    private func encodeConfig() -> Any? {
        guard let data = try? encoder.encode(config) else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }

    func setEnabled(_ enabled: Bool) {
        guard !busy else { return }
        busy = true
        client.call(enabled ? "enable" : "disable") { [weak self] data, error in
            guard let self else { return }
            self.busy = false
            if let error {
                self.showToast(error)
            } else {
                if let snapshot: Snapshot = self.decode(Snapshot.self, data) {
                    self.snapshot = snapshot
                }
                self.showToast(enabled ? "Routing is on" : "Routing is off — cached names drain for a minute")
                self.reload()
            }
        }
    }

    func saveConfig(immediate: Bool = false) {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            guard let config = self.encodeConfig() else { return }
            self.client.call("set_config", ["config": config]) { [weak self] _, error in
                guard let self else { return }
                if let error {
                    self.showToast("Save failed: \(error)")
                } else {
                    self.showToast("Saved")
                }
            }
        }
        if immediate {
            work.perform()
        } else {
            saveWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: work)
        }
    }

    func addRule() {
        let action = config.proxies.first?.name ?? "direct"
        let rule = Rule(name: "New rule", action: action)
        config.rules.insert(rule, at: 0)
        selectedRuleId = rule.id
        saveConfig(immediate: true)
    }

    func deleteRule(_ id: String) {
        config.rules.removeAll { $0.id == id }
        if selectedRuleId == id { selectedRuleId = config.rules.first?.id }
        saveConfig(immediate: true)
    }

    func moveRule(_ id: String, by delta: Int) {
        guard let index = config.rules.firstIndex(where: { $0.id == id }) else { return }
        let target = index + delta
        guard target >= 0, target < config.rules.count else { return }
        config.rules.swapAt(index, target)
        saveConfig(immediate: true)
    }

    func toggleRule(_ id: String, enabled: Bool) {
        guard let index = config.rules.firstIndex(where: { $0.id == id }) else { return }
        config.rules[index].enabled = enabled
        saveConfig(immediate: true)
    }

    func addProxy() {
        var index = config.proxies.count + 1
        var name = "Proxy \(index)"
        while config.proxies.contains(where: { $0.name == name }) {
            index += 1
            name = "Proxy \(index)"
        }
        let proxy = ProxyConfig(name: name, url: "socks5://127.0.0.1:10808")
        config.proxies.append(proxy)
        saveConfig(immediate: true)
        testProxy(name)
    }

    func deleteProxy(_ name: String) {
        config.proxies.removeAll { $0.name == name }
        for index in config.rules.indices where config.rules[index].action == name {
            config.rules[index].action = "direct"
        }
        if config.defaultAction == name { config.defaultAction = "direct" }
        probeResults[name] = nil
        saveConfig(immediate: true)
    }

    func testProxy(_ name: String) {
        testingProxy = name
        client.call("test_proxy", ["name": name]) { [weak self] data, error in
            guard let self else { return }
            self.testingProxy = nil
            if let error {
                self.probeResults[name] = ProbeResult(ok: false, latencyMs: 0, detail: error)
                return
            }
            if let result: ProbeResult = self.decode(ProbeResult.self, data) {
                self.probeResults[name] = result
            }
        }
    }

    func runCheck() {
        let port = UInt16(testerPort) ?? 443
        var params: [String: Any] = ["port": port]
        if !testerApp.trimmingCharacters(in: .whitespaces).isEmpty {
            params["app"] = testerApp.trimmingCharacters(in: .whitespaces)
        }
        if !testerDomain.trimmingCharacters(in: .whitespaces).isEmpty {
            params["domain"] = testerDomain.trimmingCharacters(in: .whitespaces)
        }
        client.call("check", params) { [weak self] data, _ in
            guard let self, let result: CheckResult = self.decode(CheckResult.self, data) else { return }
            self.testerResult = result
        }
    }

    func clearLog() {
        client.call("clear_log") { _, _ in }
        flows.removeAll()
        stats = Stats()
    }

    func refreshRunningApps() {
        let own = ProcessInfo.processInfo.processIdentifier
        var seen = Set<String>()
        var rows: [RunningApp] = []
        for app in NSWorkspace.shared.runningApplications {
            guard app.activationPolicy != .prohibited, app.processIdentifier != own else { continue }
            let path = app.executableURL?.path ?? ""
            guard !path.isEmpty else { continue }
            let name = app.localizedName ?? URL(fileURLWithPath: path).lastPathComponent
            let key = app.bundleIdentifier ?? path
            guard !seen.contains(key) else { continue }
            seen.insert(key)
            rows.append(RunningApp(
                id: key,
                name: name,
                bundleId: app.bundleIdentifier,
                path: path,
                processName: URL(fileURLWithPath: path).lastPathComponent,
                icon: app.icon,
                pid: app.processIdentifier
            ))
        }
        rows.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        runningApps = rows
    }

    func appKey(_ app: RunningApp) -> String {
        app.bundleId ?? app.processName
    }

    func appIsUsed(_ app: RunningApp) -> Bool {
        let key = appKey(app).lowercased()
        return config.rules.contains { rule in
            rule.apps.contains { $0.lowercased() == key }
        }
    }

    func addRuleForApp(_ app: RunningApp) {
        let key = appKey(app)
        if let existing = config.rules.first(where: { rule in
            rule.apps.contains { $0.lowercased() == key.lowercased() }
        }) {
            selectedRuleId = existing.id
            section = .rules
            showToast("\(app.name) is already in \(existing.name.isEmpty ? "a rule" : existing.name)")
            return
        }
        let rule = Rule(name: app.name, apps: [key], action: config.proxies.first?.name ?? "direct")
        config.rules.insert(rule, at: 0)
        selectedRuleId = rule.id
        saveConfig(immediate: true)
        section = .rules
        showToast("Rule created for \(app.name)")
    }

    func addAppToSelectedRule(_ app: RunningApp) {
        let key = appKey(app)
        guard let index = selectedRuleIndex() else {
            addRuleForApp(app)
            return
        }
        if config.rules[index].apps.contains(where: { $0.lowercased() == key.lowercased() }) {
            showToast("\(app.name) is already in this rule")
            return
        }
        config.rules[index].apps.append(key)
        saveConfig(immediate: true)
        showToast("\(app.name) added to \(config.rules[index].name)")
    }

    func copyToPasteboard(_ value: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
        showToast("Copied \(value)")
    }

    func isUserApp(_ app: RunningApp) -> Bool {
        app.path.hasPrefix("/Applications/")
            || app.path.hasPrefix(NSHomeDirectory() + "/Applications/")
            || app.path.hasPrefix("/System/Applications/")
    }

    var filteredApps: [RunningApp] {
        let query = appSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return runningApps.filter { app in
            if !showSystemApps && !isUserApp(app) {
                return false
            }
            if query.isEmpty { return true }
            return [app.name, app.bundleId ?? "", app.processName, app.path]
                .joined(separator: " ")
                .lowercased()
                .contains(query)
        }
    }

    func showToast(_ message: String) {
        toast = message
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) { [weak self] in
            if self?.toast == message { self?.toast = nil }
        }
    }

    var filteredFlows: [FlowRecord] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return flows.filter { flow in
            switch filter {
            case .all: break
            case .proxied: if !flow.isProxied { return false }
            case .direct: if !flow.isDirect { return false }
            case .blocked: if !flow.isBlocked { return false }
            }
            if query.isEmpty { return true }
            let haystack = [
                flow.app ?? "",
                flow.bundleId ?? "",
                flow.domain ?? "",
                flow.target,
                flow.rule ?? "",
                flow.action,
                "\(flow.port)",
            ].joined(separator: " ").lowercased()
            return haystack.contains(query)
        }
    }

    var filteredRules: [Rule] {
        let query = ruleSearch.trimmingCharacters(in: .whitespaces).lowercased()
        if query.isEmpty { return config.rules }
        return config.rules.filter { rule in
            ([rule.name, rule.id, rule.action] + rule.apps + rule.domains + rule.ports)
                .joined(separator: " ")
                .lowercased()
                .contains(query)
        }
    }

    func selectedRule() -> Rule? {
        guard let id = selectedRuleId else { return nil }
        return config.rules.first { $0.id == id }
    }

    func selectedRuleIndex() -> Int? {
        guard let id = selectedRuleId else { return nil }
        return config.rules.firstIndex { $0.id == id }
    }

    static func demo() -> AppModel {
        let model = AppModel(connect: false)
        model.isDemo = true
        model.connected = true
        model.snapshot = Snapshot(
            enabled: true,
            version: "1.0.0",
            utun: "utun7",
            physicalIface: "en0",
            uptimeS: 2 * 3600 + 14 * 60,
            activeFlows: 8,
            configPath: "/Library/Application Support/Proxit/config.json",
            error: nil,
            dnsCapture: true,
            proxyCount: 1,
            ruleCount: 3
        )
        model.config = ProxitConfig(
            proxies: [ProxyConfig(name: "xray", url: "socks5://127.0.0.1:10808")],
            rules: [
                Rule(id: "docker", name: "Docker registry", apps: [], domains: ["*.docker.io", "registry-1.docker.io"], ports: ["443"], action: "xray"),
                Rule(id: "google", name: "Google", apps: [], domains: ["google.com", "*.google.com"], ports: [], action: "xray"),
                Rule(id: "notion", name: "Notion app", apps: ["notion.id"], domains: [], ports: [], action: "xray"),
                Rule(id: "local", name: "Never touch local", apps: [], domains: ["*.local", "localhost"], ports: [], action: "direct"),
            ],
            defaultAction: "direct",
            captureSystemDNS: true,
            logToDisk: true
        )
        model.selectedRuleId = "docker"
        model.runningApps = [
            ("Brave Browser", "com.brave.Browser"),
            ("Notion", "notion.id"),
            ("Docker", "com.docker.docker"),
            ("Safari", "com.apple.Safari"),
            ("Telegram", "com.tdesktop.Telegram"),
        ].map { name, bundle in
            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle)
            let icon = url.map { NSWorkspace.shared.icon(forFile: $0.path) }
            let path = url.map { $0.appendingPathComponent("Contents/MacOS").path } ?? "/Applications/\(name).app"
            return RunningApp(id: bundle, name: name, bundleId: bundle, path: path, processName: name, icon: icon, pid: 1200)
        }
        model.stats = Stats(
            totalFlows: 184,
            proxied: 146,
            direct: 34,
            blocked: 4,
            bytesUp: 12_480_210,
            bytesDown: 88_310_442,
            perRule: ["docker": 61, "google": 85, "notion": 12],
            topApps: [
                TopEntry(name: "Brave Browser", count: 88),
                TopEntry(name: "Docker", count: 46),
                TopEntry(name: "Notion", count: 33),
                TopEntry(name: "curl", count: 17),
            ],
            topDomains: [
                TopEntry(name: "registry-1.docker.io", count: 41),
                TopEntry(name: "www.google.com", count: 34),
                TopEntry(name: "notion.so", count: 22),
                TopEntry(name: "api.ipify.org", count: 9),
            ]
        )
        let now = UInt64(Date().timeIntervalSince1970 * 1000)
        model.flows = [
            FlowRecord(id: 104, tsMs: now - 2000, app: "Brave Browser", bundleId: "com.brave.Browser", domain: "registry-1.docker.io", target: "registry-1.docker.io", port: 443, rule: "docker", action: "xray", bytesUp: 4_220, bytesDown: 182_004, durationMs: 1204),
            FlowRecord(id: 103, tsMs: now - 9000, app: "Notion", bundleId: "notion.id", domain: "notion.so", target: "notion.so", port: 443, rule: "notion", action: "xray", bytesUp: 12_870, bytesDown: 44_210, durationMs: 842),
            FlowRecord(id: 102, tsMs: now - 14000, app: "curl", bundleId: nil, domain: "api.ipify.org", target: "api.ipify.org", port: 443, rule: "google", action: "xray", bytesUp: 589, bytesDown: 3_052, durationMs: 410),
            FlowRecord(id: 101, tsMs: now - 21000, app: "Safari", bundleId: "com.apple.Safari", domain: "example.com", target: "example.com", port: 443, action: "direct", bytesUp: 1_210, bytesDown: 9_840, durationMs: 260),
            FlowRecord(id: 100, tsMs: now - 33000, app: "Docker", bundleId: "com.docker.docker", domain: "auth.docker.io", target: "auth.docker.io", port: 443, rule: "docker", action: "xray", bytesUp: 2_003, bytesDown: 30_211, durationMs: 640),
            FlowRecord(id: 99, tsMs: now - 46000, app: "Telegram", bundleId: "com.tdesktop.Telegram", domain: "ads.telegram.org", target: "ads.telegram.org", port: 443, action: "block", bytesUp: 0, bytesDown: 0, durationMs: 2, error: "blocked"),
        ]
        return model
    }
}

func formatBytes(_ value: UInt64) -> String {
    let units = ["B", "KB", "MB", "GB", "TB"]
    var amount = Double(value)
    var index = 0
    while amount >= 1024 && index < units.count - 1 {
        amount /= 1024
        index += 1
    }
    if index == 0 { return "\(value) B" }
    return String(format: amount >= 100 ? "%.0f %@" : "%.1f %@", amount, units[index])
}

func formatDuration(_ ms: UInt64) -> String {
    if ms < 1000 { return "\(ms) ms" }
    if ms < 60_000 { return String(format: "%.1f s", Double(ms) / 1000) }
    let seconds = ms / 1000
    return "\(seconds / 60)m \(seconds % 60)s"
}

func formatUptime(_ seconds: UInt64) -> String {
    if seconds < 60 { return "\(seconds)s" }
    if seconds < 3600 { return "\(seconds / 60)m" }
    return "\(seconds / 3600)h \(seconds % 3600 / 60)m"
}

func formatTime(_ ms: UInt64) -> String {
    let date = Date(timeIntervalSince1970: Double(ms) / 1000)
    let formatter = DateFormatter()
    formatter.dateFormat = "HH:mm:ss"
    return formatter.string(from: date)
}
