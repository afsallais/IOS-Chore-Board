import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A Firestore value. Only the types the chore board uses.
public enum FSValue: Hashable, Sendable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case timestamp(Date)
    case array([FSValue])
    case map([String: FSValue])

    public var bool: Bool? { if case .bool(let v) = self { return v }; return nil }
    public var string: String? { if case .string(let v) = self { return v }; return nil }
    public var date: Date? { if case .timestamp(let v) = self { return v }; return nil }
    public var array: [FSValue]? { if case .array(let v) = self { return v }; return nil }
    public var map: [String: FSValue]? { if case .map(let v) = self { return v }; return nil }
    /// Whole numbers, including ones JavaScript stored as doubles.
    public var int: Int? {
        switch self {
        case .int(let v): return v
        case .double(let v): return Int(exactly: v)
        default: return nil
        }
    }

    var json: [String: Any] {
        switch self {
        case .null: return ["nullValue": NSNull()]
        case .bool(let v): return ["booleanValue": v]
        case .int(let v): return ["integerValue": String(v)]
        case .double(let v): return ["doubleValue": v]
        case .string(let v): return ["stringValue": v]
        case .timestamp(let v): return ["timestampValue": Timestamps.string(from: v)]
        case .array(let v): return ["arrayValue": ["values": v.map(\.json)]]
        case .map(let v): return ["mapValue": ["fields": v.mapValues(\.json)]]
        }
    }

    init(json: [String: Any]) {
        if let v = json["booleanValue"] as? Bool { self = .bool(v) }
        else if let v = json["integerValue"] as? String, let n = Int(v) { self = .int(n) }
        else if let v = json["doubleValue"] as? NSNumber { self = .double(v.doubleValue) }
        else if let v = json["stringValue"] as? String { self = .string(v) }
        else if let v = json["timestampValue"] as? String, let d = Timestamps.date(from: v) { self = .timestamp(d) }
        else if let v = json["arrayValue"] as? [String: Any] {
            self = .array((v["values"] as? [[String: Any]] ?? []).map(FSValue.init(json:)))
        } else if let v = json["mapValue"] as? [String: Any] {
            self = .map(FSValue.fields(v["fields"]))
        } else { self = .null }
    }

    static func fields(_ any: Any?) -> [String: FSValue] {
        (any as? [String: [String: Any]] ?? [:]).mapValues(FSValue.init(json:))
    }
}

public enum Timestamps {
    /// Same shape as JavaScript's `toISOString()`.
    public static func string(from date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: date)
    }

    /// Firestore sends up to nine fractional digits, which ISO8601DateFormatter can't read.
    public static func date(from text: String) -> Date? {
        let f = ISO8601DateFormatter()
        guard let dot = text.firstIndex(of: ".") else { return f.date(from: text) }
        let fraction = String(text[text.index(after: dot)...].prefix { $0.isNumber })
        let zone = String(text.dropFirst(text.distance(from: text.startIndex, to: dot) + 1 + fraction.count))
        return f.date(from: String(text[..<dot]) + zone)?.addingTimeInterval(Double("0." + fraction) ?? 0)
    }
}

public struct FSDocument: Sendable {
    public let id: String
    public let fields: [String: FSValue]
    /// When the document last changed, exactly as the server wrote it.
    let updateTime: String?

    init?(json: [String: Any]) {
        guard let name = json["name"] as? String, let last = name.split(separator: "/").last else { return nil }
        id = String(last)
        fields = FSValue.fields(json["fields"])
        updateTime = json["updateTime"] as? String
    }
}

public struct FirebaseError: LocalizedError, Sendable {
    public let code: Int
    public let status: String
    public let message: String
    public var errorDescription: String? { message.isEmpty ? status : message }
}

/// Where the Firebase project lives. The web API key is a public identifier, not a secret:
/// the dashboard ships the same one in its page source.
public struct FirebaseProject: Sendable {
    public var projectID: String
    public var apiKey: String
    public var firestoreBase: String
    public var identityBase: String
    public var tokenBase: String

    public init(projectID: String, apiKey: String) {
        self.projectID = projectID
        self.apiKey = apiKey
        firestoreBase = "https://firestore.googleapis.com/v1"
        identityBase = "https://identitytoolkit.googleapis.com/v1"
        tokenBase = "https://securetoken.googleapis.com/v1"
    }

    /// The local emulator used by the tests.
    public init(emulatorProject: String, firestoreHost: String, authHost: String) {
        projectID = emulatorProject
        apiKey = "emulator"
        firestoreBase = "http://\(firestoreHost)/v1"
        identityBase = "http://\(authHost)/identitytoolkit.googleapis.com/v1"
        tokenBase = "http://\(authHost)/securetoken.googleapis.com/v1"
    }
}

