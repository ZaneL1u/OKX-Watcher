import AppKit
import CryptoKit
import Foundation

class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var timer: Timer?
    private var rotationTimer: Timer?
    private let api = OKXAPI()
    private var positions: [PositionPnl] = []  // 普通合约仓位
    private var strategyPositions: [PositionPnl] = []  // 策略仓位（马丁格尔等）
    private var prices: [String: Double] = [:]
    private var rotationIndex: Int = 0
    private var watchlist: [String] = WatchlistStore.shared.load()
    private var refreshInterval: TimeInterval = {
        let v = UserDefaults.standard.double(forKey: "OKXWatcher_RefreshInterval")
        return v > 0 ? v : 5
    }()
    {
        didSet {
            UserDefaults.standard.set(refreshInterval, forKey: "OKXWatcher_RefreshInterval")
            restartTimer()
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.title = "OKX"
            if #available(macOS 11.0, *) {
                if let img = NSImage(
                    systemSymbolName: "chart.line.uptrend.xyaxis", accessibilityDescription: "OKX")
                {
                    img.isTemplate = true
                    button.image = img
                    button.imagePosition = .imageLeading
                }
            }
            button.toolTip = "OKX 合约监控"
        }
        constructMenu()
        startTimer()
        startRotation()
    }

    func applicationWillTerminate(_ notification: Notification) { timer?.invalidate() }

    private func constructMenu() {
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "更新中…", action: nil, keyEquivalent: ""))
        menu.addItem(NSMenuItem.separator())
        let pref = NSMenuItem(
            title: "设置 API 凭证…", action: #selector(openPreferences), keyEquivalent: ",")
        pref.target = self
        menu.addItem(pref)
        let editWatch = NSMenuItem(
            title: "编辑自选…", action: #selector(editWatchlist), keyEquivalent: "w")
        editWatch.target = self
        menu.addItem(editWatch)
        menu.addItem(refreshIntervalMenu())
        let quit = NSMenuItem(title: "退出", action: #selector(quitApp), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        statusItem.menu = menu
    }

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: refreshInterval, repeats: true) {
            [weak self] _ in
            self?.refresh()
        }
        refresh()
    }

    private func restartTimer() { startTimer() }

    @objc private func triggerRefresh() { refresh() }
    @objc private func quitApp() { NSApplication.shared.terminate(nil) }
    @objc private func openPreferences() {
        PreferencesWindowController.shared.show(onSave: { [weak self] creds in
            Task {
                await self?.api.setCredentials(creds)
                self?.refresh()
            }
        })
    }
    @objc private func editWatchlist() {
        WatchlistEditorWindowController.shared.show { [weak self] in
            guard let self else { return }
            self.watchlist = WatchlistStore.shared.load()
            self.rotationIndex = 0
            self.refresh()
        }
    }

    private func refresh() {
        Task {
            do {
                async let posTask = api.fetchPositionsPnl()
                async let stratTask = api.fetchStrategyPositions()
                let (pnl, strat) = try await (posTask, stratTask)
                let allInst = Set(pnl.map { $0.instId }).union(strat.map { $0.instId }).union(
                    watchlist)
                self.positions = pnl
                self.strategyPositions = strat
                // 对于还没有价格的合约，初次用 HTTP 拉一次，之后由 WS 驱动
                let missing = allInst.filter { self.prices[$0] == nil }
                if !missing.isEmpty {
                    let fetched = try await api.fetchPrices(instruments: Set(missing))
                    for (k, v) in fetched { self.prices[k] = v }
                }
                PriceStreams.shared.update(instruments: allInst) { [weak self] inst, px in
                    guard let self else { return }
                    self.prices[inst] = px
                    Task { @MainActor in
                        self.updateRotationTitle()
                    }
                }
                await MainActor.run {
                    self.updateMenu(pnl: pnl, strategy: strat, prices: self.prices)
                    self.updateRotationTitle()
                }
            } catch {
                await MainActor.run { self.showError(error) }
            }
        }
    }

    private func showError(_ error: Error) {
        guard let menu = statusItem.menu else { return }
        menu.removeAllItems()
        menu.addItem(NSMenuItem(title: "错误: \(shortError(error))", action: nil, keyEquivalent: ""))
        menu.addItem(NSMenuItem.separator())
        let pref = NSMenuItem(
            title: "设置 API 凭证…", action: #selector(openPreferences), keyEquivalent: ",")
        pref.target = self
        menu.addItem(pref)
        let editWatch = NSMenuItem(
            title: "编辑自选…", action: #selector(editWatchlist), keyEquivalent: "w")
        editWatch.target = self
        menu.addItem(editWatch)
        menu.addItem(
            NSMenuItem(title: "手动刷新", action: #selector(triggerRefresh), keyEquivalent: "r"))
        menu.addItem(NSMenuItem(title: "退出", action: #selector(quitApp), keyEquivalent: "q"))
        if let btn = statusItem.button, !btn.title.contains("⚠") { btn.title += "⚠" }
    }

    private func updateMenu(pnl: [PositionPnl], strategy: [PositionPnl], prices: [String: Double]) {
        guard let menu = statusItem.menu else { return }
        menu.removeAllItems()
        let totalPnl = (pnl + strategy).reduce(0) { $0 + $1.pnl }
        if watchlist.isEmpty {
            menu.addItem(NSMenuItem(title: "未设置自选 (编辑自选…)", action: nil, keyEquivalent: ""))
        } else {
            menu.addItem(
                NSMenuItem(
                    title: "自选 (总PnL: " + String(format: "%.2f", totalPnl) + ")", action: nil,
                    keyEquivalent: ""))
            for inst in watchlist {
                let priceStr = prices[inst].map { String(format: "%.2f", $0) } ?? "-"
                let p = (pnl + strategy).first(where: { $0.instId == inst })
                let pnlStr = p.map { String(format: "%.2f", $0.pnl) } ?? "-"
                let tag = p?.sourceTag ?? ""
                let line = "\(inst) 现价:\(priceStr) PnL:\(pnlStr) \(tag)"
                menu.addItem(NSMenuItem(title: line, action: nil, keyEquivalent: ""))
            }
        }
        if !strategy.isEmpty {
            menu.addItem(NSMenuItem.separator())
            menu.addItem(NSMenuItem(title: "策略仓位", action: nil, keyEquivalent: ""))
        }
        for p in strategy.sorted(by: { $0.pnl > $1.pnl }) {
            let priceStr = prices[p.instId].map { String(format: "%.2f", $0) } ?? "-"
            let tag = p.sourceTag ?? "策略"
            let line =
                "\(p.instId) 现价:\(priceStr) PnL:" + String(format: "%.2f", p.pnl) + " (\(tag))"
            menu.addItem(NSMenuItem(title: line, action: nil, keyEquivalent: ""))
        }
        let extra = pnl.filter {
            !watchlist.contains($0.instId) && !strategy.contains(where: { $0.instId == $0.instId })
        }
        if !extra.isEmpty {
            menu.addItem(NSMenuItem.separator())
            menu.addItem(NSMenuItem(title: "其他持仓", action: nil, keyEquivalent: ""))
        }
        for p in extra.sorted(by: { $0.pnl > $1.pnl }) {
            let priceStr = prices[p.instId].map { String(format: "%.2f", $0) } ?? "-"
            let line = "\(p.instId) 现价:\(priceStr) PnL:" + String(format: "%.2f", p.pnl)
            menu.addItem(NSMenuItem(title: line, action: nil, keyEquivalent: ""))
        }
        menu.addItem(NSMenuItem.separator())
        let pref = NSMenuItem(
            title: "设置 API 凭证…", action: #selector(openPreferences), keyEquivalent: ",")
        pref.target = self
        menu.addItem(pref)
        let editWatch = NSMenuItem(
            title: "编辑自选…", action: #selector(editWatchlist), keyEquivalent: "w")
        editWatch.target = self
        menu.addItem(editWatch)
        menu.addItem(
            NSMenuItem(title: "手动刷新", action: #selector(triggerRefresh), keyEquivalent: "r"))
        menu.addItem(NSMenuItem(title: "退出", action: #selector(quitApp), keyEquivalent: "q"))
    }

    private func startRotation() {
        rotationTimer?.invalidate()
        rotationTimer = Timer.scheduledTimer(
            withTimeInterval: 5, repeats: true,
            block: { [weak self] _ in
                self?.updateRotationTitle()
            })
    }

    private func updateRotationTitle() {
        guard let button = statusItem.button else { return }
        let targets =
            (!watchlist.isEmpty ? watchlist : (positions + strategyPositions).map { $0.instId })
        guard !targets.isEmpty else {
            button.title = "OKX"
            return
        }
        if rotationIndex >= targets.count { rotationIndex = 0 }
        let inst = targets[rotationIndex]
        rotationIndex = (rotationIndex + 1) % targets.count
        let priceStr = prices[inst].map { String(format: "%.2f", $0) } ?? "-"
        let pnl = (positions + strategyPositions).first(where: { $0.instId == inst })?.pnl
        if let pnl {
            button.title = "\(inst) PnL:" + String(format: "%.2f", pnl) + " Px:\(priceStr)"
        } else {
            button.title = "\(inst) Px:\(priceStr)"
        }
    }

    private func shortError(_ error: Error) -> String {
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain { return "网络(\(ns.code))" }
        return error.localizedDescription
    }

    // MARK: Refresh interval submenu
    private func refreshIntervalMenu() -> NSMenuItem {
        let parent = NSMenuItem(title: "刷新频率", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for sec in [5.0, 10.0, 15.0, 30.0, 60.0] {
            let item = NSMenuItem(
                title: String(format: "%.0fs", sec), action: #selector(changeRefreshInterval),
                keyEquivalent: "")
            item.tag = Int(sec)
            item.target = self
            if abs(sec - refreshInterval) < 0.1 { item.state = .on }
            sub.addItem(item)
        }
        parent.submenu = sub
        return parent
    }

    @objc private func changeRefreshInterval(_ sender: NSMenuItem) {
        let newVal = TimeInterval(sender.tag)
        guard newVal != refreshInterval else { return }
        refreshInterval = newVal
    }
}

// 单例封装，避免多个 WS 连接
private enum PriceStreams {
    static let shared: PriceStreams.PriceStreamsImpl = PriceStreamsImpl()
    final class PriceStreamsImpl {
        private let manager = PriceWebSocketManager()
        private var currentSet: Set<String> = []
        init() { manager.start() }
        func update(instruments: Set<String>, onPrice: @escaping (String, Double) -> Void) {
            currentSet = instruments
            manager.onPrice = onPrice
            manager.updateSubscriptions(instruments: instruments)
        }
    }
}

// MARK: - Models
struct PositionPnl: Hashable, Identifiable {
    let instId: String
    let pnl: Double
    let qty: Double?
    let avgPx: Double?
    let sourceTag: String?  // 普通: nil, 策略: 策略类型标记
    var id: String { instId }
}

private struct PositionsEnvelope: Decodable {
    struct PositionItem: Decodable {
        let instId: String
        let upl: String?
        let pnl: String?
        let pos: String?
        let avgPx: String?
    }
    let code: String
    let data: [PositionItem]
    let msg: String?
}

private struct TickerEnvelope: Decodable {
    struct Ticker: Decodable {
        let instId: String
        let last: String?
    }
    let code: String
    let data: [Ticker]
    let msg: String?
}

enum OKXError: Error, LocalizedError {
    case missingCredentials
    case apiError(String)
    case invalidResponse
    var errorDescription: String? {
        switch self {
        case .missingCredentials: return "尚未设置 API 凭证 (菜单: 设置 API 凭证…)"
        case .apiError(let m): return "OKX 返回错误: \(m)"
        case .invalidResponse: return "响应解析失败"
        }
    }
}

actor OKXAPI {
    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 5
        return URLSession(configuration: c)
    }()
    private var creds: OKXCredentials? = try? CredentialsStore.shared.load()
    func setCredentials(_ c: OKXCredentials) { creds = c }
    private func credentials() throws -> OKXCredentials {
        guard let c = creds else { throw OKXError.missingCredentials }
        return c
    }

    func fetchPositionsPnl() async throws -> [PositionPnl] {
        let cred = try credentials()
        let req = try signedRequest(
            method: "GET", path: "/api/v5/account/positions", query: nil, body: nil, cred: cred)
        let (data, _) = try await session.data(for: req)
        let env = try JSONDecoder().decode(PositionsEnvelope.self, from: data)
        guard env.code == "0" else { throw OKXError.apiError(env.msg ?? env.code) }
        return env.data.map { item in
            let upl = Double(item.upl ?? "") ?? Double(item.pnl ?? "") ?? 0
            return PositionPnl(
                instId: item.instId, pnl: upl, qty: Double(item.pos ?? ""),
                avgPx: Double(item.avgPx ?? ""), sourceTag: nil)
        }
    }

    // 策略仓位 (示例: 合约马丁格尔) OKX 暂无统一“马丁格尔”公开文档，这里假设走 grid positions 接口占位。用户可替换为真实策略接口。
    func fetchStrategyPositions() async throws -> [PositionPnl] {
        // 这里示例使用 (假定) 网格策略接口: /api/v5/tradingBot/grid/positions
        // 如果你的马丁格尔策略接口不同，请提供具体路径与字段；暂用占位解析。
        let cred = try credentials()
        let path = "/api/v5/tradingBot/grid/positions"
        let req = try signedRequest(method: "GET", path: path, query: nil, body: nil, cred: cred)
        let (data, _) = try await session.data(for: req)
        struct GridPositionsEnvelope: Decodable {
            struct Item: Decodable {
                let instId: String
                let profit: String?
                let pnl: String?
                let upl: String?
            }
            let code: String
            let data: [Item]
            let msg: String?
        }
        do {
            let env = try JSONDecoder().decode(GridPositionsEnvelope.self, from: data)
            guard env.code == "0" else { return [] }
            return env.data.map { i in
                let v = Double(i.upl ?? i.profit ?? i.pnl ?? "") ?? 0
                return PositionPnl(
                    instId: i.instId, pnl: v, qty: nil, avgPx: nil, sourceTag: "策略:马丁")
            }
        } catch {
            // 解析失败则忽略策略仓位
            return []
        }
    }

    func fetchPrices(instruments: Set<String>) async throws -> [String: Double] {
        var dict: [String: Double] = [:]
        for inst in instruments {
            if let p = try await fetchTicker(instId: inst) { dict[inst] = p }
        }
        return dict
    }

    private func fetchTicker(instId: String) async throws -> Double? {
        var comps = URLComponents()
        comps.queryItems = [URLQueryItem(name: "instId", value: instId)]
        let path = "/api/v5/market/ticker"
        var url = URL(string: "https://www.okx.com\(path)")!
        if let q = comps.percentEncodedQuery, !q.isEmpty {
            url = URL(string: url.absoluteString + "?" + q)!
        }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        let (data, _) = try await session.data(for: req)
        let env = try JSONDecoder().decode(TickerEnvelope.self, from: data)
        guard env.code == "0" else { return nil }
        return Double(env.data.first?.last ?? "")
    }

    private func signedRequest(
        method: String, path: String, query: [URLQueryItem]?, body: Data?, cred: OKXCredentials
    ) throws -> URLRequest {
        var urlStr = "https://www.okx.com" + path
        if let query, !query.isEmpty {
            var c = URLComponents(string: urlStr)!
            c.queryItems = query
            urlStr = c.url!.absoluteString
        }
        var req = URLRequest(url: URL(string: urlStr)!)
        req.httpMethod = method
        if let body { req.httpBody = body }
        let ts = isoTimestamp()
        let prehash =
            ts + method + path + (queryString(query) ?? "")
            + (body.flatMap { String(data: $0, encoding: .utf8) } ?? "")
        let sign = signMessage(message: prehash, secret: cred.secretKey)
        req.setValue(cred.apiKey, forHTTPHeaderField: "OK-ACCESS-KEY")
        req.setValue(sign, forHTTPHeaderField: "OK-ACCESS-SIGN")
        req.setValue(ts, forHTTPHeaderField: "OK-ACCESS-TIMESTAMP")
        req.setValue(cred.passphrase, forHTTPHeaderField: "OK-ACCESS-PASSPHRASE")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return req
    }

    private func queryString(_ items: [URLQueryItem]?) -> String? {
        guard let items, !items.isEmpty else { return nil }
        var c = URLComponents()
        c.queryItems = items
        return c.percentEncodedQuery.map { "?" + $0 }
    }
    private func isoTimestamp() -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: Date())
    }
    private func signMessage(message: String, secret: String) -> String {
        let key = SymmetricKey(data: Data(secret.utf8))
        let sig = HMAC<SHA256>.authenticationCode(for: Data(message.utf8), using: key)
        return Data(sig).base64EncodedString()
    }
}
