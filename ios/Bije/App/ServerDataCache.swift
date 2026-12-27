import BijeKit
import Foundation
import Nuke

/// Nuke's disk cache, one `DataCache` per server (multi-server rule 13): logging out of one account empties only the
/// media of its server, the other accounts keep theirs. A key is the media's URL; one that names no server (or
/// written before, in the shared cache) goes to the shared cache, emptied once no account is left.
final class ServerDataCache: DataCaching, @unchecked Sendable {
    private let shared: DataCache?
    private let lock = NSLock()
    private var caches: [String: DataCache] = [:]

    init(shared: DataCache?) {
        self.shared = shared
    }

    /// The folder of a key's server, nil for a key that is not an http(s) URL.
    private static func folder(of key: String) -> String? {
        guard let components = URLComponents(string: key), let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https", components.host != nil,
              let url = URL(string: "\(scheme)://\(components.host!)\(components.port.map { ":\($0)" } ?? "")") else {
            return nil
        }
        return ServerKey.folderName(url)
    }

    private func cache(folder: String) -> DataCache? {
        lock.withLock {
            if let existing = caches[folder] { return existing }
            let created = try? DataCache(name: "com.riento.bije.media.\(folder)")
            caches[folder] = created
            return created
        }
    }

    private func cache(for key: String) -> DataCache? {
        Self.folder(of: key).flatMap { cache(folder: $0) } ?? shared
    }

    func cachedData(for key: String) -> Data? {
        cache(for: key)?.cachedData(for: key) ?? shared?.cachedData(for: key)
    }

    func containsData(for key: String) -> Bool {
        cache(for: key)?.containsData(for: key) == true || shared?.containsData(for: key) == true
    }

    func storeData(_ data: Data, for key: String) {
        cache(for: key)?.storeData(data, for: key)
    }

    func removeData(for key: String) {
        cache(for: key)?.removeData(for: key)
        shared?.removeData(for: key)
    }

    func removeAll() {
        let all = lock.withLock { Array(caches.values) }
        for cache in all { cache.removeAll() }
        shared?.removeAll()
    }

    /// One server's media, on disk too (its logout).
    func removeAll(server: URL) {
        guard let cache = cache(folder: ServerKey.folderName(server)) else { return }
        cache.removeAll()
        cache.flush()
    }

    /// Writes what is staged (the last logout: nothing may stay).
    func flush() {
        let all = lock.withLock { Array(caches.values) }
        for cache in all { cache.flush() }
        shared?.flush()
    }
}