enum HTTP {
    static func send(_ method: String, _ url: String, query: [URLQueryItem] = [], token: String? = nil, body: Any? = nil) async throws -> Any {
        guard var parts = URLComponents(string: url) else { throw URLError(.badURL) }
        if !query.isEmpty { parts.queryItems = query }
        // URLComponents leaves "+" alone, but servers read it as a space.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let target = parts.url else { throw URLError(.badURL) }
        var request = URLRequest(url: target, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpMethod = method
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let final = request
        let (data, code): (Data, Int) = try await withCheckedThrowingContinuation { done in
            URLSession.shared.dataTask(with: final) { data, response, error in
                if let error { done.resume(throwing: error); return }
                done.resume(returning: (data ?? Data(), (response as? HTTPURLResponse)?.statusCode ?? 0))
            }.resume()
        }
        let json = (try? JSONSerialization.jsonObject(with: data)) ?? [String: Any]()
        guard (200..<300).contains(code) else {
            let object = (json as? [String: Any]) ?? (json as? [[String: Any]])?.first ?? [:]
            let error = object["error"] as? [String: Any] ?? [:]
            throw FirebaseError(code: code, status: error["status"] as? String ?? "HTTP \(code)",
                                message: error["message"] as? String ?? "The server answered with error \(code).")
        }
        return json
    }
}

/// Anonymous sign-in, kept between launches through `load` and `save`.
public actor AnonymousAuth {
    private let project: FirebaseProject
    private let save: @Sendable (String) -> Void
    private var refreshToken: String?
    private var idToken: String?
    private var expires = Date.distantPast
    private var running: Task<String, Error>?

    public init(project: FirebaseProject, savedRefreshToken: String?, save: @escaping @Sendable (String) -> Void) {
        self.project = project
        self.refreshToken = savedRefreshToken
        self.save = save
    }

    public func token() async throws -> String {
        if let idToken, expires > Date() { return idToken }
        if let running { return try await running.value }     // share one sign-in between parallel requests
        let task = Task { try await renew() }
        running = task
        defer { running = nil }
        return try await task.value
    }

    /// Forget the current ID token, so the next request fetches a fresh one.
    func invalidate() { idToken = nil }

    private func renew() async throws -> String {
        let key = [URLQueryItem(name: "key", value: project.apiKey)]
        if let refreshToken {
            do {
                let json = try await HTTP.send("POST", project.tokenBase + "/token", query: key,
                                               body: ["grant_type": "refresh_token", "refresh_token": refreshToken]) as? [String: Any] ?? [:]
                return try store(id: json["id_token"], refresh: json["refresh_token"], seconds: json["expires_in"])
            } catch let error as FirebaseError where error.code == 400 {
                self.refreshToken = nil     // the account is gone; sign up again below
            }
        }
        let json = try await HTTP.send("POST", project.identityBase + "/accounts:signUp", query: key,
                                       body: ["returnSecureToken": true]) as? [String: Any] ?? [:]
        return try store(id: json["idToken"], refresh: json["refreshToken"], seconds: json["expiresIn"])
    }

    private func store(id: Any?, refresh: Any?, seconds: Any?) throws -> String {
        guard let id = id as? String, let refresh = refresh as? String else {
            throw FirebaseError(code: 0, status: "BAD_SIGN_IN", message: "Firebase sign-in returned no token.")
        }
        idToken = id
        refreshToken = refresh
        expires = Date().addingTimeInterval((Double(seconds as? String ?? "") ?? 3600) - 120)
        save(refresh)
        return id
    }
}

public struct FSWrite {
    enum Kind { case set(merge: Bool), update, delete }
    let path: String
    let kind: Kind
    let fields: [String: FSValue]
    /// Fields the server fills with its own clock.
    let serverTimes: [String]

    public static func set(_ path: String, _ fields: [String: FSValue], merge: Bool = false, serverTimes: [String] = []) -> FSWrite {
        FSWrite(path: path, kind: .set(merge: merge), fields: fields, serverTimes: serverTimes)
    }
    /// Fails if the document does not exist.
    public static func update(_ path: String, _ fields: [String: FSValue], serverTimes: [String] = []) -> FSWrite {
        FSWrite(path: path, kind: .update, fields: fields, serverTimes: serverTimes)
    }
    public static func delete(_ path: String) -> FSWrite {
        FSWrite(path: path, kind: .delete, fields: [:], serverTimes: [])
    }
}

/// The part of Firestore's REST API the board needs.
public final class Firestore: Sendable {
    private let project: FirebaseProject
    private let auth: AnonymousAuth
    private var root: String { "projects/\(project.projectID)/databases/(default)/documents" }

    public init(project: FirebaseProject, auth: AnonymousAuth) {
        self.project = project
        self.auth = auth
    }

