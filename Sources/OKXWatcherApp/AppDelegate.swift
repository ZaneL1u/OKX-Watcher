import AppKit
import CryptoKit
import Foundation

class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var timer: Timer?
    private let api = OKXAPI()
    private var positions: [PositionPnl] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.title = "OKX"
            if #available(macOS 11.0, *) {
                if let img = NSImage(systemSymbolName: "chart.line.uptrend.xyaxis", accessibilityDescription: "OKX") {
                    img.isTemplate = true
                    button.image = img
                    button.imagePosition = .imageLeading
                }
            }
            button.toolTip = "OKX 合约监控"
        }
        constructMenu()
        startTimer()
    }

    func applicationWillTerminate(_ notification: Notification) { timer?.invalidate() }

    private func constructMenu() {
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "更新中…", action: nil, keyEquivalent: ""))
        menu.addItem(NSMenuItem.separator())
        let pref = NSMenuItem(title: "设置 API 凭证…", action: #selector(openPreferences), keyEquivalent: ",")
        pref.target = self
        menu.addItem(pref)
        let quit = NSMenuItem(title: "退出", action: #selector(quitApp), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        statusItem.menu = menu
    }

    private func startTimer() {
        timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            self?.refresh()
        }
        refresh()
    }

    @objc private func triggerRefresh() { refresh() }
    @objc private func quitApp() { NSApplication.shared.terminate(nil) }
    @objc private func openPreferences() {
        PreferencesWindowController.shared.show(onSave: { [weak self] creds in
            Task { await self?.api.setCredentials(creds); self?.refresh() }
        })
    }

    private func refresh() {
        Task {
            do {
                let pnl = try await api.fetchPositionsPnl()
                let prices = try await api.fetchPrices(instruments: Set(pnl.map { $0.instId }))
                self.positions = pnl
                await MainActor.run { self.updateMenu(pnl: pnl, prices: prices) }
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
        menu.addItem(NSMenuItem(title: "手动刷新", action: #selector(triggerRefresh), keyEquivalent: "r"))
        menu.addItem(NSMenuItem(title: "退出", action: #selector(quitApp), keyEquivalent: "q"))
        if let btn = statusItem.button, !btn.title.contains("⚠") { btn.title += "⚠" }
    }

    private func updateMenu(pnl: [PositionPnl], prices: [String: Double]) {
        guard let menu = statusItem.menu else { return }
        menu.removeAllItems()
        let totalPnl = pnl.reduce(0) { $0 + $1.pnl }
        statusItem.button?.title = String(format: "P&L %.2f", totalPnl)
        if pnl.isEmpty {
            menu.addItem(NSMenuItem(title: "无持仓", action: nil, keyEquivalent: ""))
        } else {
            for p in pnl.sorted(by: { $0.pnl > $1.pnl }) {
                let priceStr = prices[p.instId].map { String(format: "%.2f", $0) } ?? "-"
                let line = "\(p.instId) 现价:\(priceStr) PnL: " + String(format: "%.2f", p.pnl)
                menu.addItem(NSMenuItem(title: line, action: nil, keyEquivalent: ""))
            }
        }
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "手动刷新", action: #selector(triggerRefresh), keyEquivalent: "r"))
        menu.addItem(NSMenuItem(title: "退出", action: #selector(quitApp), keyEquivalent: "q"))
    }

    private func shortError(_ error: Error) -> String {
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain { return "网络(\(ns.code))" }
        return error.localizedDescription
    }
}

// MARK: - Models
struct PositionPnl: Hashable, Identifiable {
    let instId: String
    let pnl: Double
    let qty: Double?
    let avgPx: Double?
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
    struct Ticker: Decodable { let instId: String; let last: String? }
    let code: String
    let data: [Ticker]
    let msg: String?
}

enum OKXError: Error, LocalizedError { case missingCredentials, apiError(String), invalidResponse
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
        c.timeoutIntervalForRequest = 15
        return URLSession(configuration: c)
    }()
    private var creds: OKXCredentials? = try? CredentialsStore.shared.load()
    func setCredentials(_ c: OKXCredentials) { creds = c }
    private func credentials() throws -> OKXCredentials { guard let c = creds else { throw OKXError.missingCredentials }; return c }

    func fetchPositionsPnl() async throws -> [PositionPnl] {
        let cred = try credentials()
        let req = try signedRequest(method: "GET", path: "/api/v5/account/positions", query: nil, body: nil, cred: cred)
        let (data, _) = try await session.data(for: req)
        let env = try JSONDecoder().decode(PositionsEnvelope.self, from: data)
        guard env.code == "0" else { throw OKXError.apiError(env.msg ?? env.code) }
        return env.data.map { item in
            let upl = Double(item.upl ?? "") ?? Double(item.pnl ?? "") ?? 0
            return PositionPnl(instId: item.instId, pnl: upl, qty: Double(item.pos ?? ""), avgPx: Double(item.avgPx ?? ""))
        }
    }

    func fetchPrices(instruments: Set<String>) async throws -> [String: Double] {
        var dict: [String: Double] = [:]
        for inst in instruments { if let p = try await fetchTicker(instId: inst) { dict[inst] = p } }
        return dict
    }

    private func fetchTicker(instId: String) async throws -> Double? {
        var comps = URLComponents(); comps.queryItems = [URLQueryItem(name: "instId", value: instId)]
        let path = "/api/v5/market/ticker"
        var url = URL(string: "https://www.okx.com\(path)")!
        if let q = comps.percentEncodedQuery, !q.isEmpty { url = URL(string: url.absoluteString + "?" + q)! }
        var req = URLRequest(url: url); req.httpMethod = "GET"
        let (data, _) = try await session.data(for: req)
        let env = try JSONDecoder().decode(TickerEnvelope.self, from: data)
        guard env.code == "0" else { return nil }
        return Double(env.data.first?.last ?? "")
    }

    private func signedRequest(method: String, path: String, query: [URLQueryItem]?, body: Data?, cred: OKXCredentials) throws -> URLRequest {
        var urlStr = "https://www.okx.com" + path
        if let query, !query.isEmpty { var c = URLComponents(string: urlStr)!; c.queryItems = query; urlStr = c.url!.absoluteString }
        var req = URLRequest(url: URL(string: urlStr)!); req.httpMethod = method; if let body { req.httpBody = body }
        let ts = isoTimestamp()
        let prehash = ts + method + path + (queryString(query) ?? "") + (body.flatMap { String(data: $0, encoding: .utf8) } ?? "")
        let sign = signMessage(message: prehash, secret: cred.secretKey)
        req.setValue(cred.apiKey, forHTTPHeaderField: "OK-ACCESS-KEY")
        req.setValue(sign, forHTTPHeaderField: "OK-ACCESS-SIGN")
        req.setValue(ts, forHTTPHeaderField: "OK-ACCESS-TIMESTAMP")
        req.setValue(cred.passphrase, forHTTPHeaderField: "OK-ACCESS-PASSPHRASE")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return req
    }

    private func queryString(_ items: [URLQueryItem]?) -> String? { guard let items, !items.isEmpty else { return nil }; var c = URLComponents(); c.queryItems = items; return c.percentEncodedQuery.map { "?" + $0 } }
    private func isoTimestamp() -> String { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f.string(from: Date()) }
    private func signMessage(message: String, secret: String) -> String { let key = SymmetricKey(data: Data(secret.utf8)); let sig = HMAC<SHA256>.authenticationCode(for: Data(message.utf8), using: key); return Data(sig).base64EncodedString() }
}
