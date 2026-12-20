// API client + persistent offline outbox. Same contract as assets/js/api.js.
import Foundation
import Security

struct APIError: LocalizedError {
    var message: String, status = 0
    var errorDescription: String? { message }
    /// Worth retrying: offline, server trouble, rate limited or signed out.
    var temporary: Bool { status == 0 || status >= 500 || status == 429 || status == 401 }
}

@MainActor final class API {
    static let shared = API()

    var server = UserDefaults.standard.string(forKey: "server") ?? "" {
        didSet { UserDefaults.standard.set(server, forKey: "server") }
    }
    private(set) var token = Keychain.read()
    var onAuthLost: () -> Void = {}

    func setToken(_ t: String?) { token = t; Keychain.write(t) }

    /// Accepts "taxi.example.co.uk", ".../index.html" etc. HTTPS unless typed otherwise.
    static func cleanServer(_ s: String) -> String {
        var s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if !s.contains("://") { s = "https://" + s }
        if let hash = s.firstIndex(of: "#") { s = String(s[..<hash]) }
        if s.hasSuffix("index.html") { s.removeLast("index.html".count) }
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }

    func get<T: Decodable>(_ route: String, _ query: [String: String] = [:]) async throws -> T {
        try Self.decode(await send(route, query: query, body: nil))
    }
    func post<T: Decodable>(_ route: String, _ body: [String: Any?]) async throws -> T {
        try Self.decode(await send(route, body: Self.json(body)))
    }

    private struct Envelope<T: Decodable>: Decodable { var data: T }
    private struct Failure: Decodable { var error: String? }

    static func decode<T: Decodable>(_ data: Data) throws -> T {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return try d.decode(Envelope<T>.self, from: data).data
    }
    static func json(_ body: [String: Any?]) -> Data {
        (try? JSONSerialization.data(withJSONObject: body.compactMapValues { $0 })) ?? Data("{}".utf8)
    }

    func send(_ route: String, query: [String: String] = [:], body: Data?) async throws -> Data {
        guard var url = URLComponents(string: server + "/api/") else { throw APIError(message: "Check the server address.") }
        url.queryItems = [URLQueryItem(name: "r", value: route)] + query.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let target = url.url else { throw APIError(message: "Check the server address.") }
        var req = URLRequest(url: target, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token { req.setValue(token, forHTTPHeaderField: "X-Auth-Token") }
        if let body {
            req.httpMethod = "POST"
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let data: Data, res: URLResponse
        do { (data, res) = try await URLSession.shared.data(for: req) }
        catch { throw APIError(message: "You're offline or the server can't be reached.") }
        let status = (res as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            if status == 401 && token != nil { onAuthLost() }
            let message = (try? JSONDecoder().decode(Failure.self, from: data))?.error
            throw APIError(message: message ?? "Server error (\(status))", status: status)
        }
        return data
    }
}

/// Trip writes are queued on disk and sent in order, so nothing is lost when signal drops.
@MainActor final class Outbox {
    private struct Item: Codable { var id = UUID(); var route: String; var body: Data }
    private var items: [Item] = Disk.load("outbox") ?? []
    private var waiting: [UUID: (Result<Data, Error>) -> Void] = [:]
    private var flushing = false
    var count: Int { items.count }

    func add(_ route: String, _ body: [String: Any?], done: ((Result<Data, Error>) -> Void)? = nil) {
        let item = Item(route: route, body: API.json(body))
        items.append(item)
        waiting[item.id] = done
        Disk.save(items, "outbox")
        flush()
    }

    func flush() {
        guard !flushing, !items.isEmpty, API.shared.token != nil else { return }
        flushing = true
        Task {
            defer { flushing = false }
            while let item = items.first {
                let result: Result<Data, Error>
                do { result = .success(try await API.shared.send(item.route, body: item.body)) }
                catch let e as APIError where e.temporary { return } // retried by the heartbeat
                catch { result = .failure(error) }                   // rejected: drop it so the queue can't jam
                items.removeFirst()
                Disk.save(items, "outbox")
                waiting.removeValue(forKey: item.id)?(result)
            }
        }
    }
}

/// Small JSON files, readable while the phone is locked (after the first unlock).
enum Disk {
    private static func url(_ name: String) -> URL { URL.applicationSupportDirectory.appending(path: name + ".json") }

    static func load<T: Decodable>(_ name: String) -> T? {
        (try? Data(contentsOf: url(name))).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }
    static func save<T: Encodable>(_ value: T, _ name: String) {
        try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        try? JSONEncoder().encode(value).write(to: url(name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}

enum Keychain {
    private static let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrAccount: "token", kSecAttrService: "TaxiMeter"]

    static func read() -> String? {
        var out: CFTypeRef?
        let q = query.merging([kSecReturnData: true]) { $1 }
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    static func write(_ token: String?) {
        SecItemDelete(query as CFDictionary)
        guard let token else { return }
        let q = query.merging([kSecValueData: Data(token.utf8), kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlock]) { $1 }
        SecItemAdd(q as CFDictionary, nil)
    }
}