    private func call(_ method: String, _ path: String, query: [URLQueryItem] = [], body: Any? = nil) async throws -> Any {
        let url = project.firestoreBase + "/" + path
        do {
            return try await HTTP.send(method, url, query: query, token: auth.token(), body: body)
        } catch let error as FirebaseError where error.code == 401 {
            await auth.invalidate()
            return try await HTTP.send(method, url, query: query, token: auth.token(), body: body)
        }
    }

    public func list(_ collection: String) async throws -> [FSDocument] {
        var documents: [FSDocument] = []
        var page: String?
        repeat {
            var query = [URLQueryItem(name: "pageSize", value: "300")]
            if let page { query.append(URLQueryItem(name: "pageToken", value: page)) }
            let json = try await call("GET", "\(root)/\(collection)", query: query) as? [String: Any] ?? [:]
            documents += (json["documents"] as? [[String: Any]] ?? []).compactMap(FSDocument.init(json:))
            page = (json["nextPageToken"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        } while page != nil
        return documents
    }

    public func get(_ path: String) async throws -> FSDocument? {
        do {
            return FSDocument(json: try await call("GET", "\(root)/\(path)") as? [String: Any] ?? [:])
        } catch let error as FirebaseError where error.code == 404 {
            return nil
        }
    }

    /// Documents where every field equals the given value.
    public func find(_ collection: String, where filters: [String: FSValue], limit: Int? = nil) async throws -> [FSDocument] {
        let conditions = filters.sorted { $0.key < $1.key }.map { key, value -> [String: Any] in
            ["fieldFilter": ["field": ["fieldPath": key], "op": "EQUAL", "value": value.json]]
        }
        var query: [String: Any] = [
            "from": [["collectionId": collection]],
            "where": ["compositeFilter": ["op": "AND", "filters": conditions]],
        ]
        if let limit { query["limit"] = limit }
        let rows = try await call("POST", "\(root):runQuery", body: ["structuredQuery": query]) as? [[String: Any]] ?? []
        return rows.compactMap { ($0["document"] as? [String: Any]).flatMap(FSDocument.init(json:)) }
    }

    /// Saves all writes together, or none of them.
    public func commit(_ writes: [FSWrite]) async throws {
        try await commit(writes.map(encode))
    }

    private func commit(_ writes: [[String: Any]]) async throws {
        _ = try await call("POST", "\(root):commit", body: ["writes": writes])
    }

    public final class Transaction {
        private let store: Firestore
        fileprivate var seen: [String: FSDocument?] = [:]
        fileprivate var writes: [FSWrite] = []
        init(store: Firestore) { self.store = store }

        public func get(_ path: String) async throws -> FSDocument? {
            let document = try await store.get(path)
            seen.updateValue(document, forKey: path)
            return document
        }
        public func write(_ write: FSWrite) { writes.append(write) }
    }

    /// Runs `body`, then saves its writes only if the documents it read and writes to are still
    /// unchanged; otherwise starts over. This is how the web dashboard's transactions work too.
    public func transaction(_ body: (Transaction) async throws -> Void) async throws {
        var attempt = 0
        while true {
            attempt += 1
            let tx = Transaction(store: self)
            try await body(tx)
            if tx.writes.isEmpty { return }
            let writes = tx.writes.map { write -> [String: Any] in
                var json = encode(write)
                if let read = tx.seen[write.path] {
                    if let time = read?.updateTime { json["currentDocument"] = ["updateTime": time] }
                    else { json["currentDocument"] = ["exists": false] }
                }
                return json
            }
            do {
                return try await commit(writes)
            } catch let error as FirebaseError
                where ["ABORTED", "FAILED_PRECONDITION", "ALREADY_EXISTS", "NOT_FOUND"].contains(error.status) && attempt < 6 {
                try await Task.sleep(nanoseconds: UInt64(attempt) * 150_000_000 + UInt64.random(in: 0..<200_000_000))
            }
        }
    }

    private func encode(_ write: FSWrite) -> [String: Any] {
        let name = "\(root)/\(write.path)"
        if case .delete = write.kind { return ["delete": name] }
        var json: [String: Any] = ["update": ["name": name, "fields": write.fields.mapValues(\.json)]]
        switch write.kind {
        case .set(merge: true):
            json["updateMask"] = ["fieldPaths": write.fields.keys.sorted()]
        case .update:
            json["updateMask"] = ["fieldPaths": write.fields.keys.sorted()]
            json["currentDocument"] = ["exists": true]
        default: break
        }
        if !write.serverTimes.isEmpty {
            json["updateTransforms"] = write.serverTimes.map { ["fieldPath": $0, "setToServerValue": "REQUEST_TIME"] }
        }
        return json
    }

    /// A random document id in the same style as the web SDK's.
    public static func newID() -> String {
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")
        return String((0..<20).map { _ in letters.randomElement()! })
    }
}
