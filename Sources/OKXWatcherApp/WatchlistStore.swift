import Foundation

/// 自选合约/交易对列表存储 (UserDefaults 持久化)
final class WatchlistStore {
    static let shared = WatchlistStore(); private init() {}
    private let key = "OKXWatcher_Watchlist"

    func load() -> [String] {
        (UserDefaults.standard.array(forKey: key) as? [String])?.filter { !$0.isEmpty } ?? []
    }

    func save(_ list: [String]) {
        let cleaned = Array(Set(list.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() })).sorted()
        UserDefaults.standard.set(cleaned, forKey: key)
    }
}
