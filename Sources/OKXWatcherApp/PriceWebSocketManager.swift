import Foundation

/// OKX 公共行情 WebSocket 管理 (仅 tickers)
/// 参考: wss://ws.okx.com:8443/ws/v5/public
final class PriceWebSocketManager: NSObject, URLSessionWebSocketDelegate {
    private var urlSession: URLSession!
    private var task: URLSessionWebSocketTask?
    private(set) var subscribed: Set<String> = []
    private var desired: Set<String> = []
    private var isConnecting = false
    private var reconnectAttempts = 0
    private let queue = DispatchQueue(label: "price-ws")
    var onPrice: ((String, Double) -> Void)?

    override init() {
        super.init()
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        urlSession = URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }

    func start() { queue.async { self.connectIfNeeded() } }
    func stop() { queue.async { self.task?.cancel(with: .goingAway, reason: nil); self.task = nil; self.subscribed.removeAll() } }

    func updateSubscriptions(instruments: Set<String>) {
        queue.async {
            self.desired = instruments
            self.connectIfNeeded()
            self.syncSubscriptions()
        }
    }

    // MARK: - Internals
    private func connectIfNeeded() {
        if task != nil { return }
        guard !isConnecting else { return }
        isConnecting = true
        let url = URL(string: "wss://ws.okx.com:8443/ws/v5/public")!
        task = urlSession.webSocketTask(with: url)
        task?.resume()
        listen()
        // 连接成功后订阅将在 didOpen 回调或首次 receive 中同步
    }

    private func listen() {
        task?.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure:
                self.handleDisconnect()
            case .success(let msg):
                self.handleMessage(msg)
                self.listen() // 继续下一条
            }
        }
    }

    private func handleMessage(_ message: URLSessionWebSocketTask.Message) {
        switch message {
        case .string(let text):
            parse(text: text)
        case .data(let data):
            if let s = String(data: data, encoding: .utf8) { parse(text: s) }
        @unknown default: break
        }
    }

    private func parse(text: String) {
        guard let data = text.data(using: .utf8) else { return }
        // 只简单解析 tickers 推送: { arg:{channel:tickers,instId:...}, data:[{last:"..."}] }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        if let event = json["event"] as? String, event == "error" { return }
        guard let arg = json["arg"] as? [String: Any], (arg["channel"] as? String) == "tickers" else { return }
        guard let instId = arg["instId"] as? String else { return }
        if let arr = json["data"] as? [[String: Any]], let first = arr.first, let lastStr = first["last"] as? String, let px = Double(lastStr) {
            onPrice?(instId, px)
        }
    }

    private func syncSubscriptions() {
    guard task != nil else { return }
    let toAdd = desired.subtracting(subscribed)
        let toRemove = subscribed.subtracting(desired)
        if !toRemove.isEmpty {
            let chunks = chunk(Array(toRemove), size: 20)
            for ch in chunks {
                send(["op": "unsubscribe", "args": ch.map { ["channel": "tickers", "instId": $0] }])
            }
            subscribed.subtract(toRemove)
        }
        if !toAdd.isEmpty {
            let chunks = chunk(Array(toAdd), size: 20)
            for ch in chunks {
                send(["op": "subscribe", "args": ch.map { ["channel": "tickers", "instId": $0] }])
            }
            subscribed.formUnion(toAdd)
        }
    }

    private func send(_ obj: Any) {
        guard let task else { return }
        if let data = try? JSONSerialization.data(withJSONObject: obj), let s = String(data: data, encoding: .utf8) {
            task.send(.string(s)) { _ in }
        }
    }

    private func handleDisconnect() {
        task = nil
        subscribed.removeAll()
        // 指数退避最短 1s 最大 30s
        reconnectAttempts += 1
        let delay = min(pow(2.0, Double(reconnectAttempts)), 30)
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            self.connectIfNeeded()
            self.syncSubscriptions()
        }
    }

    // MARK: URLSessionWebSocketDelegate
    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) {
        reconnectAttempts = 0
        isConnecting = false
        syncSubscriptions()
    }
    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        handleDisconnect()
    }

    private func chunk<T>(_ array: [T], size: Int) -> [[T]] {
        guard size > 0, array.count > size else { return array.isEmpty ? [] : [array] }
        var res: [[T]] = []
        var i = 0
        while i < array.count {
            let end = min(i + size, array.count)
            res.append(Array(array[i..<end]))
            i = end
        }
        return res
    }
}
